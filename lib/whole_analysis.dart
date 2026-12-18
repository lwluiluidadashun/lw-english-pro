/// 全篇语法解析纯函数层：导出提示词 + 把 AI 返回的整篇结果按句号分配到各行。
/// 只做计算，不碰 IO / UI。复用 analysis.dart 的单句解析器，口径一致。
library;

import 'dart:convert';

import 'analysis.dart';
import 'analysis_level.dart';

/// 导出给豆包/大模型的提示词：要求按句号返回 JSON 数组。
/// [level] 只追加讲解深度约束，不改四块 schema；默认档与原版逐字一致。
String buildWholePrompt(List<String> lines, {String level = kDefaultAnalysisLevel}) {
  final buf = StringBuffer();
  final instruction = analysisLevelInstruction(level);
  if (instruction.isNotEmpty) buf.writeln(instruction);
  buf.writeln('请逐句分析下面的英文字幕，严格按输入的句子顺序和行号返回。');
  buf.writeln('返回一个 JSON 数组，每个元素形如：');
  buf.writeln('{"index": 行号, "translation": "整句中文翻译", '
      '"structure": ["意群1","意群2"], "phrases": [{"phrase":"词组","meaning":"中文"}], '
      '"grammar": ["语法要点"]}');
  buf.writeln('这是同一段连续字幕，请结合前后句上下文翻译与讲解：代词和省略的指代、'
      '多义词取舍、人名与术语译法保持全篇一致；仍严格按输入行号逐句返回，'
      '不合并、不拆分、不增删条目。');
  buf.writeln('只返回 JSON 数组，不要其他文字。句子如下：');
  for (var i = 0; i < lines.length; i++) {
    buf.writeln('${i + 1}. ${lines[i]}');
  }
  return buf.toString();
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
