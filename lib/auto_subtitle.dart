/// 自动字幕纯函数层：whisper.cpp 时间戳文本 / Groq verbose_json → 字幕段落 → SRT。
/// 只做纯计算，不碰 IO、不碰 UI，便于单测与复用。
import 'dart:convert';

/// 一段带时间轴的字幕。
class SubtitleCue {
  final Duration start;
  final Duration end;
  final String text;

  const SubtitleCue(this.start, this.end, this.text);

  @override
  String toString() => 'SubtitleCue(${start.inMilliseconds}-${end.inMilliseconds}ms, "$text")';
}

/// 字幕来源，用于给用户如实标注。
enum SubtitleSource { whisperLocal, groqOnline, imported }

String sourceLabel(SubtitleSource s) => switch (s) {
      SubtitleSource.whisperLocal => '端侧识别 · 离线生成',
      SubtitleSource.groqOnline => '在线识别 · Groq Whisper',
      SubtitleSource.imported => '导入的字幕',
    };

/// whisper.cpp 输出形如：
///   [00:00:00.000 --> 00:00:06.800]  text here
/// 毫秒位可能是 1~3 位，小时位可选。
final RegExp _whisperLine = RegExp(
    r'\[(\d{1,2}:)?(\d{1,2}):(\d{1,2})[.,](\d{1,3})\s*-->\s*(\d{1,2}:)?(\d{1,2}):(\d{1,2})[.,](\d{1,3})\]\s*(.*)$');

bool looksLikeWhisperOutput(String raw) => _whisperLine.hasMatch(raw.trimLeft());

Duration _parseStamp(
  RegExpMatch m,
  int hIdx,
  int miIdx,
  int sIdx,
  int msIdx,
) {
  final h = m.group(hIdx) == null ? 0 : int.parse(m.group(hIdx)!.replaceAll(':', ''));
  final mi = int.parse(m.group(miIdx)!);
  final se = int.parse(m.group(sIdx)!);
  var frac = m.group(msIdx)!;
  while (frac.length < 3) {
    frac = '${frac}0';
  }
  return Duration(hours: h, minutes: mi, seconds: se, milliseconds: int.parse(frac));
}

/// 解析 whisper.cpp 的时间戳文本为字幕段落。
/// [clampTo] 若给出，超过片尾的 end 会被拉回该时长。
List<SubtitleCue> parseWhisperSegments(String raw, {Duration? clampTo}) {
  final out = <SubtitleCue>[];
  for (final line in raw.split('\n')) {
    final l = line.trim();
    if (l.isEmpty) continue;
    final m = _whisperLine.firstMatch(l);
    if (m == null) continue;
    final start = _parseStamp(m, 1, 2, 3, 4);
    var end = _parseStamp(m, 5, 6, 7, 8);
    final text = (m.group(9) ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) continue;
    if (clampTo != null && end > clampTo) end = clampTo;
    if (end < start) end = start;
    out.add(SubtitleCue(start, end, text));
  }
  return out;
}

/// 解析 Groq / OpenAI 兼容 `verbose_json` 响应里的 segments。
/// 没有 segments 时返回空列表——绝不拿整段 text 伪造时间轴。
List<SubtitleCue> parseGroqSegments(String body, {Duration? clampTo}) {
  try {
    final data = jsonDecode(body);
    if (data is! Map) return const [];
    final segs = data['segments'];
    if (segs is! List) return const [];
    final out = <SubtitleCue>[];
    for (final s in segs) {
      if (s is! Map) continue;
      final startSec = _toDouble(s['start']);
      final endSec = _toDouble(s['end']);
      if (startSec == null || endSec == null) continue;
      final text = (s['text'] ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) continue;
      var start = Duration(milliseconds: (startSec * 1000).round());
      var end = Duration(milliseconds: (endSec * 1000).round());
      if (clampTo != null && end > clampTo) end = clampTo;
      if (end < start) end = start;
      out.add(SubtitleCue(start, end, text));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

double? _toDouble(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

/// Duration → SRT 时间串 `HH:MM:SS,mmm`。
String srtTime(Duration d) {
  final ms = d.inMilliseconds.clamp(0, 0x7fffffffffffffff);
  final hours = ms ~/ 3600000;
  final minutes = (ms % 3600000) ~/ 60000;
  final seconds = (ms % 60000) ~/ 1000;
  final millis = ms % 1000;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(hours)}:${two(minutes)}:${two(seconds)},${millis.toString().padLeft(3, '0')}';
}

/// 字幕段落 → 标准 SRT 文本。序号从 1 开始。
String cuesToSrt(List<SubtitleCue> cues) {
  if (cues.isEmpty) return '';
  final buf = StringBuffer();
  for (var i = 0; i < cues.length; i++) {
    final c = cues[i];
    buf.writeln('${i + 1}');
    buf.writeln('${srtTime(c.start)} --> ${srtTime(c.end)}');
    buf.writeln(c.text);
    if (i != cues.length - 1) buf.writeln();
  }
  return buf.toString().trimRight();
}

/// 词级时间戳合并成句：间隔 [gap] 内的词合并，遇到句末标点断句。
List<SubtitleCue> mergeWordCues(List<SubtitleCue> words, {Duration gap = const Duration(milliseconds: 500)}) {
  if (words.isEmpty) return const [];
  final sorted = [...words]..sort((a, b) => a.start.compareTo(b.start));
  final out = <SubtitleCue>[];
  var buf = <String>[];
  var start = sorted.first.start;
  var end = sorted.first.end;

  bool sentenceEnd(String w) {
    final t = w.trim();
    if (t.isEmpty) return false;
    return '.!?。！？'.contains(t[t.length - 1]);
  }

  void flush() {
    if (buf.isEmpty) return;
    out.add(SubtitleCue(start, end, buf.join(' ')));
    buf = <String>[];
  }

  for (final w in sorted) {
    if (buf.isNotEmpty && w.start - end > gap) {
      flush();
      start = w.start;
    }
    if (buf.isEmpty) start = w.start;
    buf.add(w.text);
    end = w.end;
    if (sentenceEnd(w.text)) {
      flush();
    }
  }
  flush();
  return out;
}

/// 把总时长切成固定长度的区间，用于长音频分段识别（Groq 25MB / 端侧 VAD）。
/// 返回 (起点, 终点) 区间列表，最后一段不超过 [total]。
List<({Duration start, Duration end})> planAudioChunks(
  Duration total, {
  Duration chunk = const Duration(minutes: 5),
}) {
  if (total <= Duration.zero || chunk <= Duration.zero) return const [];
  final out = <({Duration start, Duration end})>[];
  var cursor = Duration.zero;
  while (cursor < total) {
    final next = cursor + chunk;
    final end = next > total ? total : next;
    out.add((start: cursor, end: end));
    cursor = end;
  }
  return out;
}
