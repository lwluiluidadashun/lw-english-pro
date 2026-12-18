import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'analysis_level.dart';
import 'settings.dart';

class AiException implements Exception {
  final String message;
  AiException(this.message);
  @override
  String toString() => message;
}

class AiPhrase {
  final String phrase;
  final String meaning;
  AiPhrase(this.phrase, this.meaning);
}

class AiExplain {
  final String translation;
  final List<String> structure;
  final List<AiPhrase> phrases;
  final List<String> grammar;
  AiExplain(this.translation, this.structure, this.phrases, this.grammar);
}

class AiService {
  /// 单句句解的 system 提示词：公开常量，界面上可查看/复制，避免「发了什么不知道」。
  static const String explainSystemPrompt =
      '你是一位英语精读老师。用户给一句英文（来自视频字幕），请用简洁中文讲解。'
      '只输出 JSON（不要 markdown 代码块），格式：'
      '{"translation":"整句中文翻译","structure":["意群|中文",...],'
      '"phrases":[{"phrase":"词组","meaning":"释义"}],'
      '"grammar":["语法/搭配/发音要点，每条一句"]}';

  /// 实际发出的单句句解提示词：在固定 schema 前追加档位的讲解深度约束。
  static String explainSystemPromptFor(String level) =>
      withAnalysisLevel(explainSystemPrompt, level);

  static String get _endpoint {
    var b = AppSettings.aiBaseUrl.trim();
    if (b.endsWith('/')) b = b.substring(0, b.length - 1);
    if (b.endsWith('/chat/completions')) return b;
    return '$b/chat/completions';
  }

  static Future<String> _chat(
    List<Map<String, String>> messages, {
    double temperature = 0.3,
    int? maxTokens,
    int timeoutSeconds = 45,
  }) async {
    if (!AppSettings.aiConfigured) {
      throw AiException('未配置 AI：请到「设置」填入 Base URL / API Key / 模型');
    }
    try {
      final resp = await http
          .post(
            Uri.parse(_endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${AppSettings.aiApiKey}',
            },
            body: jsonEncode({
              'model': AppSettings.aiModel,
              'messages': messages,
              'temperature': temperature,
              // 整篇长 JSON 才给输出上限；单句保持服务端默认，不改变旧行为。
              'max_tokens': ?maxTokens,
            }),
          )
          .timeout(Duration(seconds: timeoutSeconds));
      if (resp.statusCode != 200) {
        final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
        throw AiException('AI 返回 ${resp.statusCode}：${body.length > 160 ? body.substring(0, 160) : body}');
      }
      final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final choices = data['choices'] as List?;
      if (choices == null || choices.isEmpty) throw AiException('AI 返回为空');
      final msg = choices.first['message'] as Map?;
      return (msg?['content'] ?? '').toString().trim();
    } on AiException {
      rethrow;
    } on SocketException {
      throw AiException('网络不通：请检查联网或 Base URL');
    } catch (e) {
      throw AiException('AI 调用失败：$e');
    }
  }

  /// 通用提示词调用（全篇解析等场景）：[system] 放格式要求，[user] 放材料。
  /// [maxTokens] / [timeoutSeconds] 由调用方按句数估算，见 `ai_request.dart`。
  static Future<String> sendPrompt(
    String system,
    String user, {
    double temperature = 0.3,
    int? maxTokens,
    int timeoutSeconds = 45,
  }) =>
      _chat([
        {'role': 'system', 'content': system},
        {'role': 'user', 'content': user},
      ], temperature: temperature, maxTokens: maxTokens, timeoutSeconds: timeoutSeconds);

  static String _stripFences(String s) {
    var t = s.trim();
    if (t.startsWith('```')) {
      t = t.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      if (t.endsWith('```')) t = t.substring(0, t.length - 3);
    }
    final i = t.indexOf('{');
    final j = t.lastIndexOf('}');
    if (i >= 0 && j > i) t = t.substring(i, j + 1);
    return t.trim();
  }

  /// AI 句解：翻译 + 意群 + 词组 + 语法点
  static Future<AiExplain> explain(String sentence) async {
    final content = await _chat([
      {'role': 'system', 'content': explainSystemPromptFor(AppSettings.analysisLevel)},
      {'role': 'user', 'content': sentence},
    ]);
    try {
      final m = jsonDecode(_stripFences(content)) as Map<String, dynamic>;
      final st = ((m['structure'] as List?) ?? []).map((e) => e.toString()).toList();
      final gr = ((m['grammar'] as List?) ?? []).map((e) => e.toString()).toList();
      final ph = ((m['phrases'] as List?) ?? []).map((e) {
        final mm = (e as Map).cast<String, dynamic>();
        return AiPhrase((mm['phrase'] ?? '').toString(), (mm['meaning'] ?? '').toString());
      }).toList();
      return AiExplain((m['translation'] ?? '').toString(), st, ph, gr);
    } catch (_) {
      return AiExplain(content, [], [], []);
    }
  }

  /// 语境释义（一句中文）
  static Future<String> defineInContext(String word, String sentence) async {
    return _chat([
      {
        'role': 'system',
        'content': '你是英语词典助手。用一句简洁中文说明所给单词在这句话里的意思，不超过 40 字，不要多余格式。',
      },
      {'role': 'user', 'content': '句子：$sentence\n单词：$word'},
    ]);
  }

  /// 翻译整句
  static Future<String> translate(String text) async {
    return _chat([
      {'role': 'system', 'content': '把下面英文翻译成自然流畅的中文，只输出译文。'},
      {'role': 'user', 'content': text},
    ]);
  }
}
