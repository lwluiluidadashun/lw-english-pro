/// 端侧 GGUF 大模型纯函数层：模型登记、翻译/语法提示词、输出清洗与解析。
/// 只做计算，不碰 IO / llamadart / UI，便于单测。
///
/// 模型按需从 hf-mirror 下载到 App 私有目录（不进 APK），由 ondevice_llm_service.dart
/// 加载 llamadart 引擎；本层只定义口径。
library;

import 'dart:convert';

/// 翻译模型：腾讯 Hy-MT2 1.8B（Q4_K_M），英→中专用。
const String kLlmTranslateModel = 'hy-mt2-1.8b-q4km';
/// 语法模型：Qwen2.5-0.5B Instruct（Q4_K_M），通用 instruction。
const String kLlmGrammarModel = 'qwen2.5-0.5b-instruct-q4km';

const String _kMirror = 'https://hf-mirror.com';

/// 模型任务类型（设置页切换用）。
enum LlmTask { translate, grammar }

String llmTaskLabel(LlmTask t) => switch (t) {
      LlmTask.translate => '英→中翻译（Hy-MT2）',
      LlmTask.grammar => '语法解析（Qwen2.5）',
    };

/// GGUF 文件名。
String llmModelFileName(String key) => '$key.gguf';

/// 下载 URL（hf-mirror 国内可达）。
String llmModelUrl(String key) {
  final path = switch (key) {
    kLlmTranslateModel =>
      '/tencent/Hy-MT2-1.8B-GGUF/resolve/main/Hy-MT2-1.8B-Q4_K_M.gguf',
    kLlmGrammarModel =>
      '/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf',
    _ => '',
  };
  return '$_kMirror$path';
}

/// 精确字节数（2026-12-17 hf-mirror HEAD 实测）；未知返回 0。
int llmModelBytes(String key) => switch (key) {
      kLlmTranslateModel => 1133080448,
      kLlmGrammarModel => 491400032,
      _ => 0,
    };

/// 翻译提示词：要求只输出中文译文。
String buildTranslatePrompt(String english) {
  return '你是英译中翻译引擎。把下面的英文逐字准确翻译成中文，'
      '只输出中文译文，不要解释、不要加引号、不要输出原文。\n\n英文：$english';
}

/// 语法解析提示词：要求输出固定 JSON。
String buildGrammarPrompt(String english, String translation) {
  return '你是英语精读老师。针对这句英文做语法解析，只输出 JSON（不要 markdown 代码块），格式：\n'
      '{"structure":["意群1","意群2"],"grammar":["语法要点1","语法要点2"],"translation":"中文翻译"}\n\n'
      '英文：$english\n参考译文：$translation';
}

/// 清洗模型输出：去掉 chat 模板残留标记、首尾引号、译文前缀，取第一行非空。
String cleanLlmOutput(String raw) {
  var s = raw.trim();
  // 去掉常见的 chat 模板控制标记。
  s = s.replaceAll(RegExp(r'<\|(im_start|im_end|endoftext|assistant|user)\|>'), '');
  // 标签去掉后可能残留独立成行的角色词（如 "assistant"），逐行丢掉。
  s = s.split(RegExp(r'\r?\n'))
      .where((line) => !RegExp(r'^\s*(?i:assistant|user|system)\s*$').hasMatch(line))
      .join('\n')
      .trim();
  // 去掉「译文：」「翻译：」等前缀。
  s = s.replaceFirst(RegExp(r'^(译文|翻译|中文)[:：]\s*'), '');
  // 去掉首尾成对的引号。
  if (s.length >= 2 &&
      ((s.startsWith('"') && s.endsWith('"')) ||
          (s.startsWith('“') && s.endsWith('”')))) {
    s = s.substring(1, s.length - 1);
  }
  // 多行只取第一行非空（防模型续写解释）。
  for (final line in s.split(RegExp(r'\r?\n'))) {
    final t = line.trim();
    if (t.isNotEmpty) return t;
  }
  return '';
}

/// 语法解析结果。
class LlmGrammar {
  final List<String> structure;
  final List<String> grammar;
  final String translation;

  const LlmGrammar({
    this.structure = const [],
    this.grammar = const [],
    this.translation = '',
  });
}

/// 从模型输出解析语法结果；支持代码围栏 JSON，失败则整段当语法说明。
LlmGrammar parseLlmGrammar(String raw) {
  var t = raw.trim();
  if (t.startsWith('```')) {
    t = t.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
    final fence = t.lastIndexOf('```');
    if (fence > 0) t = t.substring(0, fence);
  }
  final i = t.indexOf('{');
  final j = t.lastIndexOf('}');
  if (i >= 0 && j > i) {
    try {
      final m = jsonDecode(t.substring(i, j + 1)) as Map<String, dynamic>;
      List<String> strList(String key) => ((m[key] as List?) ?? [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      return LlmGrammar(
        structure: strList('structure'),
        grammar: strList('grammar'),
        translation: (m['translation'] ?? '').toString(),
      );
    } catch (_) {
      // 落到纯文本处理。
    }
  }
  final cleaned = cleanLlmOutput(raw);
  return LlmGrammar(grammar: cleaned.isEmpty ? const [] : [cleaned]);
}
