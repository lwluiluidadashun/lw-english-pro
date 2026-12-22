// 局部语义图直达入口 v2.28.0：解决「P0 只有一个样例词 effect，而现有素材里
// 没有独立单词 effect ⇒ 点词弹窗里的图谱区在真机上根本走不到」的可达性缺口。
//
// 本工程 testWidgets=0，不冒充 widget 像素测试：
// 纯函数层用真实 layout/slice 数据断言，UI 接线用源码护栏，最终观感以真机为准。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/semantic_graph.dart';

void main() {
  String src(String rel) => File(rel).readAsStringSync();
  final graph = parseSemanticGraph(src(kSemanticGraphSampleAsset)).graph!;

  group('入口可达性口径（纯函数）', () {
    test('v2.28.0：索引里收录多个词，预览入口按词查表', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      expect(index.words.length, greaterThanOrEqualTo(6));
      expect(index.entryFor('effect'), isNotNull);
      expect(index.entryFor('movement'), isNotNull);
      expect(index.entryFor('not_a_word'), isNull);
    });

    test('预览用的就是词条弹窗同一套切片与布局，节点数与顺序完全一致', () {
      final graph = parseSemanticGraph(src(kSemanticGraphSampleAsset)).graph!;
      final slice = sliceRelationsForDisplay(graph.relations, maxNodes: graph.uiHint.maxNodes);
      final layout = layoutSemanticGraphRing(slice.visible);
      expect(slice.visible.length, 9);
      expect(slice.hiddenCount, 0);
      expect(layout.nodes.length, 9);
      expect(
        layout.nodes.map((SemanticNodeBox b) => b.relation.target).toList(),
        slice.visible.map((SemanticRelation r) => r.target).toList(),
      );
    });

    test('affect/effect 辨析在样例里可查（预览页的辨析入口依赖它）', () {
      final d = findSemanticDistinctionForWord(graph, 'affect');
      expect(d, isNotNull);
      expect(d!.words.length, 2);
    });

    test('关系类型六类齐全，图例与配色一一对应', () {
      expect(kSemanticRelationTypes.length, 6);
      for (final t in kSemanticRelationTypes) {
        expect(semanticRelationLabel(t), isNotEmpty);
        expect(semanticRelationColorName(t), isNotEmpty);
      }
    });
  });

  group('直达入口接线（源码护栏）', () {
    test('预览页：走索引查表 + 复用同一套视图组件，不另造一套画法', () {
      final v = src('lib/widgets/semantic_graph_preview.dart');
      expect(v, contains('showSemanticGraphPreview'));
      expect(v, contains('parseSemanticGraphIndex'));
      expect(v, contains('rootBundle.loadString('));
      expect(v, contains('parseSemanticGraph'));
      expect(v, contains('sliceRelationsForDisplay'));
      expect(v, contains('layoutSemanticGraphRing'));
      expect(v, contains('SemanticGraphView('));
      expect(v, contains('SemanticGraphLegend('));
      // 数据损坏不白屏
      expect(v, contains('本地样例数据损坏'));
      // 核验状态要在界面上明示
      expect(v, contains('已核验'));
      expect(v, contains('待核验'));
    });

    test('预览页可切换中心词', () {
      final v = src('lib/widgets/semantic_graph_preview.dart');
      expect(v, contains('ChoiceChip'));
      expect(v, contains('_buildWordSwitcher'));
    });

    test('预览页交互：搭配/辨析/词条跳转都指向既有组件，不复制第二套实现', () {
      final v = src('lib/widgets/semantic_graph_preview.dart');
      expect(v, contains('showSemanticCollocationSheet'));
      expect(v, contains('showWordDistinctionSheet'));
      expect(v, contains('showWordSheet'));
      // 不允许预览页自己联网
      expect(RegExp(r'http://|https://').hasMatch(v), false, reason: '预览页不得直接联网');
    });

    test('图例抽成共享组件，词条弹窗与预览页共用一份', () {
      final view = src('lib/widgets/semantic_graph_view.dart');
      expect(view, contains('class SemanticGraphLegend'));
      final sheet = src('lib/widgets/word_sheet.dart');
      expect(sheet, contains('SemanticGraphLegend('));
      expect(sheet, isNot(contains('_semanticLegend(')), reason: '旧私有图例实现应删除，避免两份');
    });

    test('设置页有直达入口，一键打开预览（不依赖任何素材）', () {
      final s = src('lib/screens/settings_screen.dart');
      expect(s, contains('showSemanticGraphPreview'));
      expect(s, contains('局部语义图'));
    });

    test('版本双源升到 v2.35.0+51（测试包，不动线上）', () {
      final pub = src('pubspec.yaml');
      expect(pub, contains('version: 2.35.0+51'));
      expect(src('lib/screens/settings_screen.dart'), contains('李武英语进阶 v2.35.0'));
    });
  });
}
