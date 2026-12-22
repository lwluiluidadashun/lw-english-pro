import 'dart:convert';

import 'ai.dart';

/// 语法解析结果（在线与离线统一结构）
class AnalysisResult {
  String translation;
  List<String> structure; // 意群拆分
  List<AiPhrase> phrases; // 重点词组
  List<String> grammar; // 语法要点
  String? rawText; // 离线导入的原文（保留）
  AnalysisResult({
    this.translation = '',
    List<String>? structure,
    List<AiPhrase>? phrases,
    List<String>? grammar,
    this.rawText,
  })  : structure = structure ?? <String>[],
        phrases = phrases ?? <AiPhrase>[],
        grammar = grammar ?? <String>[];

  bool get isEmpty =>
      translation.isEmpty && structure.isEmpty && phrases.isEmpty && grammar.isEmpty;

  Map<String, dynamic> toJson() => {
        'translation': translation,
        'structure': structure,
        'phrases': phrases.map((p) => {'phrase': p.phrase, 'meaning': p.meaning}).toList(),
        'grammar': grammar,
        if (rawText != null) 'raw': rawText,
      };

  factory AnalysisResult.fromJson(Map<String, dynamic> m) => AnalysisResult(
        translation: (m['translation'] ?? '').toString(),
        structure: ((m['structure'] as List?) ?? []).map((e) => e.toString()).toList(),
        phrases: ((m['phrases'] as List?) ?? []).map((e) {
          if (e is Map) {
            final mm = e.cast<String, dynamic>();
            return AiPhrase((mm['phrase'] ?? '').toString(), (mm['meaning'] ?? '').toString());
          }
          return AiPhrase('$e', '');
        }).toList(),
        grammar: ((m['grammar'] as List?) ?? []).map((e) => e.toString()).toList(),
        rawText: m['raw'] as String?,
      );

  static AnalysisResult fromAi(AiExplain e) => AnalysisResult(
        translation: e.translation,
        structure: e.structure,
        phrases: e.phrases,
        grammar: e.grammar,
      );
}

/// 语法分析服务
///
/// 两条路：
/// 1. 在线解析 —— 调用用户自己的 AI（DeepSeek 等），走 AiService.explain
/// 2. 离线导入 —— 解析豆包/其他 AI 导出的文本（JSON 或 Markdown），不需要联网
class AnalysisService {
  /// 在线解析
  static Future<AnalysisResult> analyzeOnline(String sentence) async {
    final e = await AiService.explain(sentence);
    return AnalysisResult.fromAi(e);
  }

  /// 离线导入：解析外部 AI 输出的文本
  /// 支持两种格式：
  /// A) JSON：{"translation":"…","structure":[…],"phrases":[…],"grammar":[…]}
  ///    也支持豆包常见的 {"1.翻译":"…","2.意群":"…"} 这类中文键
  /// B) Markdown/纯文本：按「小标题 + 内容」自动拆分
  static AnalysisResult parseImported(String raw) {
    final text = raw.trim();
    if (text.isEmpty) throw Exception('内容为空');

    // 先试 JSON
    final json = _tryJson(text);
    if (json != null) return json;

    // 再试 Markdown 分段
    final md = _parseMarkdown(text);
    if (md != null) return md;

    // 最后当成纯翻译
    return AnalysisResult(translation: text, rawText: text);
  }

  static AnalysisResult? _tryJson(String text) {
    var t = text.trim();
    // 去掉 markdown 代码块围栏
    if (t.startsWith('```')) {
      t = t.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      if (t.endsWith('```')) t = t.substring(0, t.length - 3);
    }
    final i = t.indexOf('{');
    final j = t.lastIndexOf('}');
    if (i < 0 || j <= i) return null;
    try {
      final m = jsonDecode(t.substring(i, j + 1));
      if (m is! Map) return null;
      final map = m.cast<String, dynamic>();

      // 英文键
      if (map.containsKey('translation') ||
          map.containsKey('structure') ||
          map.containsKey('phrases') ||
          map.containsKey('grammar')) {
        return AnalysisResult.fromJson(map);
      }

      // 中文键（豆包等常用）
      final out = AnalysisResult();
      for (final entry in map.entries) {
        final k = entry.key;
        final v = entry.value;
        final kk = k.replaceAll(RegExp(r'[0-9.、\s]'), '');
        if (v is String) {
          if (kk.contains('翻译') || kk.contains('译文') || kk.contains('意思')) {
            out.translation = v;
          } else if (kk.contains('意群') || kk.contains('结构')) {
            out.structure.addAll(_splitLines(v));
          } else if (kk.contains('词组') || kk.contains('短语') || kk.contains('搭配')) {
            out.phrases.addAll(_parsePhrases(v));
          } else if (kk.contains('语法') || kk.contains('要点') || kk.contains('讲解') || kk.contains('分析')) {
            out.grammar.addAll(_splitLines(v));
          }
        } else if (v is List) {
          if (kk.contains('意群') || kk.contains('结构')) {
            out.structure.addAll(v.map((e) => '$e'.replaceFirst(RegExp(r'^[\s\-•*\d.、]+'), '').trim()).where((e) => e.isNotEmpty).toList());
          } else if (kk.contains('词组') || kk.contains('短语')) {
            out.phrases.addAll(_parsePhrases(v));
          } else if (kk.contains('语法') || kk.contains('要点')) {
            out.grammar.addAll(v.map((e) => '$e'.replaceFirst(RegExp(r'^[\s\-•*\d.、]+'), '').trim()).where((e) => e.isNotEmpty).toList());
          }
        } else if (v is Map) {
          // 形如 {"phrase":"…","meaning":"…"}
          final mm = v.cast<String, dynamic>();
          if (mm.containsKey('phrase') || mm.containsKey('word')) {
            out.phrases.add(AiPhrase(
              (mm['phrase'] ?? mm['word'] ?? '').toString(),
              (mm['meaning'] ?? mm['translation'] ?? '').toString(),
            ));
          }
        }
      }
      if (out.isEmpty) return null;
      out.rawText = text;
      return out;
    } catch (_) {
      return null;
    }
  }

  static List<String> _splitLines(String v) => v
      .split(RegExp(r'[\r\n]+'))
      .map((s) => s.replaceFirst(RegExp(r'^[\s\-•*\d.、)）]+'), '').trim())
      .where((s) => s.isNotEmpty)
      .toList();

  static List<AiPhrase> _parsePhrases(dynamic v) {
    final out = <AiPhrase>[];
    if (v is String) {
      for (final line in _splitLines(v)) {
        final m = RegExp(r'^(.+?)\s*[-—–:：]\s*(.+)$').firstMatch(line);
        if (m != null) {
          out.add(AiPhrase(m.group(1)!.trim(), m.group(2)!.trim()));
        } else {
          out.add(AiPhrase(line, ''));
        }
      }
    } else if (v is List) {
      for (final e in v) {
        if (e is Map) {
          final mm = e.cast<String, dynamic>();
          out.add(AiPhrase(
            (mm['phrase'] ?? mm['word'] ?? mm['term'] ?? '').toString(),
            (mm['meaning'] ?? mm['translation'] ?? mm['desc'] ?? '').toString(),
          ));
        } else {
          final s = '$e'.trim();
          final m = RegExp(r'^(.+?)\s*[-—–:：]\s*(.+)$').firstMatch(s);
          if (m != null) {
            out.add(AiPhrase(m.group(1)!.trim(), m.group(2)!.trim()));
          } else if (s.isNotEmpty) {
            out.add(AiPhrase(s, ''));
          }
        }
      }
    }
    return out;
  }

  /// Markdown / 纯文本分段解析
  static AnalysisResult? _parseMarkdown(String text) {
    final lines = text.split(RegExp(r'\r?\n'));
    final out = AnalysisResult();
    String section = '';
    final buf = <String, List<String>>{};

    for (final raw in lines) {
      var line = raw.trim();
      if (line.isEmpty) continue;

      // 剥掉 Markdown 标题符号与加粗标记
      var isHeading = false;
      final hm = RegExp(r'^(#{1,6})\s*(.+)$').firstMatch(line);
      if (hm != null) {
        line = hm.group(2)!.trim();
        isHeading = true;
      }
      // 剥离加粗标记（可能只包住标签，如「**翻译**：内容」）
      // 注意：Dart 的 replaceAll 不支持 $1 分组引用，必须用 replaceAllMapped
      line = line.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1) ?? '').trim();
      // 单星号斜体：只处理整行被包住的情况（避免误伤乘法/星号）
      if (line.startsWith('*') && line.endsWith('*') && line.length > 2) {
        line = line.substring(1, line.length - 1).trim();
      }

      // 情况一：标签与内容同行（如「翻译：xxx」「1. 意群：xxx」）
      final inline = RegExp(
        r'^(?:\*\*)?\s*([0-9一二三四五六七八九十.、\s]{0,6}[\u4e00-\u9fa5A-Za-z]{2,12})\s*[:：]\s*(.*)$',
      ).firstMatch(line);
      if (inline != null) {
        final label = inline.group(1)!.trim();
        final content = inline.group(2)!.trim();
        if (label.isNotEmpty) {
          final sec = _normalizeSection(label);
          if (content.isEmpty) {
            // 纯标题，内容在后续行
            section = sec;
            buf.putIfAbsent(section, () => <String>[]);
          } else {
            // 标题+内容同行，直接归入该节
            section = sec;
            buf.putIfAbsent(section, () => <String>[]).add(content);
          }
          continue;
        }
      }

      // 情况二：独立标题行（Markdown # 标题，或「翻译：」结尾，或【翻译】）
      final head = RegExp(
        r'^(?:【([^】]{1,12})】|(?:\*\*)?\s*([0-9一二三四五六七八九十.、\s]{0,6}[\u4e00-\u9fa5A-Za-z]{2,12})\s*[:：]\s*$)',
      ).firstMatch(line);
      if (head != null) {
        final label = (head.group(1) ?? head.group(2) ?? '').trim();
        if (label.isNotEmpty) {
          section = _normalizeSection(label);
          buf.putIfAbsent(section, () => <String>[]);
          continue;
        }
      }

      // 情况三：Markdown 标题（剥掉 # 之后）——标签本身没有冒号
      if (isHeading) {
        final sec = _normalizeSection(line);
        if (sec != 'grammar' || _looksLikeLabel(line)) {
          section = sec;
          buf.putIfAbsent(section, () => <String>[]);
          continue;
        }
      }

      if (section.isEmpty) {
        // 还没进任何小节，先当翻译
        out.translation = out.translation.isEmpty ? line : '${out.translation}\n$line';
        continue;
      }
      buf.putIfAbsent(section, () => <String>[]).add(line);
    }

    if (out.translation.isEmpty && buf.isEmpty) return null;
    for (final entry in buf.entries) {
      final items = entry.value;
      if (entry.key == 'translation') {
        out.translation = out.translation.isEmpty ? items.join('\n') : '${out.translation}\n${items.join('\n')}';
      } else if (entry.key == 'structure') {
        out.structure.addAll(items.map((e) => e.replaceFirst(RegExp(r'^[\s\-•*\d.、]+'), '').trim()).where((e) => e.isNotEmpty));
      } else if (entry.key == 'phrases') {
        out.phrases.addAll(_parsePhrases(items.join('\n')));
      } else if (entry.key == 'grammar') {
        out.grammar.addAll(items.map((e) => e.replaceFirst(RegExp(r'^[\s\-•*\d.、]+'), '').trim()).where((e) => e.isNotEmpty));
      }
    }
    if (out.isEmpty) return null;
    out.rawText = text;
    return out;
  }

  static String _normalizeSection(String label) {
    final l = label.replaceAll(RegExp(r'[0-9.、\s*#]'), '').trim();
    if (l.contains('翻译') || l.contains('译文') || l.contains('意思') || l.contains('句意')) {
      return 'translation';
    }
    if (l.contains('意群') || l.contains('结构') || l.contains('断句') || l.contains('拆分')) {
      return 'structure';
    }
    if (l.contains('词组') || l.contains('短语') || l.contains('搭配') ||
        l.contains('表达') || l.contains('重点句型') || l.contains('口语')) {
      return 'phrases';
    }
    if (l.contains('语法') || l.contains('要点') || l.contains('讲解') ||
        l.contains('分析') || l.contains('用词') || l.contains('语法点') ||
        l.contains('知识点') || l.contains('说明')) {
      return 'grammar';
    }
    return 'grammar';
  }

  /// 判断一个 Markdown 标题行是否像一个语义标签（而不是普通标题）
  static bool _looksLikeLabel(String s) {
    const labels = [
      '翻译', '译文', '意群', '结构', '断句', '拆分', '词组', '短语', '搭配',
      '表达', '语法', '要点', '讲解', '分析', '用词', '知识点', '说明', '口语句型',
    ];
    for (final l in labels) {
      if (s.contains(l)) return true;
    }
    return false;
  }
}
