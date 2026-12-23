// v2.31.0：搜索范围从「12 个精图词」放开到「全量离线词库（58,261 词）」。
//
// 大哥真机反馈：v2.30.0 的语义图搜索框输 "good" 显示「匹配 0 / 12 个收录词」，
// 也就是「搜别的词」这个最自然的用法被堵死了。
//
// v2.30.0 当时刻意只搜有图的词，理由是「搜到没图的词点进去显示『本词暂无内容包』
// ＝又一次功能不存在」。这个理由本身仍然成立，但结论错了——**正确解法不是把范围
// 缩小，而是让没图的词也有图可看**：
//
//   精图通道（12 词）：人工逐条联网核验过的 9 关系 + 辨析，approved。
//   推导通道（其余词）：由**离线词典原文**确定性推导——
//     · 词形变化（ECDICT 的 x 字段，如 learn → learned/learning/learns）
//     · 同根词（去后缀同词干，如 good → goodness/goodly）
//     · 常用搭配（887 条短语库，如 good at / good for）
//   推导图一律 review_status=pending、source 写明「词典推导」，**绝不冒充已核验**。
//
// 底线（本文件守住）：
//   ① 推导只用词典字段，不臆造关系类型；
//   ② 推导图与精图在数据层、UI 徽章、来源文本三处都必须可区分；
//   ③ 搜索无命中返回空列表，不回落成全量（沿用 v2.30.0 规则）。

import 'dart:convert';
import 'dart:io';

import 'package:engpro/semantic_graph.dart';
import 'package:engpro/semantic_graph_derived.dart';
import 'package:flutter_test/flutter_test.dart';

String src(String rel) {
  return File(rel).readAsStringSync();
}

// 词库与索引都读磁盘文件，与 App 运行时同源。
const String kIndexPath = 'assets/semantic_graph/index.json';

void main() {
  group('① 词典推导层：只用词典原文，不臆造关系类型', () {
    test('推导词形变化：从 x 字段解析出词族关系', () {
      // ECDICT 里 learn 的 x = 'd:learned/i:learning/p:learned/3:learns/s:learns'
      final rels = deriveWordFamilyRelations(
        word: 'learn',
        exchange: 'd:learned/i:learning/p:learned/3:learns/s:learns',
        maxRelations: 12,
      );
      expect(rels, isNotEmpty);
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, contains('learned'));
      expect(targets, contains('learning'));
      expect(targets, contains('learns'));
      // 全部必须是词族关系，不许混进别的类型
      for (final r in rels) {
        expect(r.type, 'word_family', reason: '推导通道只允许词族关系，不得臆造类型');
      }
    });

    test('x 字段为空时不产出关系，不编造', () {
      final rels = deriveWordFamilyRelations(word: 'zzz', exchange: '', maxRelations: 12);
      expect(rels, isEmpty);
    });

    test('🔴 x 字段里的形态标记前缀（1:）不是词：不得产出「t」这种假节点', () {
      // ECDICT 里 best 的 x = '3:bests/d:bested/i:besting/p:bested/s:bests/0:good/1:t'
      // 其中 '1:' 是**形态标记**前缀（值是 p/dp/i/s 这类标记符，不是单词）——
      // v2.31.0 不认识该前缀就兜底成「词形变化」，而单字母 't' 又刚好通过词形正则
      // ⇒ 真机上「best」的图里出现一个叫「t」的节点（大哥 12-21 真机截图）。
      final rels = deriveWordFamilyRelations(
        word: 'best',
        exchange: '3:bests/d:bested/i:besting/p:bested/s:bests/0:good/1:t',
        maxRelations: 12,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, isNot(contains('t')), reason: '1: 是形态标记前缀，值不是单词');
      expect(targets, containsAll(<String>['bests', 'bested', 'besting', 'good']));
    });

    test('🔴 词形变化的目标词必须在词库里存在（t 根本不在词库）', () {
      // 双保险：即使前缀白名单漏了，「不在词库的目标」也一律不收。
      final rels = deriveWordFamilyRelations(
        word: 'best',
        exchange: '3:bests/d:bested/i:besting/p:bested/s:bests/0:good/1:t',
        allowedWords: const <String>{'bests', 'bested', 'besting', 'good'},
        maxRelations: 12,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, isNot(contains('t')));
      expect(targets, containsAll(<String>['bests', 'bested', 'besting', 'good']));
      // 不传词集时不做存在性校验（老调用方保持原行为）
      final loose = deriveWordFamilyRelations(
        word: 'learn',
        exchange: 'd:learned',
        maxRelations: 12,
      );
      expect(loose.map((SemanticRelation r) => r.target), contains('learned'));
    });

    test('x 字段含原级还原时，正确解析出比较级/最高级', () {
      // better 的 x 含 0:good（还原到原级），应解析出 good
      final rels = deriveWordFamilyRelations(
        word: 'better',
        exchange: 'r:better/t:best/0:good',
        maxRelations: 12,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, contains('good'));
    });

    test('同根词关系：只收词库里真实存在的词', () {
      final rels = deriveSameRootRelations(
        word: 'good',
        sameRootWords: const <String>['goodness', 'goodly', 'goods', 'notaword'],
        // 词库词集：notaword 不在里面，必须被挡住
        allowedWords: const <String>{'goodness', 'goodly', 'goods'},
        maxRelations: 12,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, contains('goodness'));
      expect(targets, contains('goodly'));
      // 词库里没有的词不许出现在推导图里
      expect(targets, isNot(contains('notaword')));
      for (final r in rels) {
        expect(r.type, 'word_family');
      }
    });

    test('搭配关系：来自短语库，按短语名建节点', () {
      final rels = deriveCollocationRelations(
        word: 'good',
        phrases: const <String>['good at', 'good for'],
        maxRelations: 12,
      );
      expect(rels.length, 2);
      for (final r in rels) {
        expect(r.type, 'collocation');
      }
      expect(rels.map((SemanticRelation r) => r.target), containsAll(<String>['good at', 'good for']));
    });

    test('v2.35.0：搭配释义透传进 targetGloss，弹窗不再只有抽象说明', () {
      final rels = deriveCollocationRelations(
        word: 'person',
        phrases: const <String>['first person', 'no gloss here'],
        glosses: const <String, String>{'first person': '第一人称'},
        maxRelations: 12,
      );
      final first = rels.firstWhere((SemanticRelation r) => r.target == 'first person');
      expect(first.targetGloss, '第一人称', reason: '短语库自带中文释义必须透传，否则弹窗看不懂');
      final noGloss = rels.firstWhere((SemanticRelation r) => r.target == 'no gloss here');
      expect(noGloss.targetGloss, '常用搭配', reason: '无释义时回落抽象标题，不臆造');
    });

    test('派生词：正向枚举中心词+后缀，只收词库里真有的词', () {
      final rels = deriveDerivationalRelations(
        word: 'good',
        // 模拟词库词集：goodness/goodly 真在词库；goodish/goodier 不在，
        // 所以 allowedWords 里**不该**有它们——这里刻意放进去，验证推导层会按
        // allowedWords 为准（真实调用方传的是词库真词集）。
        allowedWords: const <String>{'goodness', 'goodly'},
        maxRelations: 12,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, contains('goodness'));
      expect(targets, contains('goodly'));
      // allowedWords 里没有的组合不许出现
      expect(targets, isNot(contains('goodish')));
      expect(targets, isNot(contains('goodier')));
      for (final r in rels) {
        expect(r.type, 'word_family');
      }
    });

    test('派生词：没有词库词集时不产出任何关系（宁可少画不可画错）', () {
      final rels = deriveDerivationalRelations(
        word: 'good',
        allowedWords: const <String>{},
        maxRelations: 12,
      );
      expect(rels, isEmpty);
    });

    test('🔴 中心简释取自词库释义首行 —— 许可口径必须与这条事实一致', () {
      // v2.31.0 修正记录：推导图的 briefMeaning 就是 ECDICT t 字段首行，
      // 所以 license 里写「不含第三方词典文本」是假话。
      // 这条测试把「简释确实来自词库」钉死，将来谁把 license 改回那句话，
      // 另一条测试会先挂掉。
      final graph = buildDerivedSemanticGraph(
        word: 'good',
        phonetic: '/ɡʊd/',
        translation: 'n. 好处; 益处\nadj. 好的',
        tags: const <String>[],
        exchange: 's:goods',
      )!;
      expect(graph.word.briefMeaning, 'n. 好处; 益处');
      expect(graph.word.briefMeaning, isNot(contains('\n')));
    });

    test('🔴 反向切词干有歧义，正向枚举能绕开：good 的派生词必须能推出来', () {
      // 已知缺陷：DictService.sameRoot 的「去后缀取词干」会把 good 切成 goo，
      // 导致 goodness/goodly 全部够不到（v2.31.0 实测）。
      // 推导层改用正向枚举 ⇒ 这两个词必须能推出来。
      // （goods 是复数形式，由 x 字段负责，不属派生后缀。）
      final rels = deriveDerivationalRelations(
        word: 'good',
        allowedWords: const <String>{'goodness', 'goodly'},
        maxRelations: 12,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, containsAll(<String>['goodness', 'goodly']));
    });
  });

  group('② 推导图必须能与精图严格区分（不能冒充已核验）', () {
    test('推导图全部关系 review_status=pending，且 manual_draft=false（内容源自词典原文）', () {
      final graph = buildDerivedSemanticGraph(
        word: 'good',
        phonetic: '/ɡʊd/',
        translation: 'n. 善行, 好处\na. 好的',
        tags: const <String>['CET5', '高考'],
        exchange: 's:goods/r:better/t:best',
        sameRootWords: const <String>['goodness', 'goodly'],
        phrases: const <String>['good at', 'good for'],
      );
      expect(graph, isNotNull);
      expect(graph!.relations, isNotEmpty);
      for (final r in graph.relations) {
        expect(r.reviewStatus, 'pending', reason: '推导图不得标成已核验');
        expect(r.manualDraft, isFalse, reason: '内容源自词典原文，不是自编草稿');
        expect(r.reviewedBy, isEmpty);
        expect(r.reviewedAt, isEmpty);
      }
      expect(graph.word.reviewStatus, 'pending');
    });

    test('推导图 source 明确写「词典推导」，license 如实标注用了 MIT 词库', () {
      final graph = buildDerivedSemanticGraph(
        word: 'good',
        phonetic: '/ɡʊd/',
        translation: 'n. 好处',
        tags: const <String>[],
        exchange: 's:goods',
        sameRootWords: const <String>['goodness'],
        phrases: const <String>['good at'],
      )!;
      expect(graph.word.source, contains('词典推导'));
      // v2.31.0 修正：推导图的中心简释取自词库 t 字段首行，
      // 许可口径不得再宣称「不含第三方词典文本」——那是假话。
      expect(graph.word.license, contains('ECDICT'));
      expect(graph.word.license, contains('MIT'));
      expect(graph.word.license, isNot(contains('不含第三方词典文本')));
      for (final r in graph.relations) {
        expect(r.source, contains('词典推导'));
        expect(r.license, contains('ECDICT'));
      }
    });

    test('推导图没有辨析（辨析必须人工写），且 maxNodes 与精图一致', () {
      final graph = buildDerivedSemanticGraph(
        word: 'good',
        phonetic: '/ɡʊd/',
        translation: 'n. 好处',
        tags: const <String>[],
        exchange: 's:goods',
        sameRootWords: const <String>['goodness'],
        phrases: const <String>['good at'],
      )!;
      expect(graph.distinctions, isEmpty, reason: '辨析是人工内容，推导通道不产辨析');
      expect(graph.uiHint.maxNodes, kSemanticGraphMaxNodes);
      expect(graph.uiHint.showPendingBadge, isTrue);
    });

    test('精图（approved）与推导图（pending）在数据层可区分', () {
      final index = parseSemanticGraphIndex(src(kIndexPath)).index!;
      // 精图：取一个已收录词，读它的资产
      final word = index.words.first;
      final entry = index.entryFor(word)!;
      final parsed = parseSemanticGraph(src(entry.assetPath));
      expect(parsed.ok, isTrue);
      for (final r in parsed.graph!.relations) {
        expect(r.reviewStatus, 'approved');
        expect(r.manualDraft, isFalse);
      }
      // 推导图：pending
      final derived = buildDerivedSemanticGraph(
        word: 'good',
        phonetic: '',
        translation: '',
        tags: const <String>[],
        exchange: 's:goods',
        sameRootWords: const <String>['goodness'],
        phrases: const <String>[],
      )!;
      expect(derived.relations.every((SemanticRelation r) => r.reviewStatus == 'pending'), isTrue);
    });
  });

  group('③ 搜索范围放开：能搜到精图之外的词', () {
    test('搜索结果同时含精图词与普通词，并标明来源类别', () {
      final result = searchGraphWords(
        query: 'go',
        graphWords: const <String>['going', 'effect', 'focus'],
        dictWords: const <String>['good', 'goodness', 'go', 'going'],
        curated: const <String>{'going'},
      );
      expect(result, isNotEmpty);
      // v2.36.0：精确词优先于精图词——搜 go 第一项必须是 go 本身
      expect(result.first.word, 'go');
      expect(result.first.isCurated, isFalse);
      // 精确词之后，精图词优先于普通词
      expect(result[1].isCurated, isTrue);
      expect(result[1].word, 'going');
      // 普通词也在结果里
      expect(result.any((GraphWordHit h) => h.word == 'good'), isTrue);
      expect(result.any((GraphWordHit h) => h.word == 'goodness'), isTrue);
      // 精图词不重复出现
      expect(result.where((GraphWordHit h) => h.word == 'going').length, 1);
    });

    test('无命中返回空列表，不回落成全量', () {
      final result = searchGraphWords(
        query: 'zzzznotfound',
        graphWords: const <String>['effect'],
        dictWords: const <String>['good'],
        curated: const <String>{'effect'},
      );
      expect(result, isEmpty);
    });

    test('空查询返回空列表（不一次铺 58k 词）', () {
      final result = searchGraphWords(
        query: '',
        graphWords: const <String>['effect'],
        dictWords: const <String>['good'],
        curated: const <String>{'effect'},
      );
      expect(result, isEmpty, reason: '空查询不铺全量，避免一次渲染 5 万行');
    });

    test('大小写不敏感，且精确前缀命中排在前面', () {
      final result = searchGraphWords(
        query: 'GO',
        graphWords: const <String>[],
        dictWords: const <String>['goodness', 'good', 'go'],
        curated: const <String>{},
      );
      expect(result.map((GraphWordHit h) => h.word).first, 'go');
    });

    test('v2.36.0 精确词置顶：搜 time 第一项是 time，复合词保留但不淹没精确词', () {
      // 复刻截图场景：字母序里 airtime/bedtime 排在 time 前面，且总数超过 limit。
      final dictWords = <String>[
        'airtime', 'all-time', 'anytime', 'bedtime', 'centimenter',
        'daytime', 'lifetime', 'nighttime', 'sometime', 'time',
        'timetable', 'timer', 'times',
      ];
      final result = searchGraphWords(
        query: 'time',
        graphWords: const <String>[],
        dictWords: dictWords,
        curated: const <String>{},
        limit: 8, // 只取前 8 个，验证精确词不会被截断掉
      );
      expect(result.first.word, 'time', reason: '精确词必须置顶，不被字母序靠前的复合词淹没');
      expect(result.length, 8);
      // 其余复合词仍保留（搜索能力），只是排在精确词之后；
      // 字母序靠前的复合词在截断范围内，必须仍在结果里。
      expect(result.any((GraphWordHit h) => h.word == 'airtime'), isTrue);
      expect(result.any((GraphWordHit h) => h.word == 'bedtime'), isTrue);
    });

    test('v2.36.0 精确词置顶大小写不敏感：搜 TIME 仍把 time 排第一', () {
      final result = searchGraphWords(
        query: 'TIME',
        graphWords: const <String>[],
        dictWords: const <String>['airtime', 'bedtime', 'time', 'timetable'],
        curated: const <String>{},
      );
      expect(result.first.word, 'time');
    });

    test('结果条数受上限约束（不无限渲染）', () {
      final many = List<String>.generate(500, (int i) => 'word$i');
      final result = searchGraphWords(
        query: 'word',
        graphWords: const <String>[],
        dictWords: many,
        curated: const <String>{},
        limit: 30,
      );
      expect(result.length, lessThanOrEqualTo(30));
    });
  });

  group('④ 词典数据源可用性（保证能真的搜到 58k 词）', () {
    test('离线词库在资产里，且规模足够（≥5 万条）', () {
      final raw = src('assets/dict_v3.json');
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final dict = (data['DICT'] ?? {}) as Map<String, dynamic>;
      expect(dict.length, greaterThan(50000));
      // 抽查大哥搜的那个词
      expect(dict.containsKey('good'), isTrue);
      final good = dict['good'];
      expect(good, isA<Map>());
      final m = good as Map<String, dynamic>;
      expect(m.containsKey('x'), isTrue, reason: 'x 字段是词族推导的数据源');
      expect(m.containsKey('t'), isTrue, reason: 't 字段是中文释义来源');
    });

    test('词库里带 x 字段（可推导词族）的词占比够高（≥70%）', () {
      final raw = src('assets/dict_v3.json');
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final dict = (data['DICT'] ?? {}) as Map<String, dynamic>;
      int withX = 0;
      for (final e in dict.values) {
        if (e is Map && (e['x'] is String) && (e['x'] as String).isNotEmpty) withX++;
      }
      expect(withX / dict.length, greaterThan(0.70));
    });

    test('🔴 端到端：用真实词库数据推导出 good 的图（大哥搜的那个词）', () {
      final raw = src('assets/dict_v3.json');
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final dict = (data['DICT'] ?? {}) as Map<String, dynamic>;
      final words = dict.keys.map((String k) => k.toLowerCase()).toSet();
      final good = dict['good'] as Map<String, dynamic>;

      final graph = buildDerivedSemanticGraph(
        word: 'good',
        phonetic: (good['p'] ?? '').toString(),
        translation: (good['t'] ?? '').toString(),
        tags: const <String>['CET5'],
        exchange: (good['x'] ?? '').toString(),
        sameRootWords: const <String>[],
        phrases: const <String>['good at', 'good for'],
        allowedSameRootWords: words,
      )!;

      expect(graph.relations, isNotEmpty, reason: 'good 必须能推导出内容，否则搜索放开也是空的');
      final targets = graph.relations.map((SemanticRelation r) => r.target).toSet();
      // x 字段：goods（复数）
      expect(targets, contains('goods'));
      // 正向枚举：goodness / goodly
      expect(targets, contains('goodness'));
      expect(targets, contains('goodly'));
      // 搭配
      expect(targets, containsAll(<String>['good at', 'good for']));
      // 全部关系都不得是「近义/相关/对照」——词典没有可靠字段，不臆造
      // （v2.32.0 起「易混 confusable」是**例外**：ECDICT 官方形近词表 resemble.txt
      //  有可靠依据，且已随包导入 —— 它是词典原文，不是臆造。）
      for (final r in graph.relations) {
        expect(
          <String>{'synonym', 'related', 'contrast'}.contains(r.type),
          isFalse,
          reason: '推导通道不得产出词典没有依据的关系类型',
        );
      }
      // 节点数不超上限
      expect(1 + graph.relations.length, lessThanOrEqualTo(kSemanticGraphMaxNodes));
    });

    test('🔴 端到端：随便挑 10 个常见词，都能推出非空内容（覆盖度够）', () {
      final raw = src('assets/dict_v3.json');
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final dict = (data['DICT'] ?? {}) as Map<String, dynamic>;
      final words = dict.keys.map((String k) => k.toLowerCase()).toSet();
      const probes = <String>[
        'water', 'time', 'work', 'people', 'year',
        'city', 'school', 'money', 'friend', 'problem',
      ];
      int ok = 0;
      for (final w in probes) {
        final e = dict[w];
        if (e is! Map) continue;
        final g = buildDerivedSemanticGraph(
          word: w,
          phonetic: (e['p'] ?? '').toString(),
          translation: (e['t'] ?? '').toString(),
          tags: const <String>[],
          exchange: (e['x'] ?? '').toString(),
          sameRootWords: const <String>[],
          phrases: const <String>[],
          allowedSameRootWords: words,
        );
        if (g != null && g.relations.isNotEmpty) ok++;
      }
      expect(ok, greaterThanOrEqualTo(8), reason: '10 个常见词里至少 8 个要能推出内容');
    });
  });

  group('⑤ 护栏：推导层不许偷偷变成「已核验」或引入 AI', () {
    test('推导层源码不含联网/AI 相关调用', () {
      final s = src('lib/semantic_graph_derived.dart');
      // 只查 import 行——注释里提到这些词不算违规（注释写「不得含 http」也会命中）。
      final imports = s
          .split('\n')
          .where((String l) => l.trimLeft().startsWith('import '))
          .join('\n');
      for (final bad in <String>['dart:io', 'package:http', 'package:flutter', 'dart:html']) {
        expect(imports.contains(bad), isFalse, reason: '推导层必须纯离线，不得 import $bad');
      }
    });

    test('推导层是纯 Dart（不依赖 Flutter），CLI 与 App 可共用', () {
      final s = src('lib/semantic_graph_derived.dart');
      expect(s.contains('package:flutter'), isFalse);
      expect(s.contains('material.dart'), isFalse);
    });

    test('App 里搜索入口必须同时接住两个通道（精图 + 推导）', () {
      final preview = src('lib/widgets/semantic_graph_preview.dart');
      final sheet = src('lib/widgets/word_sheet.dart');
      // 推导通道的接线
      expect(preview.contains('buildDerivedSemanticGraph'), isTrue);
      expect(sheet.contains('buildDerivedSemanticGraph'), isTrue);
      // 两处都必须有「词典推导」的来源提示
      expect(preview.contains('词典推导'), isTrue);
      expect(sheet.contains('词典推导'), isTrue);
    });
  });

  group('⑥ 形近易混（v2.32.0）：来自 ECDICT 形近词表 resemble.txt', () {
    const String kConfusableAsset = 'assets/semantic_graph/confusable.json';

    test('形近词表资产存在、格式正确、规模够用', () {
      final f = File(kConfusableAsset);
      expect(f.existsSync(), isTrue, reason: '形近词表必须随包，否则易混关系无从谈起');
      final data = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final meta = (data['meta'] ?? {}) as Map<String, dynamic>;
      final words = (data['words'] ?? {}) as Map<String, dynamic>;
      expect((meta['groups'] as num).toInt(), greaterThanOrEqualTo(1000),
          reason: '形近组数太少说明解析口径坏了');
      expect(words.length, greaterThanOrEqualTo(3000),
          reason: '覆盖词数太少说明「只收词库内词」的口径把组滤没了');
      // 每格结构固定：g 组词串 / s 摘要 / n 逐词辨析
      final sample = words['quite'] as Map<String, dynamic>;
      expect(sample['g'], contains('rather'));
      expect((sample['s'] as String).isNotEmpty, isTrue);
      expect((sample['n'] as Map).isNotEmpty, isTrue);
    });

    test('ConfusableGroup.parse：好数据解析出来，坏数据返回 null（宁可没有不可画错）', () {
      final g = ConfusableGroup.parse(<String, dynamic>{
        'g': 'quite, rather, pretty, fairly',
        's': '这组词都有"相当，颇"的意思',
        'n': <String, dynamic>{'quite': '含义比fairly稍强'},
      });
      expect(g, isNotNull);
      expect(g!.words.length, 4);
      expect(g.summary, contains('相当'));
      expect(g.notes['quite'], contains('fairly'));

      expect(ConfusableGroup.parse(null), isNull);
      expect(ConfusableGroup.parse(<String, dynamic>{}), isNull);
      expect(ConfusableGroup.parse(<String, dynamic>{'g': 'onlyone'}), isNull);
      expect(ConfusableGroup.parse(<String, dynamic>{'g': ''}), isNull);
    });

    test('deriveConfusableRelations：组内同组词各产一条易混关系，简释用该词自己的辨析句', () {
      final group = ConfusableGroup.parse(<String, dynamic>{
        'g': 'quite, rather, pretty, fairly',
        's': '这组词都有"相当，颇"的意思',
        'n': <String, dynamic>{
          'quite': 'quite 的辨析句',
          'rather': 'rather 的辨析句',
        },
      })!;
      final rels = deriveConfusableRelations(word: 'quite', group: group, maxRelations: 6);
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, containsAll(<String>['rather', 'pretty', 'fairly']));
      expect(targets, isNot(contains('quite')), reason: '中心词自己不该出现在同组里');
      for (final r in rels) {
        expect(r.type, 'confusable');
        expect(r.reviewStatus, 'pending', reason: '推导内容一律未人工核验');
        expect(r.source, contains('词典推导'));
      }
      final rather = rels.firstWhere((SemanticRelation r) => r.target == 'rather');
      expect(rather.targetGloss, contains('rather 的辨析句'));
      // pretty 没有单独辨析句 ⇒ 退回组说明
      final pretty = rels.firstWhere((SemanticRelation r) => r.target == 'pretty');
      expect(pretty.targetGloss, contains('相当'));
    });

    test('allowedWords 过滤：不在词库的同组词不出现（图上不留点不开的节点）', () {
      final group = ConfusableGroup.parse(<String, dynamic>{
        'g': 'quite, rather, pretty, fairly',
        's': '组说明',
        'n': <String, dynamic>{},
      })!;
      final rels = deriveConfusableRelations(
        word: 'quite',
        group: group,
        allowedWords: const <String>{'rather', 'fairly'},
        maxRelations: 6,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toSet();
      expect(targets, containsAll(<String>['rather', 'fairly']));
      expect(targets, isNot(contains('pretty')));
    });

    test('🔴 端到端：quite 的推导图里必须出现易混关系（形近表真的接上了）', () {
      final raw = src(kConfusableAsset);
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final words = (data['words'] ?? {}) as Map<String, dynamic>;
      final group = confusableGroupFrom(words, 'quite');
      expect(group, isNotNull, reason: 'quite 必须能在形近表里查到');

      final dictRaw = src('assets/dict_v3.json');
      final dictData = jsonDecode(dictRaw) as Map<String, dynamic>;
      final dict = (dictData['DICT'] ?? {}) as Map<String, dynamic>;
      final allowed = dict.keys.map((String k) => k.toLowerCase()).toSet();
      final quite = dict['quite'] as Map<String, dynamic>;

      final graph = buildDerivedSemanticGraph(
        word: 'quite',
        phonetic: (quite['p'] ?? '').toString(),
        translation: (quite['t'] ?? '').toString(),
        tags: const <String>[],
        exchange: (quite['x'] ?? '').toString(),
        sameRootWords: const <String>[],
        phrases: const <String>[],
        confusable: group,
        allowedSameRootWords: allowed,
      )!;
      final confusables =
          graph.relations.where((SemanticRelation r) => r.type == 'confusable').toList();
      expect(confusables, isNotEmpty, reason: 'quite 的图必须画出易混关系');
      expect(confusables.map((SemanticRelation r) => r.target),
          containsAll(<String>['rather', 'pretty', 'fairly']));
    });

    test('护栏：形近表必须随包（pubspec 用目录声明覆盖 assets/semantic_graph/）', () {
      final pub = src('pubspec.yaml');
      expect(pub, contains('assets/semantic_graph/'));
      // 两处 UI 都要接上形近表
      expect(src('lib/widgets/semantic_graph_preview.dart').contains('confusableGroupFrom'), isTrue);
      expect(src('lib/widgets/word_sheet.dart').contains('confusableGroupFrom'), isTrue);
      // 词典服务要有独立的可选加载入口（不能拖垮主词库加载）
      final dict = src('lib/dict.dart');
      expect(dict.contains('ensureConfusableLoaded'), isTrue);
      expect(dict.contains('assets/semantic_graph/confusable.json'), isTrue);
    });
  });

  group('⑥ v2.39.0：短搭配优先上图 + 全量关系可查', () {
    test('搭配按词数升序赋权：in time / on time 排在长搭配之前', () {
      final rels = deriveCollocationRelations(
        word: 'time',
        phrases: const <String>[
          'a convenient time',
          'a matter of time',
          'a time bomb',
          'a waste of time',
          'all the time',
          'on time',
          'in time',
        ],
        maxRelations: 7,
      );
      final targets = rels.map((SemanticRelation r) => r.target).toList();
      expect(targets.first, 'in time', reason: '2 词高频搭配必须排第一');
      expect(targets[1], 'on time');
      // 长搭配没有丢，只是排到后面，仍可从「查看全部」看到。
      expect(targets, containsAll(<String>['a convenient time', 'all the time']));
      for (var i = 1; i < rels.length; i++) {
        expect(rels[i].weight, lessThanOrEqualTo(rels[i - 1].weight));
      }
    });

    test('keepAllRelations：图对象保留全量关系，显示上限仍交给展示层', () {
      final phrases = <String>[for (var i = 0; i < 40; i++) 'time phrase $i'];
      final graph = buildDerivedSemanticGraph(
        word: 'time',
        phonetic: '',
        translation: '时间',
        tags: const <String>[],
        exchange: '',
        phrases: phrases,
        keepAllRelations: true,
      )!;
      expect(graph.relations.length, 40, reason: '全量模式不得在构建层截断');
      expect(graph.uiHint.maxNodes, kSemanticGraphMaxNodes, reason: '显示上限不变');
      final slice = sliceRelationsForDisplay(graph.relations, maxNodes: graph.uiHint.maxNodes);
      expect(slice.visible.length, kSemanticGraphMaxNodes - 1);
      expect(slice.hiddenCount, 40 - (kSemanticGraphMaxNodes - 1));
      // 默认行为不变：CLI 校验器/既有调用仍拿到 11 条。
      final old = buildDerivedSemanticGraph(
        word: 'time',
        phonetic: '',
        translation: '',
        phrases: phrases,
      )!;
      expect(old.relations.length, kSemanticGraphMaxNodes - 1);
    });

    test('全量搭配权重不低于下限（130+ 短语不出现负权）', () {
      final phrases = <String>[for (var i = 0; i < 130; i++) 'time phrase $i'];
      final rels = deriveCollocationRelations(
        word: 'time',
        phrases: phrases,
        maxRelations: 100000,
      );
      expect(rels.length, 130);
      for (final SemanticRelation r in rels) {
        expect(r.weight, greaterThanOrEqualTo(kSemanticRelationMinWeight));
      }
    });
  });
}
