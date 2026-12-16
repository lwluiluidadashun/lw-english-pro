import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:whisper_flutter_new/whisper_flutter_new.dart';
import 'auto_subtitle.dart';

/// 自动字幕服务：ffmpeg 抽音轨 → whisper.cpp 识别 → SRT 落库。
/// 端侧离线，模型首次使用从 hf-mirror 下载（不进 APK）。
class SubtitleService {
  /// 国内可用的模型镜像（README 官方推荐）。
  static const String modelHost = 'https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main';

  /// 抽音轨 ffmpeg 命令：转成 16kHz 单声道 pcm_s16le wav（whisper.cpp 要求）。
  /// 做成纯函数便于单测。
  static String extractAudioCommand(String inputPath, String outputPath) {
    return '-y -i "$inputPath" -vn -ac 1 -ar 16000 -c:a pcm_s16le "$outputPath"';
  }

  /// 音频临时文件路径（放在应用支持目录的 asr 子目录）。
  static Future<String> audioTempPath(String materialTitle) async {
    final dir = await getApplicationSupportDirectory();
    final asrDir = Directory(p.join(dir.path, 'asr'));
    if (!asrDir.existsSync()) await asrDir.create(recursive: true);
    final safe = materialTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return p.join(asrDir.path, '$safe.wav');
  }

  /// SRT 落盘路径（与手动导入的字幕同一目录，播放器读法一致）。
  static Future<String> srtPathFor(int materialId) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'subtitles'));
    if (!dir.existsSync()) await dir.create(recursive: true);
    return p.join(dir.path, 'auto_${materialId}_${DateTime.now().millisecondsSinceEpoch}.srt');
  }

  /// 抽音轨。返回 wav 路径。
  static Future<String> extractAudio(String mediaPath, String outPath) async {
    final cmd = extractAudioCommand(mediaPath, outPath);
    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      final logs = await session.getLogs();
      final tail = logs.isEmpty ? '' : logs.last.getMessage();
      throw Exception('抽音轨失败：$tail');
    }
    final f = File(outPath);
    if (!f.existsSync() || f.lengthSync() < 1000) {
      throw Exception('抽音轨结果为空，视频可能没有音轨');
    }
    return outPath;
  }

  /// 识别一段 wav，返回带时间轴的字幕段落。
  /// [model] 选择模型；[onProgress] 用于下载/识别阶段提示。
  static Future<List<SubtitleCue>> transcribe(
    String wavPath, {
    WhisperModel model = WhisperModel.tiny,
    Duration? clampTo,
    void Function(String)? onProgress,
  }) async {
    onProgress?.call('准备识别引擎…');
    final whisper = Whisper(model: model, downloadHost: modelHost);
    onProgress?.call(model == WhisperModel.tiny ? '首次使用下载 tiny 模型（约 75MB）…' : '下载 base 模型（约 142MB）…');
    final resp = await whisper.transcribe(
      transcribeRequest: TranscribeRequest(
        audio: wavPath,
        isNoTimestamps: false, // 要时间戳
        isTranslate: false, // 英文字幕用原文，不翻译成英文
        language: 'en', // 英文精听场景锁定英文，提速提准
        threads: 2,
      ),
    );
    onProgress?.call('整理字幕时间轴…');

    // 优先用结构化 segments（毫秒 = 原始整数×10）
    final segs = resp.segments;
    if (segs != null && segs.isNotEmpty) {
      final cues = <SubtitleCue>[];
      for (final s in segs) {
        var text = s.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text.isEmpty) continue;
        var end = s.toTs;
        if (clampTo != null && end > clampTo) end = clampTo;
        if (end < s.fromTs) end = s.fromTs;
        cues.add(SubtitleCue(s.fromTs, end, text));
      }
      if (cues.isNotEmpty) return cues;
    }

    // 兜底：解析 text 里的时间戳文本
    return parseWhisperSegments(resp.text, clampTo: clampTo);
  }

  /// 完整流程：视频 → wav → 字幕段落 → SRT 文本。
  /// [cleanupAudio] 识别完成后是否删除临时 wav（默认删，省空间）。
  static Future<({String srt, List<SubtitleCue> cues})> generateFromVideo(
    String mediaPath, {
    String? title,
    WhisperModel model = WhisperModel.tiny,
    Duration? clampTo,
    void Function(String)? onProgress,
    bool cleanupAudio = true,
  }) async {
    final wav = await audioTempPath(title ?? p.basename(mediaPath));
    onProgress?.call('抽取音轨…');
    await extractAudio(mediaPath, wav);
    try {
      final cues = await transcribe(wav, model: model, clampTo: clampTo, onProgress: onProgress);
      if (cues.isEmpty) throw Exception('未识别出字幕（音频可能无人声或声音太小）');
      return (srt: cuesToSrt(cues), cues: cues);
    } finally {
      if (cleanupAudio) {
        try {
          File(wav).deleteSync();
        } catch (_) {}
      }
    }
  }
}
