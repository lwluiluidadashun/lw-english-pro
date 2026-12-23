// v2.42.0：欧路明亮配色与立体按钮护栏（纯函数内容断言，不依赖渲染）。
// 钉两件事：①易混与搭配在浅底/深字/连线三层都拉开反差（不是只改一个色号）；
// ②每个节点浅底配深字的对比度达到正文可读线，避免为了「明亮」牺牲辨识度。
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:engpro/widgets/semantic_graph_view.dart';

double _srgb(double s) =>
    s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _srgb(c.r) + 0.7152 * _srgb(c.g) + 0.0722 * _srgb(c.b);

double _contrast(Color a, Color b) {
  final l1 = _luminance(a);
  final l2 = _luminance(b);
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

double _hue(Color c) {
  final r = c.r, g = c.g, b = c.b;
  final max = math.max(r, math.max(g, b));
  final min = math.min(r, math.min(g, b));
  final d = max - min;
  if (d == 0) return 0;
  double h;
  if (max == r) {
    h = 60 * (((g - b) / d) % 6);
  } else if (max == g) {
    h = 60 * ((b - r) / d + 2);
  } else {
    h = 60 * ((r - g) / d + 4);
  }
  return h < 0 ? h + 360 : h;
}

double _hueDistance(Color a, Color b) {
  final d = (_hue(a) - _hue(b)).abs();
  return math.min(d, 360 - d);
}

void main() {
  const types = <String>[
    'synonym', 'related', 'contrast', 'word_family', 'confusable', 'collocation',
  ];

  group('v2.42.0 欧路明亮配色', () {
    test('三套调色板键齐全：连线、浅底、深字一一对应', () {
      for (final t in types) {
        expect(kSemanticGraphRelationColors.containsKey(t), isTrue, reason: '缺连线色 $t');
        expect(kSemanticGraphNodeFills.containsKey(t), isTrue, reason: '缺浅底 $t');
        expect(kSemanticGraphNodeInks.containsKey(t), isTrue, reason: '缺深字 $t');
        expect(semanticRelationColor(t), kSemanticGraphRelationColors[t]);
        expect(semanticNodeFill(t), kSemanticGraphNodeFills[t]);
        expect(semanticNodeInk(t), kSemanticGraphNodeInks[t]);
      }
      expect(semanticRelationColor('unknown'), kSemanticGraphRelationColors['related']);
      expect(semanticNodeFill('unknown'), kSemanticGraphNodeFills['related']);
      expect(semanticNodeInk('unknown'), kSemanticGraphNodeInks['related']);
    });

    test('易混（浅玫红）与搭配（浅琥珀）三重反差，显著大于旧红橙', () {
      final cf = semanticNodeFill('confusable');
      final cl = semanticNodeFill('collocation');
      final ci = semanticNodeInk('confusable');
      final cj = semanticNodeInk('collocation');
      final cr = semanticRelationColor('confusable');
      final co = semanticRelationColor('collocation');
      expect(cf, isNot(equals(cl)), reason: '浅底必须分开');
      expect(ci, isNot(equals(cj)), reason: '深字必须分开');
      expect(cr, isNot(equals(co)), reason: '连线必须分开');
      // 旧配色 0xFFEF4444(0°) vs 0xFFEA580C(25°) 仅差约 25°；新配色 0xFFE11D48 vs 0xFFF59E0B 差约 51°。
      expect(_hueDistance(cr, co), greaterThanOrEqualTo(45), reason: '易混与搭配连线色相反差不够');
      expect(_hueDistance(ci, cj), greaterThanOrEqualTo(45), reason: '易混与搭配文字色相反差不够');
      expect(_hueDistance(cr, co), greaterThan(_hueDistance(const Color(0xFFEF4444), const Color(0xFFEA580C))));
    });

    test('浅底配深字对比度 ≥ 4.5:1（WCAG AA 正文），不因明亮牺牲可读', () {
      for (final t in types) {
        final c = _contrast(semanticNodeFill(t), semanticNodeInk(t));
        expect(c, greaterThanOrEqualTo(4.5), reason: '$t 浅底深字对比度仅 ${c.toStringAsFixed(2)}:1');
      }
    });

    test('中心圆保持饱和蓝作焦点，不与近义连线同色', () {
      expect(kSemanticGraphCenterColor, isNot(equals(semanticRelationColor('synonym'))));
      expect(_contrast(kSemanticGraphCenterColor, Colors.white), greaterThanOrEqualTo(4.5));
    });
  });
}
