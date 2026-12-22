/// 端侧 GGUF 大模型服务：按需下载模型（hf-mirror + .part 精确校验）→ llamadart 引擎推理。
/// 用于英文字幕→中文翻译（Hy-MT2）与全篇语法解析（Qwen2.5）。
/// 全程在手机本地，模型不进 APK、不上传任何字幕内容。
library;

import 'dart:io';

import 'package:llamadart/llamadart.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'model_download.dart' show formatDownloadProgress, modelFileState, ModelFileState;
import 'ondevice_llm.dart';

/// 端侧模型推理进度/阶段回调。
typedef LlmProgress = void Function(String stage, double progress);

class OnDeviceLlmService {
  /// 引擎缓存：同一模型只加载一次，避免逐句重复初始化（很慢）。
  static final Map<String, LlamaEngine> _engines = {};

  /// 模型文件绝对路径。
  static Future<String> modelPath(String key) async {
    final dir = await getApplicationSupportDirectory();
    return p.join(dir.path, 'gguf', llmModelFileName(key));
  }

  /// 确保模型就位，返回本地路径。写 .part → 校验字节 → 原子改名。
  static Future<String> ensureModel(String key, {LlmProgress? onProgress}) async {
    final path = await modelPath(key);
    final f = File(path);
    final expected = llmModelBytes(key);
    final state = modelFileState(
      exists: f.existsSync(),
      size: f.existsSync() ? f.lengthSync() : 0,
      expected: expected,
    );
    if (state == ModelFileState.complete) {
      onProgress?.call('模型已就绪，跳过下载', 1.0);
      return path;
    }
    if (state == ModelFileState.corrupt) {
      onProgress?.call('清理不完整模型文件…', 0.01);
      try {
        f.deleteSync();
      } catch (_) {}
    }
    final dir = File(path).parent;
    if (!dir.existsSync()) await dir.create(recursive: true);

    final part = File('$path.part');
    if (part.existsSync()) {
      try {
        part.deleteSync();
      } catch (_) {}
    }
    onProgress?.call('首次下载端侧模型（${(expected / 1024 / 1024).round()}MB）…', 0.02);
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(llmModelUrl(key)));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw Exception('模型下载失败：HTTP ${resp.statusCode}（检查网络后重试）');
      }
      final total = resp.headers.contentLength > 0 ? resp.headers.contentLength : expected;
      final raf = part.openSync(mode: FileMode.write);
      var received = 0;
      try {
        await for (final chunk in resp) {
          raf.writeFromSync(chunk);
          received += chunk.length;
          if (total > 0) {
            onProgress?.call(
              '下载模型 ${formatDownloadProgress(received, total)}',
              0.02 + 0.5 * received / total,
            );
          }
        }
      } finally {
        await raf.close();
      }
      final actual = part.lengthSync();
      if (expected > 0 && actual != expected) {
        throw Exception('模型下载不完整（$actual / $expected 字节），请重试');
      }
      part.renameSync(path);
      onProgress?.call('模型就绪，开始本地推理…', 0.55);
      return path;
    } catch (_) {
      if (part.existsSync()) {
        try {
          part.deleteSync();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close();
    }
  }

  /// 加载（或复用）引擎。
  static Future<LlamaEngine> _engine(String key, {LlmProgress? onProgress}) async {
    final cached = _engines[key];
    if (cached != null) return cached;
    final path = await ensureModel(key, onProgress: onProgress);
    final engine = await LlamaEngine.load(LlamaModel(ModelSource.path(path)));
    _engines[key] = engine;
    return engine;
  }

  /// 单条生成：给 system + user，返回模型原始文本。
  static Future<String> _generate(
    String key,
    String system,
    String user, {
    int maxTokens = 128,
    double temp = 0.8,
    LlmProgress? onProgress,
  }) async {
    final engine = await _engine(key, onProgress: onProgress);
    final reply = await engine.create(
      [
        LlamaChatMessage.fromText(role: LlamaChatRole.system, text: system),
        LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user),
      ],
      params: GenerationParams(maxTokens: maxTokens, temp: temp),
    ).text();
    return reply;
  }

  /// 逐句英→中翻译。返回与输入等长的中文列表（失败项保留空串）。
  static Future<List<String>> translateBatch(
    List<String> lines, {
    bool Function()? cancelled,
    LlmProgress? onProgress,
  }) async {
    final out = List<String>.filled(lines.length, '');
    if (lines.isEmpty) return out;
    for (var i = 0; i < lines.length; i++) {
      if (cancelled?.call() ?? false) throw Exception('已取消');
      final raw = await _generate(
        kLlmTranslateModel,
        '你是英译中翻译引擎，只输出中文译文。',
        buildTranslatePrompt(lines[i]),
        maxTokens: 96,
        onProgress: i == 0 ? onProgress : null,
      );
      out[i] = cleanLlmOutput(raw);
      onProgress?.call('翻译 ${i + 1}/${lines.length} 句', 0.55 + 0.45 * (i + 1) / lines.length);
    }
    return out;
  }

  /// 逐句语法解析。返回 0-based 行号 → 语法结果，以及「未出有效结果」跳过数。
  /// 0.5B 小模型会把提示词示例抄回来当答案：命中示例复读先换短提示词重试一次，
  /// 仍不合格就**不入库**并如实计数，绝不把模板文本当解析结果。
  static Future<({Map<int, LlmGrammar> items, int skipped})> grammarBatch(
    List<({int index, String english, String? translation})> items, {
    bool Function()? cancelled,
    LlmProgress? onProgress,
  }) async {
    final out = <int, LlmGrammar>{};
    var skipped = 0;
    if (items.isEmpty) return (items: out, skipped: 0);
    const system = '你是英语精读老师，只输出一个 JSON 对象，不要复述提示词，不要输出示例内容。';
    for (var i = 0; i < items.length; i++) {
      if (cancelled?.call() ?? false) throw Exception('已取消');
      final it = items[i];
      var parsed = parseLlmGrammar(await _generate(
        kLlmGrammarModel,
        system,
        buildGrammarPrompt(it.english, it.translation ?? ''),
        maxTokens: 256,
        temp: 0.15,
        onProgress: i == 0 ? onProgress : null,
      ));
      if (isPlaceholderGrammar(parsed)) {
        parsed = parseLlmGrammar(await _generate(
          kLlmGrammarModel,
          system,
          buildGrammarRetryPrompt(it.english),
          maxTokens: 256,
          temp: 0.05,
        ));
      }
      if (!isPlaceholderGrammar(parsed) && !parsed.isEmpty) {
        out[it.index] = parsed;
      } else {
        skipped++;
      }
      onProgress?.call(
        '语法解析 ${i + 1}/${items.length} 句'
        '${skipped > 0 ? '（跳过 $skipped 句未出有效结果）' : ''}',
        0.55 + 0.45 * (i + 1) / items.length,
      );
    }
    return (items: out, skipped: skipped);
  }

  /// 释放引擎（设置页切换模型/退出时调用）。
  static Future<void> disposeAll() async {
    for (final e in _engines.values) {
      try {
        await e.dispose();
      } catch (_) {}
    }
    _engines.clear();
  }
}
