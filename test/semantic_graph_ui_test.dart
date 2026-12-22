// 局部语义图 P0 UI 层：布局/命中/辨析查找纯函数 + 源码护栏。
// 本工程 testWidgets=0，不冒充 widget 像素测试；UI 接线用源码护栏 + 真机验收 + AOT 关键词核验。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/semantic_graph.dart';

SemanticRelation fakeRelation(String id, String target, {String type = 'synonym', int weight = 50}) {
  return SemanticRelation(
    relId: id,
    target: target,
    type: type,
    weight: weight,
    targetGloss: '',
    senseScope: '测试义项',
    reviewStatus: 'pending',
    manualDraft: true,
    source: 'test',
    license: 'test',
    note: 'test',
  );
}

bool boxesOverlap(SemanticNodeBox a, SemanticNodeBox b) {
  return a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;
}

/// 中心圆到矩形最近点的距离平方（用于断言节点不压中心圆）。
double distanceSquaredToBox(SemanticGraphLayout layout, SemanticNodeBox b) {
  final nx = layout.centerX < b.left ? b.left : (layout.centerX > b.right ? b.right : layout.centerX);
  final ny = layout.centerY < b.top ? b.top : (layout.centerY > b.bottom ? b.bottom : layout.centerY);
  final dx = nx - layout.centerX;
  final dy = ny - layout.centerY;
  return dx * dx + dy * dy;
}

void expectLayoutClean(SemanticGraphLayout layout) {
  for (final b in layout.nodes) {
    expect(b.left, greaterThanOrEqualTo(0), reason: '${b.relation.target} 左越界');
    expect(b.top, greaterThanOrEqualTo(0), reason: '${b.relation.target} 上越界');
    expect(b.right, lessThanOrEqualTo(kSemanticGraphCanvasWidth), reason: '${b.relation.target} 右越界');
    expect(b.bottom, lessThanOrEqualTo(kSemanticGraphCanvasHeight), reason: '${b.relation.target} 下越界');
    expect(
      distanceSquaredToBox(layout, b),
      greaterThanOrEqualTo(layout.centerRadius * layout.centerRadius),
      reason: '${b.relation.target} 压到中心圆',
    );
  }
  for (var i = 0; i < layout.nodes.length; i++) {
    for (var j = i + 1; j < layout.nodes.length; j++) {
      expect(
        boxesOverlap(layout.nodes[i], layout.nodes[j]),
        false,
        reason: '${layout.nodes[i].relation.target} 与 ${layout.nodes[j].relation.target} 重叠',
      );
    }
  }
}

void main() {
  String src(String rel) => File(rel).readAsStringSync();
  final rawGraph = src(kSemanticGraphSampleAsset);
  final graph = parseSemanticGraph(rawGraph).graph!;

  group('样品常量与辨析查找（纯函数）', () {
    test('样例常量与 JSON 中心词/default_center 三处一致', () {
      expect(kSemanticGraphSampleWord, 'effect');
      expect(kSemanticGraphSampleAsset, 'assets/semantic_graph/effect_graph.json');
      expect(graph.word.word, kSemanticGraphSampleWord);
      expect(graph.uiHint.defaultCenter, kSemanticGraphSampleWord);
    });

    test('findSemanticDistinctionForWord：affect/effect 命中同一张辨析，cause 等无样例返回 null', () {
      final forAffect = findSemanticDistinctionForWord(graph, 'affect');
      final forEffect = findSemanticDistinctionForWord(graph, 'effect');
      expect(forAffect, isNotNull);
      expect(forEffect, isNotNull);
      expect(identical(forAffect, forEffect), true);
      expect(forEffect!.title, contains('affect / effect'));
      expect(forEffect.points.length, 3);
      for (final p in forEffect.points) {
        expect(p.title.trim(), isNotEmpty);
        expect(p.detail.trim(), isNotEmpty);
        expect(p.example.trim(), isNotEmpty);
      }
      expect(findSemanticDistinctionForWord(graph, 'AFFECT'), isNotNull);
      expect(findSemanticDistinctionForWord(graph, 'cause'), isNull);
      expect(findSemanticDistinctionForWord(graph, 'take effect'), isNull);
      expect(findSemanticDistinctionForWord(graph, ''), isNull);
    });
  });

  group('环形布局与命中检测（纯函数）', () {
    test('节点宽度按标签长度估算并夹在 72–128', () {
      expect(semanticNodeChipWidth('affect'), 72);
      expect(semanticNodeChipWidth('cause'), 72);
      expect(semanticNodeChipWidth('have an effect on'), 128);
      expect(semanticNodeChipWidth('take effect'), greaterThan(72));
      expect(semanticNodeChipWidth('take effect'), lessThan(128));
      expect(semanticNodeChipWidth('  affect  '), 72);
    });

    test('真实 9 条关系：顺序与切片一致、不越界、两两不重叠、不压中心、确定性', () {
      final slice = sliceRelationsForDisplay(graph.relations, maxNodes: graph.uiHint.maxNodes);
      expect(slice.visible.length, 9);
      expect(slice.hiddenCount, 0);
      final layout = layoutSemanticGraphRing(slice.visible);
      expect(layout.nodes.length, 9);
      expect(
        layout.nodes.map((SemanticNodeBox b) => b.relation.target).toList(),
        slice.visible.map((SemanticRelation r) => r.target).toList(),
      );
      expect(layout.centerX, kSemanticGraphCenterX);
      expect(layout.centerY, kSemanticGraphCenterY);
      expect(layout.centerRadius, kSemanticGraphCenterRadius);
      expectLayoutClean(layout);

      final again = layoutSemanticGraphRing(slice.visible);
      for (var i = 0; i < 9; i++) {
        expect(again.nodes[i].centerX, layout.nodes[i].centerX);
        expect(again.nodes[i].centerY, layout.nodes[i].centerY);
      }
    });

    test('上限 11 个外围节点（含长搭配）也不重叠、不越界', () {
      const labels = <String>[
        'have an effect on',
        'an effect on',
        'side effect',
        'take effect',
        'affect',
        'effective',
        'effectively',
        'influence',
        'result',
        'cause',
        'outcome',
      ];
      final relations = <SemanticRelation>[
        for (var i = 0; i < labels.length; i++) fakeRelation('r$i', labels[i]),
      ];
      final layout = layoutSemanticGraphRing(relations);
      expect(layout.nodes.length, 11);
      expectLayoutClean(layout);
    });

    test('空列表与单节点布局安全', () {
      final empty = layoutSemanticGraphRing(const <SemanticRelation>[]);
      expect(empty.nodes, isEmpty);
      expect(empty.centerRadius, kSemanticGraphCenterRadius);

      final one = layoutSemanticGraphRing(<SemanticRelation>[fakeRelation('r0', 'result')]);
      expect(one.nodes.length, 1);
      expectLayoutClean(one);
    });

    test('命中检测：节点中心命中自己、中心圆命中中心、空白返回 null', () {
      final layout = layoutSemanticGraphRing(graph.relations);
      for (final box in layout.nodes) {
        final hit = semanticRelationAt(layout, box.centerX, box.centerY);
        expect(hit, isNotNull);
        expect(hit!.relId, box.relation.relId);
        expect(semanticCenterAt(layout, box.centerX, box.centerY), false);
      }
      expect(semanticCenterAt(layout, layout.centerX, layout.centerY), true);
      expect(semanticRelationAt(layout, layout.centerX, layout.centerY), isNull);
      // 画布四角必为空白（节点都夹在环内）
      expect(semanticRelationAt(layout, 0.5, 0.5), isNull);
      expect(semanticRelationAt(layout, kSemanticGraphCanvasWidth - 0.5, kSemanticGraphCanvasHeight - 0.5), isNull);
      expect(semanticCenterAt(layout, 0.5, 0.5), false);
      expect(semanticRelationAt(const SemanticGraphLayout(nodes: <SemanticNodeBox>[], centerX: 180, centerY: 190, centerRadius: 46), 180, 190), isNull);
    });
  });

  group('UI 接线源码护栏（testWidgets=0，只证明接线，不证明像素）', () {
    test('pubspec 声明了语义图内容包目录（含索引与全部词图），且没有引入任何 graph 第三方依赖', () {
      final pubspec = src('pubspec.yaml');
      // v2.28.0 起多词：声明整个目录，否则新词不会进包（asset 没进包＝运行时读不到）
      expect(pubspec, contains('assets/semantic_graph/'));
      expect(pubspec, isNot(contains('graphview')));
      expect(pubspec, isNot(contains('flutter_graph_view')));
      expect(pubspec, contains('version: 2.35.0+51'));
      expect(File('assets/semantic_graph/LICENSES.md').existsSync(), true);
      expect(File('assets/semantic_graph/index.json').existsSync(), true);
    });

    test('防回归：新增词图文件时必须同时进 index.json（否则 App 读不到）', () {
      final dir = Directory('assets/semantic_graph');
      final files = dir
          .listSync()
          .whereType<File>()
          .map((File f) => f.path.split(RegExp(r'[/\\]')).last)
          .where((String n) => n.endsWith('_graph.json'))
          .toSet();
      final index = parseSemanticGraphIndex(src('assets/semantic_graph/index.json')).index!;
      final mapped = index.entries
          .map((SemanticGraphIndexEntry e) => e.assetPath.split(RegExp(r'[/\\]')).last)
          .toSet();
      expect(files.difference(mapped), isEmpty, reason: '有词图没进索引，App 永远读不到');
      expect(mapped.difference(files), isEmpty, reason: '索引指向了不存在的词图');
    });

    test('图谱视图：CustomPaint + 零新依赖手势 + 固定六色 + hiddenCount 显式展示', () {
      final view = src('lib/widgets/semantic_graph_view.dart');
      expect(view, contains('CustomPaint'));
      expect(view, contains('LayoutBuilder'));
      expect(view, contains('GestureDetector'));
      expect(view, contains('onTapUp'));
      expect(view, contains('onLongPressStart'));
      expect(view, contains('kSemanticGraphRelationColors'));
      // v2.34.0 配色提亮：新亮色六色齐全、旧暗色一个不许回退（反向断言，避免第二份色值账）。
      for (final hex in <String>['0xFF3B82F6', '0xFF64748B', '0xFF8B5CF6', '0xFF16A34A', '0xFFEF4444', '0xFFEA580C']) {
        expect(view, contains(hex), reason: '缺少提亮后的关系配色 $hex');
      }
      for (final oldHex in <String>['0xFF2E6F95', '0xFF6B7280', '0xFF7B4FB5', '0xFF2E8B57', '0xFFD64545', '0xFFC97A12']) {
        expect(view, isNot(contains(oldHex)), reason: '旧暗色 $oldHex 又回退了');
      }
      // v2.34.0 按压立体反馈：节点按下画阴影+下移，Stateful + shouldRepaint 带 pressedKey。
      expect(view, contains('StatefulWidget'));
      expect(view, contains('onTapDown'));
      expect(view, contains('pressedKey'));
      expect(view, contains('shouldRepaint'));
      expect(view, contains('withValues(alpha: 0.22)'));
      expect(view.contains('dashed') || view.contains('Dashed'), true);
      expect(view, contains('待核验'));
      expect(view, contains('semanticRelationAt'));
      expect(view, contains('semanticCenterAt'));
    });

    test('v2.34.0 界面打磨：搜索键 / 返回键 / 点节点保留导航栈', () {
      final preview = src('lib/widgets/semantic_graph_preview.dart');
      expect(preview, contains('suffixIcon'), reason: '搜索框要有搜索按钮');
      expect(preview, contains('Icons.search'));
      expect(preview, contains('FocusScope.of(context).unfocus()'), reason: '点搜索收键盘');
      expect(preview, contains('匹配 \${_hits.length} 个词'), reason: '点搜索报匹配数');

      final sheet = src('lib/widgets/word_sheet.dart');
      expect(sheet, contains('返回语义图'), reason: 'fromGraph 词卡要有返回按钮');
      expect(sheet, contains('Icons.arrow_back'));
      expect(sheet, contains('if (widget.fromGraph)'));
      expect(sheet, contains('onPressed: () => Navigator.pop(context)'));
      // 点节点不再先 pop——否则上一级被丢，返回按钮无处可回。
      // 取 _onTapSemanticRelation 函数体到下一个方法之间，断言其中无 pop。
      final start = sheet.indexOf('void _onTapSemanticRelation(');
      final end = sheet.indexOf('void _onLongPressSemanticRelation(', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      expect(sheet.substring(start, end), isNot(contains('Navigator.pop')),
          reason: '点语义图节点不许先 pop，否则返回按钮回不到上一级');
    });

    test('词条弹窗接线：按索引查表、损坏兜底、暂无样例、图谱在词族/常用短语之后且早于语境、传递 fromGraph', () {
      final sheet = src('lib/widgets/word_sheet.dart');
      expect(sheet.contains("import 'package:flutter/services.dart'"), true);
      expect(sheet, contains('parseSemanticGraphIndex'));
      expect(sheet, contains('rootBundle.loadString(kSemanticGraphIndexAsset)'));
      expect(sheet, contains('parseSemanticGraph'));
      expect(sheet, contains('本地样例数据损坏'));
      expect(sheet, contains('暂无样例'));
      expect(sheet, contains('不切换中心、不联网生成关系'));
      expect(sheet, contains('layoutSemanticGraphRing'));
      expect(sheet, contains('sliceRelationsForDisplay'));
      expect(sheet, contains('findSemanticDistinctionForWord'));
      expect(sheet, contains('SemanticGraphView('));
      expect(sheet, contains('showWordDistinctionSheet'));
      expect(sheet, contains('showSemanticCollocationSheet'));
      expect(sheet, contains('fromGraph'));
      expect(sheet, contains('返回 '));
      expect(sheet, contains('样例'));
      expect(sheet, contains('_semanticGraphSection(cs)'));
      // 超上限截断必须显式展示「还有 N 条未展示」，不静默丢弃
      expect(sheet, contains('slice.hiddenCount'));
      expect(sheet, contains('还有 '));
      expect(sheet, contains('条未展示'));
      // 顺序对齐原型：释义→词族→常用短语→局部语义图（含辨析入口）→语境→按钮
      final graphAt = sheet.indexOf('..._semanticGraphSection(cs),');
      final familyAt = sheet.indexOf('..._wordFamilySection(cs),');
      final phrasesAt = sheet.indexOf("_sectionTitle('常用短语', cs)");
      final contextAt = sheet.indexOf("'语境：");
      expect(graphAt, greaterThan(0));
      expect(familyAt, greaterThan(0));
      expect(phrasesAt, greaterThan(0));
      expect(contextAt, greaterThan(0));
      expect(graphAt, greaterThan(familyAt), reason: '语义图应在词族之后');
      expect(graphAt, greaterThan(phrasesAt), reason: '语义图应在常用短语之后');
      expect(graphAt, lessThan(contextAt), reason: '语义图应在语境之前');
      // 点节点单词复用 showWordSheet，不另造词条页
      expect(sheet, contains('showWordSheet(context'));
    });

    test('辨析底部弹窗：标题/要点/例句/待核验/来源许可齐全', () {
      final s = src('lib/widgets/word_distinction_sheet.dart');
      expect(s, contains('showWordDistinctionSheet'));
      expect(s, contains('SemanticDistinction'));
      expect(s, contains('point.title'));
      expect(s, contains('point.detail'));
      expect(s, contains('point.example'));
      expect(s, contains('待核验'));
      expect(s, contains('pending'));
      expect(s, contains('manual_draft'));
      expect(s, contains('reviewed_by / reviewed_at'));
      expect(s, contains('distinction.source'));
      expect(s, contains('distinction.license'));
    });

    test('长按无辨析节点给提示不崩溃，搭配弹窗不联网', () {
      final sheet = src('lib/widgets/word_sheet.dart');
      expect(sheet, contains('该节点暂无辨析（当前词只提供一组辨析）'));
      expect(sheet, contains('当前中心已是'));
      final view = src('lib/widgets/semantic_graph_view.dart');
      expect(view, contains('showSemanticCollocationSheet'));
      expect(view, contains('搭配 · collocation'));
      expect(view, contains('不自动联网查词'));
      expect(RegExp(r'http://|https://').hasMatch(view), false, reason: '图谱视图不得直接联网');
    });

    test('v2.35.0：两处推导图调用都把短语中文释义传进图，搭配弹窗才不是空话', () {
      final preview = src('lib/widgets/semantic_graph_preview.dart');
      final sheet = src('lib/widgets/word_sheet.dart');
      for (final f in <String>[preview, sheet]) {
        expect(f, contains('phraseGlosses:'), reason: '调用方必须传 phraseGlosses');
        expect(f, contains('e.translation.trim()'), reason: '释义取自短语库 DictEntry.translation');
      }
      final derived = src('lib/semantic_graph_derived.dart');
      expect(derived, contains('glosses: phraseGlosses'), reason: 'buildDerivedSemanticGraph 必须透传');
      expect(derived, contains("glosses[key]?.trim()"), reason: '派生层必须用释义写 targetGloss');
    });
  });
}
