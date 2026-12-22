// 局部语义图视图：固定中心 + 环形布局（CustomPaint，零第三方图库依赖）。
// 只读展示 effect_graph.json 的已校验数据；不联网、不自动展开第二层。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../semantic_graph.dart';

// 按拍板配色：synonym 蓝 / related 灰 / contrast 紫（虚线）/ word_family 绿 / confusable 红 / collocation 橙。
// v2.34.0：整体提亮一档（原 700–800 档偏暗），保持节点白字可读；图例共用本常量，自动同步。
const Map<String, Color> kSemanticGraphRelationColors = <String, Color>{
  'synonym': Color(0xFF3B82F6),
  'related': Color(0xFF64748B),
  'contrast': Color(0xFF8B5CF6),
  'word_family': Color(0xFF16A34A),
  'confusable': Color(0xFFEF4444),
  'collocation': Color(0xFFEA580C),
};
const Color kSemanticGraphCenterColor = Color(0xFF3B82F6);
const Color kSemanticGraphPendingDotColor = Color(0xFFFFC857);
const Color kSemanticGraphPendingTextColor = Color(0xFF8A5A00);

Color semanticRelationColor(String type) =>
    kSemanticGraphRelationColors[type] ?? const Color(0xFF64748B);

class SemanticGraphView extends StatefulWidget {
  const SemanticGraphView({
    super.key,
    required this.graph,
    required this.layout,
    required this.onTapRelation,
    required this.onLongPressRelation,
    required this.onTapCenter,
    required this.onTapBlank,
  });

  final SemanticGraph graph;
  final SemanticGraphLayout layout;
  final ValueChanged<SemanticRelation> onTapRelation;
  final ValueChanged<SemanticRelation> onLongPressRelation;
  final VoidCallback onTapCenter;
  final VoidCallback onTapBlank;

  @override
  State<SemanticGraphView> createState() => _SemanticGraphViewState();
}

class _SemanticGraphViewState extends State<SemanticGraphView> {
  /// v2.34.0：按下中的节点 key（target|type），用于按压立体反馈；松开/取消即清空。
  String? _pressedKey;

  static String _keyOf(SemanticRelation r) => '${r.target}|${r.type}';

  void _pressAt(double scale, Offset local) {
    if (!mounted) return;
    final rel = semanticRelationAt(widget.layout, local.dx / scale, local.dy / scale);
    final key = rel == null ? null : _keyOf(rel);
    if (key != _pressedKey) setState(() => _pressedKey = key);
  }

  void _releasePress() {
    if (mounted && _pressedKey != null) setState(() => _pressedKey = null);
  }

  @override
  Widget build(BuildContext context) {
    final graph = widget.graph;
    final layout = widget.layout;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final width = constraints.maxWidth;
        final scale = width / kSemanticGraphCanvasWidth;
        final height = kSemanticGraphCanvasHeight * scale;
        return Semantics(
          label: '${graph.word.word} 局部语义图',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (TapDownDetails d) => _pressAt(scale, d.localPosition),
            onTapCancel: _releasePress,
            onTapUp: (TapUpDetails d) {
              _releasePress();
              final lx = d.localPosition.dx / scale;
              final ly = d.localPosition.dy / scale;
              if (semanticCenterAt(layout, lx, ly)) {
                widget.onTapCenter();
                return;
              }
              final rel = semanticRelationAt(layout, lx, ly);
              if (rel != null) {
                widget.onTapRelation(rel);
              } else {
                widget.onTapBlank();
              }
            },
            onLongPressStart: (LongPressStartDetails d) {
              final rel = semanticRelationAt(
                layout,
                d.localPosition.dx / scale,
                d.localPosition.dy / scale,
              );
              if (rel != null) widget.onLongPressRelation(rel);
            },
            child: SizedBox(
              width: width,
              height: height,
              child: CustomPaint(
                painter: _SemanticGraphPainter(
                  layout: layout,
                  word: graph.word,
                  showPendingBadge: graph.uiHint.showPendingBadge,
                  pressedKey: _pressedKey,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 图例（共享组件）：词条弹窗与直达预览页共用一份，避免两套颜色/文案漂移。
class SemanticGraphLegend extends StatelessWidget {
  const SemanticGraphLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final t in kSemanticRelationTypes.take(3)) _legendItem(t, cs),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final t in kSemanticRelationTypes.skip(3)) _legendItem(t, cs),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendItem(String type, ColorScheme cs) {
    final color = semanticRelationColor(type);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (type == 'contrast')
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 4, height: 2, color: color),
                const SizedBox(width: 2),
                Container(width: 4, height: 2, color: color),
              ],
            )
          else
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
            ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              '${semanticRelationLabel(type)} $type',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _SemanticGraphPainter extends CustomPainter {
  _SemanticGraphPainter({
    required this.layout,
    required this.word,
    required this.showPendingBadge,
    this.pressedKey,
  });

  final SemanticGraphLayout layout;
  final SemanticWord word;
  final bool showPendingBadge;

  /// v2.34.0：按下中的节点 key（target|type），画阴影+下移做立体反馈。
  final String? pressedKey;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / kSemanticGraphCanvasWidth;
    canvas.save();
    canvas.scale(scale);

    final center = Offset(layout.centerX, layout.centerY);

    // 1) 连线：中心 → 节点；contrast 用虚线，其余实线（起点终点一眼可辨）
    for (final box in layout.nodes) {
      final color = semanticRelationColor(box.relation.type);
      final paint = Paint()
        ..color = color
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final to = Offset(box.centerX, box.centerY);
      if (box.relation.type == 'contrast') {
        _drawDashedLine(canvas, center, to, paint);
      } else {
        canvas.drawLine(center, to, paint);
      }
    }

    // 2) 外围节点 chip（v2.34.0：按下节点画阴影+下移，做「按键」立体反馈）
    for (final box in layout.nodes) {
      final pressed = pressedKey == '${box.relation.target}|${box.relation.type}';
      final dy = pressed ? 2.0 : 0.0;
      final rect = Rect.fromLTRB(box.left, box.top + dy, box.right, box.bottom + dy);
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(10));
      if (pressed) {
        // 阴影层：不位移、半透明黑，露出下移节点的上缘即成凹陷感。
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.shift(const Offset(0, -1)), const Radius.circular(10)),
          Paint()..color = Colors.black.withValues(alpha: 0.22),
        );
      }
      canvas.drawRRect(rr, Paint()..color = semanticRelationColor(box.relation.type));

      _paintCenteredText(
        canvas,
        box.relation.target,
        TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.1,
        ),
        Offset(box.centerX, box.centerY - 6.5 + dy),
        box.width - 12,
      );
      _paintCenteredText(
        canvas,
        semanticRelationLabel(box.relation.type),
        TextStyle(
          color: Colors.white.withValues(alpha: 0.88),
          fontSize: 9.5,
          height: 1.1,
        ),
        Offset(box.centerX, box.centerY + 9.5 + dy),
        box.width - 12,
      );

      if (showPendingBadge && box.relation.reviewStatus == 'pending') {
        final dot = Offset(box.right - 7, box.top + 6 + dy);
        canvas.drawCircle(dot, 3.4, Paint()..color = kSemanticGraphPendingDotColor);
        canvas.drawCircle(
          dot,
          3.4,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    }

    // 3) 中心圆（最大）
    canvas.drawCircle(center, layout.centerRadius, Paint()..color = kSemanticGraphCenterColor);
    _paintCenteredText(
      canvas,
      word.word,
      const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700, height: 1.1),
      Offset(layout.centerX, layout.centerY - 12),
      layout.centerRadius * 1.7,
    );
    _paintCenteredText(
      canvas,
      word.phoneticUs,
      TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 9.5, height: 1.1),
      Offset(layout.centerX, layout.centerY + 4),
      layout.centerRadius * 1.7,
    );
    _paintCenteredText(
      canvas,
      word.briefMeaning,
      TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 9.5, height: 1.1),
      Offset(layout.centerX, layout.centerY + 18),
      layout.centerRadius * 1.62,
    );
    if (showPendingBadge && word.reviewStatus == 'pending') {
      final dot = Offset(layout.centerX + 34, layout.centerY - 34);
      canvas.drawCircle(dot, 4, Paint()..color = kSemanticGraphPendingDotColor);
      canvas.drawCircle(
        dot,
        4,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
    }

    canvas.restore();
  }

  void _paintCenteredText(Canvas canvas, String text, TextStyle style, Offset center, double maxWidth) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 1,
      ellipsis: '…',
    )..layout(minWidth: 0, maxWidth: math.max(10, maxWidth));
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint, {double dash = 4, double gap = 3}) {
    final total = (b - a).distance;
    if (total <= 0) return;
    final dir = (b - a) / total;
    var pos = 0.0;
    while (pos < total) {
      final end = math.min(pos + dash, total);
      canvas.drawLine(a + dir * pos, a + dir * end, paint);
      pos = end + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _SemanticGraphPainter oldDelegate) {
    return oldDelegate.layout != layout ||
        oldDelegate.word != word ||
        oldDelegate.showPendingBadge != showPendingBadge ||
        oldDelegate.pressedKey != pressedKey;
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {required this.background, required this.foreground});

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: TextStyle(fontSize: 11, color: foreground)),
    );
  }
}

/// 搭配节点详情：只展示 JSON 自带说明（target_gloss / note / sense_scope / 来源），不联网查词。
Future<void> showSemanticCollocationSheet(BuildContext context, SemanticRelation relation) {
  final cs = Theme.of(context).colorScheme;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    relation.target,
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: cs.onSurface),
                  ),
                  const _Pill('搭配 · collocation', background: Color(0xFFE9EEF3), foreground: Color(0xFF3D4D5D)),
                  if (relation.reviewStatus == 'pending')
                    const _Pill('待核验', background: Color(0xFFFFF1D6), foreground: kSemanticGraphPendingTextColor),
                ],
              ),
              const SizedBox(height: 10),
              if (relation.targetGloss.isNotEmpty) ...[
                Text(
                  relation.targetGloss,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.primary),
                ),
                const SizedBox(height: 6),
              ],
              Text(
                relation.note,
                style: TextStyle(fontSize: 13, height: 1.65, color: cs.onSurface),
              ),
              if (relation.senseScope.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '义项范围：${relation.senseScope}',
                  style: TextStyle(fontSize: 12, height: 1.55, color: cs.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                '来源：${relation.source} · 许可：${relation.license}\n'
                'review_status：${relation.reviewStatus} · 不自动联网查词',
                style: TextStyle(fontSize: 11, height: 1.6, color: cs.outline),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('知道了'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
