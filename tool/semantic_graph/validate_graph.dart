// 电脑端校验 CLI：只做参数读取与结果输出，校验规则全部复用 lib/semantic_graph.dart。
// 用法：dart run tool/semantic_graph/validate_graph.dart [JSON 路径]

import 'dart:io';

import 'package:engpro/semantic_graph.dart';

void main(List<String> args) {
  final path = args.isNotEmpty ? args.first : 'assets/semantic_graph/effect_graph.json';
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('文件不存在：$path');
    exitCode = 2;
    return;
  }
  final raw = file.readAsStringSync();
  final result = parseSemanticGraph(raw);
  if (result.ok) {
    final graph = result.graph!;
    final targets = graph.relations.map((SemanticRelation r) => r.target.toLowerCase()).toSet();
    stdout.writeln('OK  $path');
    stdout.writeln('    中心词：${graph.word.word}；关系 ${graph.relations.length} 条；总节点 ${1 + targets.length}（上限 $kSemanticGraphMaxNodes）；辨析 ${graph.distinctions.length} 条');
    final pending = graph.relations.where((SemanticRelation r) => r.reviewStatus == 'pending' && r.manualDraft).length;
    stdout.writeln('    手工草稿 pending：$pending / ${graph.relations.length} 条关系');
    return;
  }
  stdout.writeln('FAIL  $path');
  stdout.writeln('    共 ${result.issues.length} 条问题：');
  for (final issue in result.issues) {
    stdout.writeln('    - $issue');
  }
  exitCode = 1;
}
