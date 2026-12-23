// v2.38.0：在线反义词接入语义图（B 方案）——纯函数护栏。
//
// 守住四条底线：
//   ① 反义词以 contrast 紫色关系进图，source/license/note/pending 标注齐全；
//   ② 去重：中心词自身、图中已有 target（如 bad 图里已有 poor/evil）、大小写重复都不再追加；
//   ③ 数量上限 3、权重 95 起（高于离线关系，保证 11 节点上限下不被截掉）；
//   ④ 拉取失败 / 无反义词 ⇒ 原图原样返回，静默降级，不破坏离线图。
//
// 本文件不联网——只测「清洗 + 合并」纯逻辑；联网部分由 online_dict_test 覆盖。

import 'dart:io';

import 'package:engpro/dict.dart';
import 'package:engpro/semantic_graph.dart';
import 'package:engpro/semantic_graph_online.dart';
import 'package:flutter_test/flutter_test.dart';

SemanticGraph _sampleGraph() {
  final raw = File('assets/semantic_graph/effect_graph.json').readAsStringSync();
  return parseSemanticGraph(raw).graph!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.38.0 在线反义词进图（纯函数）', () {
    test('cleanOnlineAntonyms：去空/去重/剔除中心词与已有 target/限量', () {
      final cleaned = cleanOnlineAntonyms(
        const <String>[
          '  bad  ', 'BAD', 'evil', '', '  ', 'effect', 'wrong', 'good', 'poor',
        ],
        centerWord: 'effect',
        existingTargets: const <String>['evil', 'cause'],
        max: 3,
      );
      expect(cleaned, <String>['bad', 'wrong', 'good'],
          reason: 'bad 去重、evil 已存在剔除、effect 中心词剔除、限量 3');
    });

    test('mergeOnlineAntonyms：追加 contrast 关系，来源标注齐全，权重 95 起', () {
      final g = _sampleGraph();
      final before = g.relations.length;
      final merged = mergeOnlineAntonyms(g, antonyms: const <String>['bad', 'wrong']);

      expect(identical(merged, g), isFalse, reason: '合并返回新图，不改原图');
      expect(g.relations.length, before, reason: '原图不受影响');
      expect(merged.relations.length, before + 2);

      // 样例图自带 1 条人工核验的 contrast（cause），按 source 区分「在线新增」
      final added = merged.relations
          .where((SemanticRelation r) => r.source.startsWith('在线·'))
          .toList();
      expect(added.length, 2);
      expect(added.map((SemanticRelation r) => r.target), containsAll(<String>['bad', 'wrong']));
      for (final r in added) {
        expect(r.source, contains('在线'), reason: '来源写明在线');
        expect(r.license, 'CC BY-SA 4.0');
        expect(r.note, contains('未经人工核验'));
        expect(r.reviewStatus, 'pending', reason: '在线反义词一律 pending，不冒充已核验');
        expect(r.manualDraft, isTrue);
      }
      expect(added.first.weight, kOnlineAntonymBaseWeight);
      expect(merged.note, contains('维基词典'), reason: '图说明如实标注在线来源');
    });

    test('mergeOnlineAntonyms：空反义词 / 全被去重 ⇒ 原样返回（静默降级）', () {
      final g = _sampleGraph();
      expect(identical(mergeOnlineAntonyms(g, antonyms: const <String>[]), g), isTrue);
      expect(
        identical(
          mergeOnlineAntonyms(
            g,
            antonyms: g.relations.map((SemanticRelation r) => r.target),
          ),
          g,
        ),
        isTrue,
        reason: '全是图中已有 target ⇒ 不追加',
      );
    });

    test('mergeOnlineAntonyms：最多 3 条，不挤光离线结构', () {
      final g = _sampleGraph();
      final merged = mergeOnlineAntonyms(
        g,
        antonyms: const <String>['a1', 'a2', 'a3', 'a4', 'a5'],
      );
      final added = merged.relations.where((SemanticRelation r) => r.source.startsWith('在线·'));
      expect(added.length, kOnlineAntonymMax);
      expect(merged.relations.length, g.relations.length + kOnlineAntonymMax);
    });

    test('hasOnlineRelations：合并前 false、合并后 true（界面说明区据此切换文案）', () {
      final g = _sampleGraph();
      expect(hasOnlineRelations(g), isFalse);
      expect(hasOnlineRelations(mergeOnlineAntonyms(g, antonyms: const <String>['good'])), isTrue);
    });

    test('sliceRelationsForDisplay：在线反义词权重最高，11 节点上限下不被截掉', () {
      final g = _sampleGraph();
      final merged = mergeOnlineAntonyms(g, antonyms: const <String>['bad', 'wrong', 'good']);
      final slice = sliceRelationsForDisplay(merged.relations, maxNodes: merged.uiHint.maxNodes);
      final visibleAntonyms =
          slice.visible.where((SemanticRelation r) => r.source.startsWith('在线·')).toList();
      expect(visibleAntonyms.length, 3, reason: '3 条在线反义词都应出现在可见节点中');
      // 推导图里在线反义词权重 95 高于离线最高 90，稳居前排；
      // 精图样例有人工核验的 98 分关系，此处只要求都在可见列表内，不压过人工核验。
      expect(visibleAntonyms.first.weight, greaterThanOrEqualTo(kOnlineAntonymBaseWeight - 2));
    });
  });

  group('v2.40.0 在线反义词按词频优先（纯函数）', () {
    // 实测（2026-12-23，Free Dictionary 对 bad 的返回）：26 个反义词，**按字母序**排列，
    // good 排第 11 ⇒ v2.38/v2.39 限量取前 3 时只拿到 adequate/advantageous/beneficial，
    // 最典型的 good 反而进不了图（大哥真机反馈「没有 good」）。
    const badAntonyms = <String>[
      'adequate', 'advantageous', 'beneficial', 'benevolent', 'choice',
      'competent', 'excellent', 'exceptional', 'first-class', 'first-rate',
      'good', 'honest', 'just', 'premium', 'prime', 'profitable',
      'propitious', 'reputable', 'right', 'sincere', 'sufficient',
      'superior', 'true', 'upright', 'virtuous', 'worthy',
    ];

    test('不传词频：保持数据源原序（向后兼容，good 仍被挤在前 3 之外）', () {
      final cleaned = cleanOnlineAntonyms(badAntonyms, centerWord: 'bad', max: 3);
      expect(cleaned, <String>['adequate', 'advantageous', 'beneficial']);
      expect(cleaned.contains('good'), isFalse,
          reason: '锁住 v2.39.0 的旧行为，作为本次改动的对照基线');
    });

    test('传入真实词频：good 优先进图（ECDICT f 字段，越小越常用）', () async {
      await DictService.ensureLoaded();
      final cleaned = cleanOnlineAntonyms(
        badAntonyms,
        centerWord: 'bad',
        max: 3,
        frequencyRank: DictService.frequencyRank,
      );
      expect(cleaned.contains('good'), isTrue, reason: 'good 必须进图（大哥反馈的核心诉求）');
      expect(cleaned.indexOf('good'), lessThan(3), reason: 'good 必须排进前 3');
      expect(cleaned.length, 3, reason: '仍然限量 3，不挤光离线结构');
      // 实测 ECDICT 词频：just 66 < good 73 < right 193（adequate 2398），
      // 所以前 3 名是 just/good/right —— good 稳在其中，不再像 v2.39.0 那样被字母序挤掉。
      expect(cleaned.take(3), containsAll(<String>['good', 'right']));
    });

    test('无词频的词排在有词频之后（不臆造数值），同组按字母序', () {
      const freq = <String, int>{'good': 73, 'right': 193};
      final cleaned = cleanOnlineAntonyms(
        const <String>['zebra', 'good', 'right', 'yak'],
        centerWord: 'bad',
        max: 4,
        frequencyRank: (String w) => freq[w.toLowerCase()],
      );
      expect(cleaned, <String>['good', 'right', 'yak', 'zebra']);
    });

    test('mergeOnlineAntonyms：传词频后高频词拿到最高权重 95', () async {
      await DictService.ensureLoaded();
      final g = _sampleGraph();
      final merged = mergeOnlineAntonyms(
        g,
        antonyms: badAntonyms,
        frequencyRank: DictService.frequencyRank,
      );
      final added =
          merged.relations.where((SemanticRelation r) => r.source.startsWith('在线·')).toList();
      expect(added.length, kOnlineAntonymMax);
      expect(added.map((SemanticRelation r) => r.target), contains('good'),
          reason: 'good 必须在在线反义词里（大哥反馈的核心诉求）');
      expect(added.first.weight, kOnlineAntonymBaseWeight, reason: '95 起，保证 11 节点上限下不被截掉');
      final goodRel = added.firstWhere((SemanticRelation r) => r.target == 'good');
      expect(goodRel.weight, greaterThanOrEqualTo(kOnlineAntonymBaseWeight - 2),
          reason: 'good 的权重必须够高，不被 11 节点上限截掉');
      final slice = sliceRelationsForDisplay(merged.relations, maxNodes: merged.uiHint.maxNodes);
      expect(
        slice.visible.where((SemanticRelation r) => r.target == 'good').isNotEmpty,
        isTrue,
        reason: 'good 必须真的出现在可见节点里（不只存在于关系表）',
      );
    });

    test('DictService.frequencyRank：无词条/无词频返回 null（不臆造数值）', () async {
      await DictService.ensureLoaded();
      expect(DictService.frequencyRank('good'), isNotNull);
      expect(DictService.frequencyRank('good'), lessThan(DictService.frequencyRank('adequate')!),
          reason: 'good 比 adequate 更常用（实测 73 < 2398）');
      expect(DictService.frequencyRank('zzz-not-a-real-word-xyz'), isNull);
      expect(DictService.frequencyRank(''), isNull);
    });
  });
}
