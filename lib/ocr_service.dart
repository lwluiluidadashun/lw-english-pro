/// 硬字幕 OCR 兜底服务：ffmpeg 按框选区抽帧 → ML Kit bundled 端侧识别 → 合并成字幕。
///
/// 定位：有人声的视频优先用 ASR；本服务用于「无音轨 / ASR 失败」且用户手动
/// 框选了字幕区域的场景。识别全程在手机本地完成，不联网、不上传。
/// 产物是与 ASR 同构的 SubtitleCue，共用 cuesToSrt 生成 SRT 落库。
library;

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'asr_chunks.dart' show parseFfprobeDurationMs;
import 'auto_subtitle.dart' show SubtitleCue, cuesToSrt;
import 'ocr_bilingual.dart';
import 'ocr_logic.dart';

/// OCR 抽帧临时目录约定（应用支持目录下 ocr_frames/<标签>/）。
Future<Directory> ocrFramesDir(String tag) async {
  final base = await getApplicationSupportDirectory();
  final safe = tag.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final dir = Directory(p.join(base.path, 'ocr_frames', safe));
  if (!dir.existsSync()) await dir.create(recursive: true);
  return dir;
}

/// OCR 结果：生成的 SRT 文本 + 字幕段落 + 抽帧数 / 有效句数（供进度与验收展示）。
class OcrResult {
  final String srt;
  final List<SubtitleCue> cues;
  final int frameCount;
  final int recognizedFrameCount;

  const OcrResult({
    required this.srt,
    required this.cues,
    required this.frameCount,
    required this.recognizedFrameCount,
  });
}

/// 双语 OCR 结果：双行 SRT（英文+中文）+ 字幕对 + 抽帧数。
class OcrBilingualResult {
  final String srt;
  final List<BilingualPair> pairs;
  final int frameCount;
  final int enRecognized;
  final int zhRecognized;

  const OcrBilingualResult({
    required this.srt,
    required this.pairs,
    required this.frameCount,
    required this.enRecognized,
    required this.zhRecognized,
  });
}

/// ML Kit 脚本映射：双语识别要用对应引擎（chinese 需 gradle 显式引入模型包）。
TextRecognitionScript _scriptFor(OcrLang lang) => switch (lang) {
      OcrLang.english => TextRecognitionScript.latin,
      OcrLang.chinese => TextRecognitionScript.chinese,
    };

class OcrService {
  /// 探测媒体时长（毫秒），供预览帧时间夹取；失败返回 0，由界面提示「时长未知」。
  /// 复用 asr_chunks.dart 的 ffprobe 解析纯函数，不另立第二套时长口径。
  static Future<int> probeMediaDurationMs(String mediaPath) async {
    try {
      final session = await FFprobeKit.getMediaInformation(mediaPath);
      final info = session.getMediaInformation();
      final d = parseFfprobeDurationMs(info?.getDuration());
      return d == null ? 0 : d.inMilliseconds;
    } catch (_) {
      return 0;
    }
  }

  /// 单帧试识别：用于「框完先试一帧让用户确认」。
  /// [lang] 指定用哪套引擎（默认英文/拉丁）；中文框传 chinese。
  /// 帧已由 extractPreviewFrame 裁到框内，这里返回识别到的最靠上高置信行，无则 null。
  static Future<String?> probeFrame(
    String framePath, {
    OcrLang lang = OcrLang.english,
  }) async {
    final recognizer = TextRecognizer(script: _scriptFor(lang));
    try {
      final input = InputImage.fromFilePath(framePath);
      final recognized = await recognizer.processImage(input);
      return _firstLine(recognized);
    } finally {
      recognizer.close();
    }
  }

  /// 完整流程：视频 → 按框选区抽帧 → 逐帧识别 → 合并 → SRT。
  ///
  /// [region] 是视频原始画面上的归一化框选区；[intervalSec] 抽帧间隔（默认1秒）；
  /// [onProgress] 返回阶段文案与 0~1 进度；[cleanupFrames] 完成后是否删除临时帧。
  static Future<OcrResult> generateFromVideo(
    String mediaPath, {
    required String tag,
    required OcrRegion region,
    double intervalSec = 1.0,
    bool Function()? cancelled,
    void Function(String stage, double progress)? onProgress,
    bool cleanupFrames = true,
  }) async {
    final dir = await ocrFramesDir(tag);
    // 清空上一次残留，避免旧帧混入。
    for (final f in dir.listSync()) {
      if (f is File && f.path.endsWith('.jpg')) f.deleteSync();
    }
    final pattern = p.join(dir.path, 'f_%04d.jpg');

    onProgress?.call('按框选区域抽帧…', 0.02);
    final cmd = ocrFrameCommand(mediaPath, pattern, region, intervalSec: intervalSec);
    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      throw Exception('抽帧失败：请确认视频可解码、框选区域有效');
    }
    final frames = dir.listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.jpg'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    if (frames.isEmpty) throw Exception('没有抽出任何帧（视频可能太短）');

    onProgress?.call('本地识别文字（不联网）…', 0.1);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final samples = <({int timeMs, String text})>[];
    try {
      for (var i = 0; i < frames.length; i++) {
        if (cancelled?.call() ?? false) {
          throw Exception('已取消');
        }
        final recognized = await recognizer.processImage(
          InputImage.fromFilePath(frames[i].path),
        );
        // 帧已在 ffmpeg 阶段裁到框内，这里只取整帧里最靠上的高置信行。
        final line = _firstLine(recognized);
        if (line != null) {
          samples.add((timeMs: ocrFrameTimeMs(i + 1, intervalSec: intervalSec), text: line));
        }
        onProgress?.call(
          '识别中 ${i + 1}/${frames.length} 帧',
          0.1 + 0.85 * (i + 1) / frames.length,
        );
      }
    } finally {
      recognizer.close();
    }

    onProgress?.call('合并字幕时间轴…', 0.97);
    final cues = mergeTextSamples(samples, frameIntervalMs: (intervalSec * 1000).round());
    if (cues.isEmpty) {
      throw Exception('框选区域内没识别到稳定的英文句子：试试重框字幕行，或换 base/更清晰素材');
    }
    final result = OcrResult(
      srt: cuesToSrt(cues),
      cues: cues,
      frameCount: frames.length,
      recognizedFrameCount: samples.length,
    );
    if (cleanupFrames) {
      for (final f in frames) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    onProgress?.call('完成', 1.0);
    return result;
  }

  /// 双语 OCR 完整流程：视频 → 英文框/中文框各抽帧 → 双引擎识别 → 时间配对 → 双行 SRT。
  /// [regions] 为用户的双框；两框用同一抽帧间隔，帧号天然对齐。
  static Future<OcrBilingualResult> generateBilingualFromVideo(
    String mediaPath, {
    required String tag,
    required BilingualRegions regions,
    double intervalSec = 1.0,
    bool Function()? cancelled,
    void Function(String stage, double progress)? onProgress,
    bool cleanupFrames = true,
  }) async {
    final dir = await ocrFramesDir('${tag}_bi');
    for (final f in dir.listSync()) {
      if (f is File && f.path.endsWith('.jpg')) f.deleteSync();
    }
    final enPattern = p.join(dir.path, 'en_%04d.jpg');
    final zhPattern = p.join(dir.path, 'zh_%04d.jpg');

    onProgress?.call('按双框区域抽帧…', 0.02);
    final enCmd = ocrFrameCommand(mediaPath, enPattern, regions.english, intervalSec: intervalSec);
    final zhCmd = ocrFrameCommand(mediaPath, zhPattern, regions.chinese, intervalSec: intervalSec);
    final enSession = await FFmpegKit.execute(enCmd);
    final zhSession = await FFmpegKit.execute(zhCmd);
    final enRc = await enSession.getReturnCode();
    final zhRc = await zhSession.getReturnCode();
    if (!ReturnCode.isSuccess(enRc) || !ReturnCode.isSuccess(zhRc)) {
      throw Exception('抽帧失败：请确认视频可解码、两个框选区域有效');
    }
    final enFrames = _sortedJpgs(dir, 'en_');
    final zhFrames = _sortedJpgs(dir, 'zh_');
    if (enFrames.isEmpty) throw Exception('英文框没有抽出任何帧（视频可能太短）');

    onProgress?.call('本地双语识别（不联网）…', 0.1);
    final enSamples = <({int timeMs, String text})>[];
    final zhSamples = <({int timeMs, String text})>[];
    final enRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final zhRecognizer = TextRecognizer(script: TextRecognitionScript.chinese);
    final total = enFrames.length + zhFrames.length;
    var done = 0;
    try {
      for (var i = 0; i < enFrames.length; i++) {
        if (cancelled?.call() ?? false) throw Exception('已取消');
        final recognized = await enRecognizer.processImage(
          InputImage.fromFilePath(enFrames[i].path),
        );
        final line = _firstLine(recognized);
        if (line != null) {
          enSamples.add((timeMs: ocrFrameTimeMs(i + 1, intervalSec: intervalSec), text: line));
        }
        done++;
        onProgress?.call('英文识别 ${i + 1}/${enFrames.length} 帧', 0.1 + 0.85 * done / total);
      }
      for (var i = 0; i < zhFrames.length; i++) {
        if (cancelled?.call() ?? false) throw Exception('已取消');
        final recognized = await zhRecognizer.processImage(
          InputImage.fromFilePath(zhFrames[i].path),
        );
        final line = _firstLine(recognized);
        if (line != null) {
          zhSamples.add((timeMs: ocrFrameTimeMs(i + 1, intervalSec: intervalSec), text: line));
        }
        done++;
        onProgress?.call('中文识别 ${i + 1}/${zhFrames.length} 帧', 0.1 + 0.85 * done / total);
      }
    } finally {
      enRecognizer.close();
      zhRecognizer.close();
    }

    onProgress?.call('双语字幕配对…', 0.97);
    final intervalMs = (intervalSec * 1000).round();
    final enCues = mergeTextSamples(enSamples, frameIntervalMs: intervalMs);
    final zhCues = mergeTextSamples(zhSamples, frameIntervalMs: intervalMs);
    if (enCues.isEmpty) {
      throw Exception('英文框没识别到稳定句子：试试重框英文行，或换更清晰素材');
    }
    final pairs = pairBilingualCues(enCues, zhCues);
    final result = OcrBilingualResult(
      srt: bilingualCuesToSrt(pairs),
      pairs: pairs,
      frameCount: enFrames.length,
      enRecognized: enSamples.length,
      zhRecognized: zhSamples.length,
    );
    if (cleanupFrames) {
      for (final f in [...enFrames, ...zhFrames]) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    onProgress?.call('完成', 1.0);
    return result;
  }

  static List<File> _sortedJpgs(Directory dir, String prefix) {
    return dir.listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.jpg') && p.basename(f.path).startsWith(prefix))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  /// 从识别结果里取最靠上的高置信行（英文或中文均可）。
  /// 帧已在 ffmpeg 阶段裁到框内，行 boundingBox.top 是相对裁剪图的纵坐标，
  /// 直接按它排序即可；无需再做比例换算。
  static String? _firstLine(RecognizedText recognized) {
    final lines = <({double top, String text})>[];
    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        if ((line.confidence ?? 0.0) < 0.5) continue;
        final txt = normalizeOcrText(line.text);
        if (txt.isNotEmpty) {
          lines.add((top: line.boundingBox.top.toDouble(), text: txt));
        }
      }
    }
    if (lines.isEmpty) return null;
    lines.sort((a, b) => a.top.compareTo(b.top));
    return lines.first.text;
  }

  /// 抽一帧用于「试识别」预览（复用 thumbnail.dart 的抽帧命令思路）。
  static Future<String> extractPreviewFrame(
    String mediaPath,
    String tag, {
    required int timeMs,
    required OcrRegion region,
  }) async {
    final dir = await ocrFramesDir(tag);
    // 文件名带时间点：换预览时间时 FileImage 不会命中同路径的旧帧缓存；
    // 顺手清掉上一张，避免临时目录堆积。
    final out = p.join(dir.path, 'preview_$timeMs.jpg');
    for (final f in dir.listSync()) {
      if (f is File &&
          f.path != out &&
          f.path.endsWith('.jpg') &&
          p.basename(f.path).startsWith('preview_')) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    final cmd = ocrPreviewCommand(mediaPath, out, timeMs, region);
    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) throw Exception('试识别抽帧失败');
    return out;
  }
}
