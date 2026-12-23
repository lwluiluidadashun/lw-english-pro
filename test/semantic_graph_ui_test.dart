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
      expect(pubspec, contains('version: 2.42.0+58'));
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
      // v2.42.0 欧路明亮配色：浅底+深字+饱和连线三套齐全，旧实心红橙不许回退。
      for (final hex in <String>['0xFF3B82F6', '0xFF94A3B8', '0xFFA855F7', '0xFF22C55E', '0xFFE11D48', '0xFFF59E0B',
        '0xFFDBEAFE', '0xFFF1F5F9', '0xFFF3E8FF', '0xFFDCFCE7', '0xFFFFE4E6', '0xFFFEF3C7',
        '0xFF1D4ED8', '0xFF475569', '0xFF7E22CE', '0xFF15803D', '0xFF9D174D', '0xFF92400E']) {
        expect(view, contains(hex), reason: '缺少欧路明亮配色 $hex');
      }
      for (final oldHex in <String>['0xFF64748B', '0xFF8B5CF6', '0xFF16A34A', '0xFFEF4444', '0xFFEA580C']) {
        expect(view, isNot(contains(oldHex)), reason: '旧实心色 $oldHex 又回退了');
      }
      expect(view, contains('kSemanticGraphNodeFills'));
      expect(view, contains('kSemanticGraphNodeInks'));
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
      // 超上限截断必须显式展示「还有 N 条未展示」，不静默丢弃（v2.42.0 收口到共享按钮）
      expect(sheet, contains('slice.hiddenCount'));
      expect(sheet, contains('SemanticRelationsButton('));
      expect(src('lib/widgets/semantic_graph_view.dart'), contains('还有 '));
      expect(src('lib/widgets/semantic_graph_view.dart'), contains('条未展示'));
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

    test('v2.38.0：两个入口都在出图后异步补入在线反义词，且有切词竞态护栏', () {
      final preview = src('lib/widgets/semantic_graph_preview.dart');
      final sheet = src('lib/widgets/word_sheet.dart');
      for (final f in <String>[preview, sheet]) {
        expect(f, contains('antonymsForGraph('), reason: '必须调用在线反义词轻量拉取');
        expect(f, contains('mergeOnlineAntonyms('), reason: '必须把反义词合并进图');
        expect(f, contains('_attachOnlineAntonyms('), reason: '必须有异步补入方法');
        expect(f, contains('hasOnlineRelations(graph)'), reason: '说明区须按在线来源切换文案');
      }
      // 竞态护栏：切词后旧词结果不得覆盖新图
      expect(preview, contains('_currentWord != word'));
      expect(sheet, contains('_graphWord != word'));
      // 只拉 Free Dictionary（有道不提供反义词），带会话缓存
      final online = src('lib/online_dict.dart');
      expect(online, contains('_graphAntonymCache'));
      expect(online, contains('_fetchAntonymsOnly'));
      // 说明文案须含 CC BY-SA 署名
      expect(preview, contains('CC BY-SA 4.0'));
      expect(sheet, contains('CC BY-SA 4.0'));
    });

    test('v2.39.0：两处入口都有「＋ 查看全部」按钮，且推导图保留全量关系', () {
      final preview = src('lib/widgets/semantic_graph_preview.dart');
      final sheet = src('lib/widgets/word_sheet.dart');
      for (final f in <String>[preview, sheet]) {
        expect(f, contains('showSemanticRelationsSheet('), reason: '必须接上查看全部面板');
        expect(f, contains('SemanticRelationsButton('), reason: '两处入口共用同一份立体按钮');
        expect(f, contains('keepAllRelations: true'), reason: '推导图必须保留全量关系');
        expect(f, contains('slice.hiddenCount'), reason: '按钮仍按截断数出现');
      }
      final view = src('lib/widgets/semantic_graph_view.dart');
      expect(view, contains('＋ 查看全部'), reason: '死提示要升级为可点按钮');
      expect(view, contains(r'还有 ${widget.hidden} 条未展示'), reason: '不静默丢弃的明示口径保留');
      expect(view, contains('class SemanticRelationsButton extends StatefulWidget'));
      expect(view, contains('onTapDown'), reason: '立体按钮要有按压反馈');
      expect(view, contains('blurRadius: 0'), reason: '实色底边做立体感');
      for (final f in <String>[src('lib/widgets/semantic_graph_preview.dart'), src('lib/widgets/word_sheet.dart')]) {
        expect(f, isNot(contains('icon: const Icon(Icons.add')), reason: '文本已有＋，不再叠加双加号');
      }
      expect(view, contains('Future<void> showSemanticRelationsSheet('));
      expect(view, contains('ListView.builder'), reason: '全量列表要可滚动');
      expect(view, contains('kSemanticRelationTypes'), reason: '按类型分组');
      expect(view, contains('Navigator.pop(sheetContext)'), reason: '点条目先关面板再跳详情');
      expect(view, contains('onTapRelation(r)'), reason: '点击行为复用图上节点回调');
      final derived = src('lib/semantic_graph_derived.dart');
      expect(derived, contains('keepAllRelations'));
      expect(derived, contains('aWords.compareTo(bWords)'), reason: '短搭配优先');
    });

    test('v2.40.0：在线反义词按词频优先，两处入口都要把词频回调传进去', () {
      final preview = src('lib/widgets/semantic_graph_preview.dart');
      final sheet = src('lib/widgets/word_sheet.dart');
      for (final f in <String>[preview, sheet]) {
        expect(f, contains('frequencyRank: DictService.frequencyRank'),
            reason: '必须按词频取前 N 个，否则字母序会把 good 挤出图');
      }
      final online = src('lib/semantic_graph_online.dart');
      expect(online, contains('typedef WordFrequencyRank'), reason: '纯函数层用回调注入词频');
      expect(online, contains('frequencyRank(a)'), reason: '排序必须真的用词频');
      expect(online, contains('if (ra == null) return 1;'),
          reason: '无词频的词排后面，不臆造数值');
      final dict = src('lib/dict.dart');
      expect(dict, contains('static int? frequencyRank('), reason: '词典层要提供词频查询口');
      expect(dict, contains("e['f']"), reason: '词频取自 ECDICT 的 f 字段');
    });
  });
}
