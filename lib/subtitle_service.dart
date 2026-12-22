import 'dart:convert';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:whisper_flutter_new/whisper_flutter_new.dart';
import 'asr_chunks.dart';
import 'auto_subtitle.dart';
import 'model_download.dart';

/// 自动字幕服务：ffmpeg 抽音轨 → whisper.cpp 识别 → SRT 落库。
/// 端侧离线；模型下载由本服务接管（.part + 大小校验 + 原子改名），
/// 完成后把 modelDir 传给 Whisper，包自己不会再下载。
class SubtitleService {
  /// 国内可用的模型镜像（保留常量，供既有断言与后续扩展使用）。
  static const String modelHost = kModelHost;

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

  /// 确保模型文件完好就位，返回模型目录（供 Whisper 的 modelDir 使用）。
  /// 自己下载：写 .part → 校验字节数 → 原子改名；中途失败清理残文件。
  /// [onProgress] 给出真实字节进度，不再无条件显示「下载模型」。
  static Future<String> ensureModel(
    String modelName, {
    void Function(String)? onProgress,
  }) async {
    final dir = await getApplicationSupportDirectory();
    // 量化档放独立子目录，落盘成 ggml-base.bin（库按此名加载）；
    // 标准档仍在根目录，与历史路径兼容。两者互不覆盖。
    final suffix = modelDirSuffix(modelName);
    final modelDir = suffix.isEmpty ? dir : Directory(p.join(dir.path, 'asr', 'models', suffix));
    if (!modelDir.existsSync()) await modelDir.create(recursive: true);
    final path = p.join(modelDir.path, modelFileName(modelName));
    final expected = expectedModelBytes(modelName);
    final f = File(path);
    final state = modelFileState(
      exists: f.existsSync(),
      size: f.existsSync() ? f.lengthSync() : 0,
      expected: expected,
    );
    if (state == ModelFileState.complete) {
      onProgress?.call('模型已就绪（${_mb(expected)}），跳过下载');
      return modelDir.path;
    }
    if (state == ModelFileState.corrupt) {
      onProgress?.call('检测到不完整的模型文件，清理后重新下载…');
      try {
        f.deleteSync();
      } catch (_) {}
    }

    final partFile = File('$path.part');
    if (partFile.existsSync()) {
      try {
        partFile.deleteSync();
      } catch (_) {}
    }
    onProgress?.call('首次下载 $modelName 模型（${_mb(expected)}）…');

    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(modelDownloadUrl(kModelHost, modelName)));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw Exception('模型下载失败：HTTP ${resp.statusCode}（检查网络后重试）');
      }
      final total = resp.headers.contentLength > 0 ? resp.headers.contentLength : expected;
      final raf = partFile.openSync(mode: FileMode.write);
      var received = 0;
      var lastBucket = -1;
      try {
        await for (final chunk in resp) {
          raf.writeFromSync(chunk);
          received += chunk.length;
          final bucket = received ~/ (2 * 1024 * 1024);
          if (bucket != lastBucket) {
            lastBucket = bucket;
            onProgress?.call('下载 $modelName 模型 · ${formatDownloadProgress(received, total)}');
          }
        }
      } finally {
        await raf.close();
      }
      final actual = partFile.lengthSync();
      if (expected > 0 && actual != expected) {
        throw Exception('模型下载不完整（$actual / $expected 字节），已清理，请重试');
      }
      partFile.renameSync(path);
      onProgress?.call('模型下载完成，开始识别…');
      return modelDir.path;
    } catch (_) {
      if (partFile.existsSync()) {
        try {
          partFile.deleteSync();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close();
    }
  }

  static String _mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1);

  /// 库枚举名 → WhisperModel。只接受库支持的 6 档，未知回退 base。
  static WhisperModel _whisperEnum(String libName) => switch (libName) {
        'tiny' => WhisperModel.tiny,
        'base' => WhisperModel.base,
        'small' => WhisperModel.small,
        'medium' => WhisperModel.medium,
        'large-v1' => WhisperModel.largeV1,
        'large-v2' => WhisperModel.largeV2,
        _ => WhisperModel.base,
      };

  /// 识别一段 wav，返回带时间轴的字幕段落。
  /// [model] 选择模型；[onProgress] 用于下载/识别阶段提示。
  static Future<List<SubtitleCue>> transcribe(
    String wavPath, {
    WhisperModel model = WhisperModel.tiny,
    String? modelName,
    Duration? clampTo,
    void Function(String)? onProgress,
  }) async {
    onProgress?.call('准备识别引擎…');
    // [modelName] 是逻辑名（可含 base-q8），默认取枚举名；量化档靠它选独立目录。
    final logicalName = modelName ?? model.modelName;
    final modelDir = await ensureModel(logicalName, onProgress: onProgress);
    // 库枚举始终用标准名（base-q8 → base）；文件在独立目录，库按 ggml-base.bin 加载。
    final libEnum = _whisperEnum(libModelName(logicalName));
    // 显式传 modelDir：包内 _initModel 看到文件存在就直接复用，绝不会再自己下载。
    final whisper = Whisper(model: libEnum, modelDir: modelDir);
    onProgress?.call('本地识别中（${model.modelName} 模型，不联网）…');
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

  /// 探测 wav 时长（ffprobe 本地读取，不联网）。失败返回 null，交由调用方回退整段。
  static Future<Duration?> probeDuration(String path) async {
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final info = session.getMediaInformation();
      return parseFfprobeDurationMs(info?.getDuration());
    } catch (_) {
      return null;
    }
  }

  /// 断点目录：按素材标题 + 模型隔离，段号即文件名。放在 asr/checkpoints 下。
  static Future<Directory> checkpointDir(String materialTitle, String modelName) async {
    final dir = await getApplicationSupportDirectory();
    final safe = materialTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final d = Directory(p.join(dir.path, 'asr', 'checkpoints', '${safe}_$modelName'));
    if (!d.existsSync()) await d.create(recursive: true);
    return d;
  }

  static String _chunkPath(Directory dir, int index) => p.join(dir.path, 'chunk_$index.json');

  static Future<Set<int>> _loadCompleted(Directory dir, int total) async {
    final done = <int>{};
    for (var i = 0; i < total; i++) {
      final f = File(_chunkPath(dir, i));
      if (!f.existsSync()) continue;
      try {
        final decoded = jsonDecode(f.readAsStringSync());
        if (decodeChunkCheckpoint(decoded).isNotEmpty) done.add(i);
      } catch (_) {}
    }
    return done;
  }

  /// 切出一个识别窗口 wav，返回路径（调用方负责删）。
  static Future<String> _slice(String fullWav, AsrChunk chunk, String outPath) async {
    final session = await FFmpegKit.execute(sliceAudioCommand(fullWav, outPath, chunk));
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) throw Exception('切段 ${chunk.index} 失败');
    if (!File(outPath).existsSync() || File(outPath).lengthSync() < 44) {
      throw Exception('切段 ${chunk.index} 结果为空');
    }
    return outPath;
  }

  /// 识别单个窗口：切 wav → whisper → 平移到全局 → 归属区间过滤 → 写断点。
  static Future<List<SubtitleCue>> _transcribeChunk(
    String fullWav,
    String baseName,
    AsrChunk chunk, {
    required WhisperModel model,
    String? modelName,
    required Directory ckDir,
    void Function(String)? onProgress,
  }) async {
    final out = p.join(p.dirname(fullWav), '${baseName}_seg${chunk.index}.wav');
    final ckFile = File(_chunkPath(ckDir, chunk.index));
    try {
      await _slice(fullWav, chunk, out);
      final raw = await transcribe(
        out,
        model: model,
        modelName: modelName,
        clampTo: chunk.windowLength,
        onProgress: onProgress,
      );
      final shifted = shiftCues(raw, chunk.windowStart);
      final kept = cuesInRange(shifted, chunk);
      if (kept.isEmpty) throw Exception('段 ${chunk.index} 未识别出文字');
      await ckFile.writeAsString(encodeChunkCheckpoint(kept), flush: true);
      return kept;
    } finally {
      try {
        if (File(out).existsSync()) File(out).deleteSync();
      } catch (_) {}
    }
  }

  /// 完整流程：视频 → wav → 字幕段落 → SRT 文本。
  /// 短视频走整段识别（行为不变）；长视频按 5 分钟重叠切段 + 断点续跑。
  /// [cleanupAudio] 识别完成后是否删除临时 wav（默认删，省空间）。
  static Future<({String srt, List<SubtitleCue> cues})> generateFromVideo(
    String mediaPath, {
    String? title,
    WhisperModel model = WhisperModel.tiny,
    String? modelName,
    Duration? clampTo,
    void Function(String)? onProgress,
    bool cleanupAudio = true,
  }) async {
    final logicalName = modelName ?? model.modelName;
    final name = title ?? p.basename(mediaPath);
    final wav = await audioTempPath(name);
    onProgress?.call('抽取音轨…');
    await extractAudio(mediaPath, wav);
    try {
      final total = await probeDuration(wav);
      final chunks = total == null ? const <AsrChunk>[] : planAsrChunks(total);
      if (chunks.length <= 1) {
        final cues = await transcribe(wav, model: model, modelName: logicalName, clampTo: clampTo, onProgress: onProgress);
        if (cues.isEmpty) throw Exception('未识别出字幕（音频可能无人声或声音太小）');
        return (srt: cuesToSrt(cues), cues: cues);
      }

      // 长视频：逐段识别 + 断点续跑 + 失败重试一次。
      onProgress?.call('长视频分 ${chunks.length} 段识别，可中断续跑…');
      final base = p.basenameWithoutExtension(wav);
      // 断点按逻辑名隔离：base-q8 与 base 的识别结果可能不同，不能共用断点。
      final ckDir = await checkpointDir(name, logicalName);
      final completed = await _loadCompleted(ckDir, chunks.length);
      final todo = pendingChunks(chunks.length, completed);
      for (final index in todo) {
        final chunk = chunks[index];
        onProgress?.call('识别第 ${index + 1}/${chunks.length} 段（已完成 ${completed.length} 段）…');
        try {
          await _transcribeChunk(wav, base, chunk, model: model, modelName: logicalName, ckDir: ckDir, onProgress: onProgress);
        } catch (e) {
          final kind = classifyAsrFailure('$e', hasCues: false);
          if (!canRetry(kind)) rethrow;
          onProgress?.call('第 ${index + 1} 段网络抖动，重试一次…');
          await _transcribeChunk(wav, base, chunk, model: model, modelName: logicalName, ckDir: ckDir, onProgress: onProgress);
        }
      }

      // 读回全部断点（含之前完成的），按段号合并成整条时间轴。
      final allDone = await _loadCompleted(ckDir, chunks.length);
      final perChunk = <List<SubtitleCue>>[];
      for (var i = 0; i < chunks.length; i++) {
        final decoded = jsonDecode(File(_chunkPath(ckDir, i)).readAsStringSync());
        perChunk.add(decodeChunkCheckpoint(decoded));
      }
      final cues = stitchChunkCues(perChunk);
      if (cues.isEmpty) throw Exception('未识别出字幕（音频可能无人声或声音太小）');
      onProgress?.call('合并 ${allDone.length} 段完成，共 ${cues.length} 句…');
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
