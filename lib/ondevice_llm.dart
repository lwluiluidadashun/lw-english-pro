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

/// 语法解析提示词：只给字段名与规则，**绝不带示例值**。
/// 0.5B 小模型会把示例 JSON 原样抄回来当答案（真机截图实证：语群1/语法要点1），
/// 所以格式示例一律不进提示词，靠字段名 + 约束文字表达 schema。
String buildGrammarPrompt(String english, String translation) {
  return '你是英语精读老师。针对下面这句英文做语法解析。\n'
      '只输出一个 JSON 对象，不要 markdown 代码块，不要解释，不要复述提示词，不得使用示例文字。\n'
      '字段：structure=按意群切开的英文短语数组；'
      'phrases=重点词组数组，每项形如 {"phrase":"英文词组","meaning":"中文释义"}；'
      'grammar=语法要点中文数组；translation=中文译文字符串。\n'
      '内容必须来自这句英文本身；structure 里的片段拼起来要能还原原句。\n\n'
      '英文：$english\n参考译文：$translation';
}

/// 第一次输出被判为示例复读时的重试提示词：更短、只给待解析英文，不给任何格式示例。
String buildGrammarRetryPrompt(String english) {
  return '解析这句英文："$english"\n'
      '输出一行 JSON，键固定为 structure, phrases, grammar, translation。'
      'structure 用英文原句切分，phrases 每项含 phrase 与 meaning，'
      'grammar 用中文写要点，translation 给中文译文。'
      '内容必须来自这句英文，禁止输出示例文字或复述本提示词。';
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

/// 端侧解析出的重点词组（与 ai.dart 的 AiPhrase 解耦，保持纯函数层零依赖）。
class LlmPhrase {
  final String phrase;
  final String meaning;
  const LlmPhrase(this.phrase, this.meaning);
}

/// 语法解析结果。
class LlmGrammar {
  final List<String> structure;
  final List<String> grammar;
  final String translation;
  final List<LlmPhrase> phrases;

  const LlmGrammar({
    this.structure = const [],
    this.grammar = const [],
    this.translation = '',
    this.phrases = const [],
  });

  bool get isEmpty =>
      structure.isEmpty && grammar.isEmpty && phrases.isEmpty && translation.trim().isEmpty;
}

/// 提示词示例复读 / 模板文本的判定：小模型最容易把「格式示例」抄成答案。
/// 只认具体的示例值与模板前缀，不误伤真实解析内容。
bool isPromptEchoText(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return false;
  for (final k in const [
    '意群1', '意群2', '语群1', '语群2',
    '语法要点1', '语法要点2', '这句话的中文翻译是',
  ]) {
    if (s.contains(k)) return true;
  }
  return RegExp(r'^(意群|语群|语法要点|词组|重点词组|中文翻译)\s*\d*$').hasMatch(s);
}

/// 结果是否为「示例复读 / 空结果」——命中就不许入库、不许覆盖已有结果。
bool isPlaceholderGrammar(LlmGrammar g) {
  if (g.isEmpty) return true;
  final texts = <String>[
    ...g.structure,
    ...g.grammar,
    g.translation,
    for (final p in g.phrases) p.phrase,
    for (final p in g.phrases) p.meaning,
  ];
  if (texts.any(isPromptEchoText)) return true;
  if (g.translation.trim() == '中文翻译') return true;
  return false;
}

/// 覆盖保护：端侧只写「还没有结果」或「结果本身也是端侧」的行。
/// 已有 online / import / whole 结果的行一律不动，避免差结果覆盖豆包好结果。
Set<int> planOnDeviceOverwrite(Set<int> candidates, Map<int, String> existingSources) {
  final out = <int>{};
  for (final i in candidates) {
    final s = existingSources[i];
    if (s == null || s.isEmpty || s == 'ondevice') out.add(i);
  }
  return out;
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
      List<LlmPhrase> phraseList(String key) {
        final raw = m[key];
        if (raw is! List) return const [];
        return raw
            .map((e) {
              if (e is Map) {
                final mm = e.cast<String, dynamic>();
                return LlmPhrase(
                  (mm['phrase'] ?? mm['word'] ?? '').toString().trim(),
                  (mm['meaning'] ?? mm['translation'] ?? '').toString().trim(),
                );
              }
              final s = e.toString().trim();
              final hit = RegExp(r'^(.+?)\s*[-—–:：]\s*(.+)$').firstMatch(s);
              return hit != null
                  ? LlmPhrase(hit.group(1)!.trim(), hit.group(2)!.trim())
                  : LlmPhrase(s, '');
            })
            .where((p) => p.phrase.isNotEmpty)
            .toList();
      }
      return LlmGrammar(
        structure: strList('structure'),
        grammar: strList('grammar'),
        translation: (m['translation'] ?? '').toString(),
        phrases: phraseList('phrases'),
      );
    } catch (_) {
      // 落到纯文本处理。
    }
  }
  final cleaned = cleanLlmOutput(raw);
  return LlmGrammar(grammar: cleaned.isEmpty ? const [] : [cleaned]);
}
