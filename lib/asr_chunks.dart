/// 长视频分段断点纯函数层：只做计算，不碰 IO / whisper / UI，便于单测与复用。
///
/// 设计依据（2026-12-17 GitHub 实证）：
/// - whisper_flutter_new 无内置长音频分段；一次性喂整段 wav 会内存无界增长
///   （whisper.rn#339）并可能触发原生 UTF-8 崩溃（omi#4236）。换更大模型无效。
/// - 固定切点会吞掉切点后的一小段词（vllm#58029，实测约 1.4%）；
///   业界通用解法是「重叠窗口 + 合并去重」（voicebox#832 / chaptergen#3）。
/// - 断点续跑 = chunk-level checkpoint + transient error retry（DeepTutor#3571）。
///
/// 管线定位：短视频（<= chunk）行为完全不变；长视频才切段。
/// 每段单独切 wav → 单独识别 → 平移到全局时间轴 → 归属区间过滤 → 跨段合并 → SRT。
/// 产物仍是 SubtitleCue / cuesToSrt，播放器与落库链路零改动。
library;

import 'dart:convert';

import 'auto_subtitle.dart' show SubtitleCue, srtTime;
import 'ocr_logic.dart' show textSimilarity;

/// 一段识别任务。
/// - [windowStart]/[windowEnd]：要喂给 whisper 的音频窗口（含重叠回退）。
/// - [keepStart]/[keepEnd]：该段结果在最终时间轴上负责的区间（相邻段不重叠）。
class AsrChunk {
  final int index;
  final Duration windowStart;
  final Duration windowEnd;
  final Duration keepStart;
  final Duration keepEnd;

  const AsrChunk({
    required this.index,
    required this.windowStart,
    required this.windowEnd,
    required this.keepStart,
    required this.keepEnd,
  });

  /// 本段需要解码的音频时长。
  Duration get windowLength => windowEnd - windowStart;

  @override
  String toString() =>
      'AsrChunk($index, window ${windowStart.inSeconds}-${windowEnd.inSeconds}s, keep ${keepStart.inSeconds}-${keepEnd.inSeconds}s)';
}

/// 把总时长切成重叠窗口的识别段。
/// [chunk] 为归属区间长度（默认 5 分钟）；[overlap] 为窗口向前回退的秒数（默认 8 秒），
/// 用于接住切点附近的词。若 overlap >= chunk 则视为 0（避免窗口倒退重叠整段）。
List<AsrChunk> planAsrChunks(
  Duration total, {
  Duration chunk = const Duration(minutes: 5),
  Duration overlap = const Duration(seconds: 8),
}) {
  if (total <= Duration.zero || chunk <= Duration.zero) return const [];
  final back = overlap >= chunk ? Duration.zero : overlap;
  final out = <AsrChunk>[];
  var keep = Duration.zero;
  var index = 0;
  while (keep < total) {
    final end = keep + chunk > total ? total : keep + chunk;
    final start = index == 0 ? Duration.zero : (keep - back > Duration.zero ? keep - back : Duration.zero);
    out.add(AsrChunk(
      index: index,
      windowStart: start,
      windowEnd: end,
      keepStart: keep,
      keepEnd: end,
    ));
    keep = end;
    index++;
  }
  return out;
}

/// 把段内 cue 时间平移到全局时间轴（平移量 = 窗口起点）。
List<SubtitleCue> shiftCues(List<SubtitleCue> cues, Duration offset) {
  if (offset == Duration.zero) return List<SubtitleCue>.from(cues);
  return cues
      .map((c) => SubtitleCue(c.start + offset, c.end + offset, c.text))
      .toList();
}

/// 过滤出落在 [chunk.keepStart, chunk.keepEnd) 归属区间内的 cue，
/// end 超过 keepEnd 的夹回边界，start 早于 keepStart 的夹到边界。
/// 这样相邻段的重叠区不产生重复句。
List<SubtitleCue> cuesInRange(List<SubtitleCue> cues, AsrChunk chunk) {
  final out = <SubtitleCue>[];
  for (final c in cues) {
    if (c.end <= chunk.keepStart) continue;
    if (c.start >= chunk.keepEnd) continue;
    var start = c.start < chunk.keepStart ? chunk.keepStart : c.start;
    var end = c.end > chunk.keepEnd ? chunk.keepEnd : c.end;
    if (end < start) end = start;
    out.add(SubtitleCue(start, end, c.text));
  }
  return out;
}

bool _sentenceEnd(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  return '.!?。！？'.contains(t[t.length - 1]);
}

/// 把各段（已平移到全局时间轴并过滤过归属区间）的 cue 合并成一条完整时间轴。
/// 两件事：
/// 1. 相邻段重叠区若识别成同一句（相似度 >= 0.72 或一方包含另一方），只保留文本更完整的。
/// 2. 前句无句末标点且与后句紧邻（<= 400ms）时拼接成整句，修复切点吞出的半句。
List<SubtitleCue> stitchChunkCues(List<List<SubtitleCue>> perChunk) {
  final all = <SubtitleCue>[];
  for (final cues in perChunk) {
    all.addAll(cues);
  }
  if (all.isEmpty) return const [];
  all.sort((a, b) {
    final c = a.start.compareTo(b.start);
    return c != 0 ? c : a.end.compareTo(b.end);
  });

  final out = <SubtitleCue>[];
  for (final c in all) {
    if (out.isEmpty) {
      out.add(c);
      continue;
    }
    final prev = out.last;

    // 同一句：相似度高或互相包含 → 保留更完整的文本与时间范围。
    final a = prev.text.toLowerCase();
    final b = c.text.toLowerCase();
    final contained = a.contains(b) || b.contains(a);
    final sim = textSimilarity(prev.text, c.text);
    if (contained || sim >= 0.72) {
      final keepPrev = prev.text.length >= c.text.length;
      final text = keepPrev ? prev.text : c.text;
      final start = prev.start < c.start ? prev.start : c.start;
      final end = prev.end > c.end ? prev.end : c.end;
      out[out.length - 1] = SubtitleCue(start, end, text);
      continue;
    }

    // 跨段半句：前句没结束且紧邻后句 → 拼接。
    final gap = c.start - prev.end;
    if (!_sentenceEnd(prev.text) &&
        gap >= Duration.zero &&
        gap <= const Duration(milliseconds: 400)) {
      out[out.length - 1] = SubtitleCue(
        prev.start,
        c.end > prev.end ? c.end : prev.end,
        '${prev.text} ${c.text}',
      );
      continue;
    }

    out.add(c);
  }
  return out;
}

/// 失败分类：决定断点续跑时是重试、换条件还是放弃。
enum AsrFailureKind { success, network, unknown, model, emptyAudio }

/// 依据错误信息与是否已有结果分类。[hasCues] 为真一律视为成功。
AsrFailureKind classifyAsrFailure(String? message, {bool hasCues = false}) {
  if (hasCues) return AsrFailureKind.success;
  final m = (message ?? '').toLowerCase();
  if (m.trim().isEmpty) return AsrFailureKind.success;
  if (m.contains('模型') || m.contains('model') || m.contains('下载不完整')) {
    return AsrFailureKind.model;
  }
  if (m.contains('音轨') || m.contains('audio') || m.contains('empty')) {
    return AsrFailureKind.emptyAudio;
  }
  if (m.contains('http') || m.contains('网络') || m.contains('network') ||
      m.contains('timeout') || m.contains('socket') || m.contains('failed')) {
    return AsrFailureKind.network;
  }
  return AsrFailureKind.unknown;
}

/// 网络抖动与未知错误可原样重试；模型损坏需重下、空音轨需换素材，不盲目重试。
bool canRetry(AsrFailureKind kind) =>
    kind == AsrFailureKind.network || kind == AsrFailureKind.unknown;

/// 给定总段数与已成功完成的段号，返回仍需识别的段号（升序）。
List<int> pendingChunks(int total, Set<int> completed) {
  final out = <int>[];
  for (var i = 0; i < total; i++) {
    if (!completed.contains(i)) out.add(i);
  }
  return out;
}

/// ffmpeg 从整段 wav 切出一个识别窗口：`-ss <start> -to <end>`，
/// 输出仍是 16k 单声道 pcm_s16le（whisper.cpp 要求）。时间用 SRT 串转 `.` 分隔。
String sliceAudioCommand(String inputWav, String outputWav, AsrChunk chunk) {
  final from = srtTime(chunk.windowStart).replaceFirst(',', '.');
  final to = srtTime(chunk.windowEnd).replaceFirst(',', '.');
  return '-y -ss $from -to $to -i "$inputWav" -vn -ac 1 -ar 16000 -c:a pcm_s16le "$outputWav"';
}

/// 解析 ffprobe 的 duration 字符串为 Duration。兼容毫秒整数串与秒小数串。
/// 空值 / 0 / 垃圾串一律返回 null，绝不猜测时长。
Duration? parseFfprobeDurationMs(dynamic raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final v = double.tryParse(s);
  if (v == null) return null;
  if (v <= 0) return null;
  // ffprobe kit 的 format.duration 通常是毫秒整数串；小数串按秒处理。
  final ms = s.contains('.') ? (v * 1000).round() : v.round();
  if (ms <= 0) return null;
  return Duration(milliseconds: ms);
}

const int _checkpointVersion = 1;

/// 单段断点 → JSON。存毫秒整数 + 原文，版本头用于将来格式升级时安全丢弃。
String encodeChunkCheckpoint(List<SubtitleCue> cues) {
  final data = {
    'v': _checkpointVersion,
    'cues': cues
        .map((c) => {
              's': c.start.inMilliseconds,
              'e': c.end.inMilliseconds,
              't': c.text,
            })
        .toList(),
  };
  return jsonEncode(data);
}

/// JSON 解析回单段断点。版本不符 / 结构损坏返回空，让调用方重跑该段。
List<SubtitleCue> decodeChunkCheckpoint(dynamic decoded) {
  if (decoded is! Map) return const [];
  if (decoded['v'] != _checkpointVersion) return const [];
  final list = decoded['cues'];
  if (list is! List) return const [];
  final out = <SubtitleCue>[];
  for (final item in list) {
    if (item is! Map) continue;
    final s = item['s'];
    final e = item['e'];
    final t = item['t'];
    if (s is! int || e is! int || t is! String) continue;
    if (t.trim().isEmpty) continue;
    var end = e;
    if (end < s) end = s;
    out.add(SubtitleCue(Duration(milliseconds: s), Duration(milliseconds: end), t));
  }
  return out;
}
