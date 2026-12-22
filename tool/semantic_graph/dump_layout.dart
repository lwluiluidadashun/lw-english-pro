// 把局部语义图的真实布局导出为 JSON，供电脑端出图（预览/核对用，不参与 App 运行）。
//
// 用法（在工程根目录）：
//   dart run tool/semantic_graph/dump_layout.dart assets/semantic_graph/effect_graph.json
//
// 输出：canvas 尺寸、中心圆、每个外围节点的矩形/中心点/关系类型/待核验标记。
// 说明：坐标直接来自 lib/semantic_graph.dart 的 layoutSemanticGraphRing（唯一规则源），
// 与 App 内 CustomPaint 用的是同一份布局函数，不另写一套排版逻辑。
import 'dart:convert';
import 'dart:io';

import 'package:engpro/semantic_graph.dart';

void main(List<String> args) {
  final path = args.isNotEmpty
      ? args.first
      : 'assets/semantic_graph/effect_graph.json';
  final raw = File(path).readAsStringSync();
  final parsed = parseSemanticGraph(raw);
  if (!parsed.ok) {
    stderr.writeln('样例校验失败：${parsed.issues.join("; ")}');
    exitCode = 1;
    return;
  }
  final graph = parsed.graph!;
  final slice = sliceRelationsForDisplay(
    graph.relations,
    maxNodes: graph.uiHint.maxNodes,
  );
  final layout = layoutSemanticGraphRing(slice.visible);

  final payload = <String, Object?>{
    'word': <String, Object?>{
      'word': graph.word.word,
      'phoneticUk': graph.word.phoneticUk,
      'phoneticUs': graph.word.phoneticUs,
      'briefMeaning': graph.word.briefMeaning,
      'reviewStatus': graph.word.reviewStatus,
    },
    'canvas': <String, Object?>{
      'width': kSemanticGraphCanvasWidth,
      'height': kSemanticGraphCanvasHeight,
    },
    'center': <String, Object?>{
      'x': layout.centerX,
      'y': layout.centerY,
      'radius': layout.centerRadius,
    },
    'showPendingBadge': graph.uiHint.showPendingBadge,
    'pendingBadgeText': graph.uiHint.pendingBadgeText,
    'totalRelations': graph.relations.length,
    'hiddenCount': slice.hiddenCount,
    'nodes': <Map<String, Object?>>[
      for (final box in layout.nodes)
        <String, Object?>{
          'target': box.relation.target,
          'type': box.relation.type,
          'label': semanticRelationLabel(box.relation.type),
          'centerX': box.centerX,
          'centerY': box.centerY,
          'width': box.width,
          'height': box.height,
          'pending': box.relation.reviewStatus == 'pending',
          'gloss': box.relation.targetGloss,
        },
    ],
  };
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(payload));
}
