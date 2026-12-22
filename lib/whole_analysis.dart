/// 全篇语法解析纯函数层：导出提示词 + 把 AI 返回的整篇结果按句号分配到各行。
/// 只做计算，不碰 IO / UI。复用 analysis.dart 的单句解析器，口径一致。
library;

import 'dart:convert';

import 'ai.dart';
import 'analysis.dart';
import 'analysis_level.dart';

/// 链路 B（复制给豆包）专用的「词根词缀可选规则」。
/// 只约束 grammar 数组的内容写法，不改五字段 schema、不新增字段、不影响逐句对应。
/// 抽成常量：单一事实源，测试可单独断言，链路 A 不引用即零回归。
const String kDoubaoVocabularyRule =
    '词根词缀（可选，只放 grammar 数组内，不新增字段）：仅对句中确有把握、'
    '且对高中生记忆有价值的实词，在 grammar 中以"词汇：……"开头补前缀/词根/后缀及含义，'
    '优先结构清楚的词（如 organized、immediately、subscribe、routine）；'
    '基础短语、功能词和没有把握的词一律不写，不硬凑；'
    '只讲构词，不把词源历史演变当词根词缀写。';

/// 导出给豆包/大模型的提示词：要求按句号返回 JSON 数组。
/// [level] 只追加讲解深度约束，不改四块 schema；默认档与原版逐字一致。
///
/// [forDoubao] 只切换「交付形态」相关措辞，不碰四块 schema/清单/上下文约束：
///  - false（链路 A 在线 BYOK）：要求「只返回 JSON 数组」，API 直接解析，零回归；
///  - true（链路 B 复制给豆包）：追加词根词缀可选规则 + 要求生成可下载的 .json 文件
///    并生成前自检——豆包能出文件卡片，交付闭环交给它，App 只负责导入校验。
/// 两种模式都保留「句子如下：」锚点，system/user 切分口径不变。
String buildWholePrompt(List<String> lines,
    {String level = kDefaultAnalysisLevel, bool forDoubao = false}) {
  final buf = StringBuffer();
  final instruction = analysisLevelInstruction(level);
  if (instruction.isNotEmpty) buf.writeln(instruction);
  buf.writeln('请逐句分析下面的英文字幕，严格按输入的句子顺序和行号返回。');
  buf.writeln('返回一个 JSON 数组，每个元素形如：');
  buf.writeln('{"index": 行号, "translation": "整句中文翻译", '
      '"structure": ["意群1","意群2"], "phrases": [{"phrase":"词组","meaning":"中文"}], '
      '"grammar": ["语法要点"]}');
  // 语法要点检查清单与单句共用一份常量，避免两份口径分裂；只放 system 段，
  // 不进 user 句子列表，默认档行为不变（清单不是档位约束）。
  buf.writeln(AiService.grammarChecklist);
  buf.writeln('这是同一段连续字幕，请结合前后句上下文翻译与讲解：代词和省略的指代、'
      '多义词取舍、人名与术语译法保持全篇一致；仍严格按输入行号逐句返回，'
      '不合并、不拆分、不增删条目。');
  if (forDoubao) {
    // 词根词缀规则只进链路 B：放 system 段、句子锚点之前，不污染 user 句子列表。
    buf.writeln(kDoubaoVocabularyRule);
    buf.writeln('请把结果生成为一个可下载的 .json 文件（文件名：逐句解析.json），'
        '文件内容就是上面的 JSON 数组，不要只在对话里贴文本。'
        '生成前自检：数组条数必须等于字幕行数、index 从 1 连续到 N 不缺号不跳号、'
        '每条恰好五个字段、数组里不得混入裸数字/裸字符串等非对象元素；'
        '发现不符先修正再生成文件。');
  } else {
    buf.writeln('只返回 JSON 数组，不要其他文字。');
  }
  buf.writeln('句子如下：');
  for (var i = 0; i < lines.length; i++) {
    buf.writeln('${i + 1}. ${lines[i]}');
  }
  return buf.toString();
}

/// 导入前校验结果：ok=true 才可入库；其余字段用于向用户指出具体问题。
/// 设计原则（对齐交接契约）：宁可报错指出缺哪条，绝不静默丢行或覆盖。
class WholeImportValidation {
  final bool ok;
  final int count; // JSON 数组实际条数（非 JSON 为 0）
  final List<int> missing; // 1..N 中缺失的行号
  final List<int> duplicate; // 重复出现的行号
  final List<int> invalid; // 越界/缺字段/结构非法的条号（index 或 1-based 序号）
  final String message; // 面向用户的一句话说明

  const WholeImportValidation({
    required this.ok,
    required this.count,
    required this.missing,
    required this.duplicate,
    required this.invalid,
    required this.message,
  });

  static const String _kFields = 'translation/structure/phrases/grammar';
}

/// 整篇导入前置校验（只做纯计算，不碰 IO/UI）。
///
/// 契约：JSON 数组，每条含 index(1-based) + 五个字段；
/// index 从 1 连续到 N，不合并/拆分/增删；phrases 只含 phrase/meaning。
///
/// 校验项：
///  1. 条数 == lineCount；缺的行号进 [missing]
///  2. index 重复进 [duplicate]（拒绝后者覆盖前者）
///  3. index 越界、缺任一字段、phrases 结构非法 → [invalid]
///  4. 空数组字段不算缺（语法"不硬凑"，简单句可无词组/语法点）
///
/// 非 JSON（【句N】分段文本）不在本校验器范围——由 [parseWholeAnalysis] 兜底，
/// 这里返回 ok 且不误杀，避免破坏既有分段导入链路。
WholeImportValidation validateWholeImport(String raw, {required int lineCount}) {
  final text = raw.trim();
  if (text.isEmpty || lineCount <= 0) {
    return const WholeImportValidation(
        ok: false,
        count: 0,
        missing: [],
        duplicate: [],
        invalid: [],
        message: '内容为空或字幕行数为 0');
  }

  // 是否 JSON 数组：复用与 _tryJsonArray 相同的围栏剥离/范围截取口径
  var t = text;
  if (t.startsWith('```')) {
    t = t.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
    final fence = t.lastIndexOf('```');
    if (fence > 0) t = t.substring(0, fence);
  }
  final i = t.indexOf('[');
  final j = t.lastIndexOf(']');
  // 以 [ 开头却没有闭合 ]：是坏 JSON，不是分段文本，必须拦下（不许静默放行）
  if (i == 0 && j <= i) {
    return const WholeImportValidation(
        ok: false,
        count: 0,
        missing: [],
        duplicate: [],
        invalid: [],
        message: 'JSON 数组未闭合，请确认文件以 ] 结尾且完整');
  }
  // 分段文本（无 JSON 数组）→ 不误杀，交给解析器兜底
  if (i < 0 || j <= i) {
    return WholeImportValidation(
        ok: true,
        count: 0,
        missing: const [],
        duplicate: const [],
        invalid: const [],
        message: '非 JSON 格式，按【句N】分段解析（不做字段契约校验）');
  }

  List<dynamic> decoded;
  try {
    final v = jsonDecode(t.substring(i, j + 1));
    if (v is! List) {
      return WholeImportValidation(
          ok: false,
          count: 0,
          missing: const [],
          duplicate: const [],
          invalid: const [],
          message: '顶层不是 JSON 数组');
    }
    decoded = v;
  } catch (_) {
    return const WholeImportValidation(
        ok: false,
        count: 0,
        missing: [],
        duplicate: [],
        invalid: [],
        message: 'JSON 解析失败，请确认文件完整、以 ] 结尾');
  }

  final seen = <int>[];
  final duplicate = <int>[];
  final invalid = <int>[];
  final badFields = <int>[];

  for (var pos = 0; pos < decoded.length; pos++) {
    final e = decoded[pos];
    if (e is! Map) {
      invalid.add(pos + 1);
      continue;
    }
    final m = e.cast<String, dynamic>();
    final oneBased = _readIndex(m);
    if (oneBased == null) {
      invalid.add(pos + 1);
      continue;
    }
    if (seen.contains(oneBased)) {
      if (!duplicate.contains(oneBased)) duplicate.add(oneBased);
    } else {
      seen.add(oneBased);
    }
    if (oneBased < 1 || oneBased > lineCount) {
      invalid.add(oneBased);
    }

    // 五字段存在性（空数组合法，缺键非法）
    for (final f in const ['translation', 'structure', 'phrases', 'grammar']) {
      if (!m.containsKey(f)) {
        if (!badFields.contains(oneBased)) badFields.add(oneBased);
      }
    }
    // phrases 结构：只认 phrase/meaning 两键
    final phrases = m['phrases'];
    if (phrases is List) {
      for (final p in phrases) {
        if (p is! Map) {
          if (!badFields.contains(oneBased)) badFields.add(oneBased);
          break;
        }
        final keys = p.keys.map((k) => k.toString()).toSet();
        if (!keys.every((k) => k == 'phrase' || k == 'meaning')) {
          if (!badFields.contains(oneBased)) badFields.add(oneBased);
          break;
        }
      }
    }
  }
  for (final b in badFields) {
    if (!invalid.contains(b)) invalid.add(b);
  }

  final missing = <int>[];
  for (var n = 1; n <= lineCount; n++) {
    if (!seen.contains(n)) missing.add(n);
  }

  final ok = decoded.length == lineCount &&
      missing.isEmpty &&
      duplicate.isEmpty &&
      invalid.isEmpty;
  final buf = StringBuffer();
  if (decoded.length != lineCount) {
    buf.write('条数 ${decoded.length} ≠ 字幕 $lineCount 行；');
  }
  if (missing.isNotEmpty) {
    buf.write('缺第 ${missing.join('、')} 条；');
  }
  if (duplicate.isNotEmpty) {
    buf.write('行号重复 ${duplicate.join('、')}；');
  }
  if (invalid.isNotEmpty) {
    buf.write('行号越界或字段不合法（第 ${invalid.join('、')} 条，需含 ${WholeImportValidation._kFields}）；');
  }
  if (ok) buf.write('校验通过');

  return WholeImportValidation(
    ok: ok,
    count: decoded.length,
    missing: missing,
    duplicate: duplicate,
    invalid: invalid,
    message: buf.toString(),
  );
}

/// 解析全篇 AI 返回，输出 {行号(0-based): 解析结果}。
/// 支持两种格式：
/// A) JSON 数组，元素带 index/line/句号/line_index 等行号键（1-based）
/// B) 【句N】/ 句N： 分段文本，每段走 AnalysisService.parseImported
Map<int, AnalysisResult> parseWholeAnalysis(String raw, {required int lineCount}) {
  final text = raw.trim();
  if (text.isEmpty || lineCount <= 0) return {};

  final jsonMap = _tryJsonArray(text, lineCount);
  if (jsonMap != null) return jsonMap;

  return _trySegmented(text, lineCount);
}

Map<int, AnalysisResult>? _tryJsonArray(String text, int lineCount) {
  var t = text;
  if (t.startsWith('```')) {
    t = t.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
    final fence = t.lastIndexOf('```');
    if (fence > 0) t = t.substring(0, fence);
  }
  final i = t.indexOf('[');
  final j = t.lastIndexOf(']');
  if (i < 0 || j <= i) return null;
  try {
    final decoded = jsonDecode(t.substring(i, j + 1));
    if (decoded is! List) return null;
    final out = <int, AnalysisResult>{};
    for (final e in decoded) {
      if (e is! Map) continue;
      final m = e.cast<String, dynamic>();
      final oneBased = _readIndex(m);
      if (oneBased == null) continue;
      final idx = oneBased - 1;
      if (idx < 0 || idx >= lineCount) continue;
      final elementJson = json.encode(m);
      final parsed = AnalysisService.parseImported(elementJson);
      if (!parsed.isEmpty) out[idx] = parsed;
    }
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}

int? _readIndex(Map<String, dynamic> m) {
  for (final key in ['index', 'line', 'line_index', 'lineIndex', 'no', 'num', '序号', '句号', '行号']) {
    final v = m[key];
    if (v is int) return v;
    if (v is String) {
      final digits = RegExp(r'\d+').firstMatch(v)?.group(0);
      if (digits != null) return int.tryParse(digits);
    }
  }
  return null;
}

Map<int, AnalysisResult> _trySegmented(String text, int lineCount) {
  final out = <int, AnalysisResult>{};
  // 支持「【句N】」「句N：」「第N句：」三种标题，标题独占一行。
  final head = RegExp(r'^\s*(?:【\s*句\s*(\d+)\s*】|句\s*(\d+)\s*[:：]?\s*$|第\s*(\d+)\s*句\s*[:：])');
  final lines = text.split(RegExp(r'\r?\n'));
  int? current;
  final buf = <String>[];
  void flush() {
    if (current == null) return;
    final idx = current - 1;
    if (idx >= 0 && idx < lineCount && buf.isNotEmpty) {
      final parsed = AnalysisService.parseImported(buf.join('\n'));
      if (!parsed.isEmpty) out[idx] = parsed;
    }
    buf.clear();
  }

  for (final line in lines) {
    final m = head.firstMatch(line);
    if (m != null) {
      flush();
      final numStr = m.group(1) ?? m.group(2) ?? m.group(3);
      current = int.tryParse(numStr ?? '');
      // 标题行冒号后若还有内容，一并收入。
      final rest = line.substring(m.end).trim();
      if (rest.isNotEmpty) buf.add(rest);
    } else if (current != null) {
      buf.add(line);
    }
  }
  flush();
  return out;
}
