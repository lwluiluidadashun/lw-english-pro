// v2.41.0：语义图搭配合并按使用频率降序 + 解析层上限放开（修 bad 图缺 good）。
//
// 两个需求同批落地：
// ① 甲方案：解析层反义词收集上限 10 → 64（v2.40.0 只改了下游排序口径，
//    没动解析上限 ⇒ good 在排序之前就已被丢弃，真机复现「为什么没有good」）。
// ② 搭配排序改为「使用频率高的固定搭配在前，频率低的在后」（大哥 2026-12-23）。
//
// 事实基础（2026-12-23 实测）：
// - Free Dictionary 对 bad 返回 26 个反义词，**按字母序**，good 排第 11。
// - ECDICT 短语表 PH 的 f 字段全是 10000000（887/887）⇒ 短语本身无词频，
//   频率必须另取源：构建期用 wordfreq 3.1.1 算 zipf（16498 条 100% 有值）。
// - time 的搭配里 in time=6.25 / on time=6.20 属高频，而 a convenient time=4.15
//   ⇒「短词优先」只是碰巧对，排序口径本身是错的。

import 'dart:io';

import 'package:engpro/dict.dart';
import 'package:engpro/online_dict.dart';
import 'package:engpro/semantic_graph.dart';
import 'package:engpro/semantic_graph_derived.dart';
import 'package:engpro/semantic_graph_online.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('① 甲方案：解析层上限 10 → 64（good 不再在排序前被丢）', () {
    test('parseFreeDict 收全 26 个反义词（原先 10 条上限把 good 砍掉了）', () {
      // 构造与 Free Dictionary 对 bad 的真实返回同形的响应（26 个，字母序）。
      final ants = <String>[
        'adequate', 'advantageous', 'beneficial', 'benevolent', 'choice',
        'competent', 'excellent', 'exceptional', 'first-class', 'first-rate',
        'good', 'honest', 'just', 'premium', 'prime', 'profitable',
        'propitious', 'reputable', 'right', 'sincere', 'sufficient',
        'superior', 'true', 'upright', 'virtuous', 'worthy',
      ];
      final data = <Map<String, dynamic>>[
        {
          'word': 'bad',
          'meanings': <Map<String, dynamic>>[
            {
              'partOfSpeech': 'adjective',
              'antonyms': ants,
              'synonyms': <String>['poor', 'evil'],
              'definitions': <Object>[],
            }
          ],
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.antonyms.length, 26, reason: '解析层必须收全，不能在下游排序前截断');
      expect(r.antonyms.contains('good'), isTrue,
          reason: 'good 在字母序第 11 位——旧上限 10 正好把它砍掉（大哥真机反馈的根因）');
      expect(r.antonyms.indexOf('good'), 10, reason: '字母序位置与实测一致（good 是第 11 个）');
    });

    test('解析层上限常量是 64（不再是 10）', () {
      expect(kFreeDictCollectCap, 64);
    });

    test('解析层仍受上限保护（异常数据源返回海量反义词不会撑爆内存）', () {
      final huge = List<String>.generate(200, (int i) => 'w$i');
      final data = <Map<String, dynamic>>[
        {
          'word': 'x',
          'meanings': <Map<String, dynamic>>[
            {
              'antonyms': huge,
              'definitions': <Object>[],
            }
          ],
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.antonyms.length, kFreeDictCollectCap);
    });
  });

  group('② 搭配按使用频率降序（纯函数）', () {
    test('频率高的搭配排前面：in time / on time 优先于低频长搭配', () {
      // 假频率表：故意让「长搭配」频率高、「短搭配」频率低，
      // 以证明排序真的看频率（而不是碰巧短词优先）。
      final freq = <String, int>{
        'in time': 100,
        'on time': 90,
        'a convenient time': 800,
        'a matter of time': 700,
      };
      final rels = deriveCollocationRelations(
        word: 'time',
        phrases: const <String>[
          'a convenient time', 'in time', 'a matter of time', 'on time',
        ],
        maxRelations: 10,
        phraseFrequency: (String p) => freq[p],
      );
      expect(rels.map((r) => r.target).toList(),
          <String>['a convenient time', 'a matter of time', 'in time', 'on time'],
          reason: '必须严格按频率降序；短词优先会给出相反结果');
      // 权重递减 ⇒ 展示层按权重截断时高频的自然在前
      expect(rels[0].weight, greaterThan(rels[3].weight));
    });

    test('无频率的搭配排到有频率之后（不臆造数值）', () {
      final freq = <String, int>{'in time': 100};
      final rels = deriveCollocationRelations(
        word: 'time',
        phrases: const <String>['a matter of time', 'in time'],
        maxRelations: 10,
        phraseFrequency: (String p) => freq[p],
      );
      expect(rels.map((r) => r.target).toList(), <String>['in time', 'a matter of time']);
    });

    test('不传频率回调：退回 v2.39.0 的词数升序口径（向后兼容）', () {
      final rels = deriveCollocationRelations(
        word: 'time',
        phrases: const <String>['a matter of time', 'in time', 'on time'],
        maxRelations: 10,
      );
      expect(rels.map((r) => r.target).toList(),
          <String>['in time', 'on time', 'a matter of time']);
    });

    test('全量模式保留所有搭配（频率排序不丢关系）', () {
      final rels = deriveCollocationRelations(
        word: 'time',
        phrases: const <String>['in time', 'on time', 'a matter of time'],
        maxRelations: 100000,
        phraseFrequency: (String p) => p == 'in time' ? 100 : 10,
      );
      expect(rels.length, 3);
    });
  });

  group('③ 真实数据：词频表 + 两处入口接线', () {
    test('搭配词频表已打进包，覆盖全库且含高频搭配', () async {
      await DictService.ensureLoaded();
      // in time / on time 必须有频率（构建期用 wordfreq 算）
      expect(DictService.phraseFrequency('in time'), isNotNull);
      expect(DictService.phraseFrequency('on time'), isNotNull);
      expect(DictService.phraseFrequency('in time')!,
          greaterThan(DictService.phraseFrequency('a convenient time')!),
          reason: '实测 in time 6.25 > a convenient time 4.15');
      // 不存在的搭配返回 null（不臆造数值）
      expect(DictService.phraseFrequency('zzz not a real collocation qqq'), isNull);
    });

    test('relatedPhrases 按频率降序：time 的高频搭配排前面', () async {
      await DictService.ensureLoaded();
      final ph = DictService.relatedPhrases('time');
      expect(ph.isNotEmpty, isTrue);
      expect(ph.first.word.toLowerCase(), 'in time',
          reason: 'in time 频率 6.25 最高 ⇒ 排第一（改前是 about time）');
      final idxIn = ph.indexWhere((e) => e.word.toLowerCase() == 'in time');
      final idxConv = ph.indexWhere((e) => e.word.toLowerCase() == 'a convenient time');
      expect(idxIn, lessThan(idxConv));
    });

    test('buildDerivedSemanticGraph 传入词频回调后，高频搭配优先进可见节点', () async {
      await DictService.ensureLoaded();
      final entry = DictService.lookup('time')!;
      final phrases = DictService.relatedPhrases('time');
      final g = buildDerivedSemanticGraph(
        word: entry.word,
        phonetic: entry.phonetic,
        translation: entry.translation,
        tags: entry.examLabels,
        exchange: entry.exchange,
        sameRootWords: const <String>[],
        phrases: phrases.map((DictEntry e) => e.word).toList(),
        phraseGlosses: <String, String>{
          for (final e in phrases)
            if (e.translation.trim().isNotEmpty) e.word.toLowerCase(): e.translation.trim(),
        },
        confusable: confusableGroupFrom(DictService.confusableWords, entry.word),
        allowedSameRootWords: DictService.wordSet ?? const <String>{},
        keepAllRelations: true,
        phraseFrequency: DictService.phraseFrequency,
      )!;
      final slice = sliceRelationsForDisplay(g.relations, maxNodes: g.uiHint.maxNodes);
      final visibleCollocs = slice.visible
          .where((SemanticRelation r) => r.type == 'collocation')
          .map((SemanticRelation r) => r.target.toLowerCase())
          .toList();
      expect(visibleCollocs.contains('in time'), isTrue,
          reason: 'in time 必须出现在中心图可见节点里（改前被 about time 等挤掉）');
      expect(visibleCollocs.contains('on time'), isTrue);
      expect(visibleCollocs.first, 'in time',
          reason: '可见搭配里频率最高的排第一');
    });

    test('bad 图的 good 反义词：解析上限放开后能进图', () async {
      await DictService.ensureLoaded();
      // 复刻 Free Dictionary 对 bad 的真实返回（26 个，字母序）
      const raw26 = <String>[
        'adequate', 'advantageous', 'beneficial', 'benevolent', 'choice',
        'competent', 'excellent', 'exceptional', 'first-class', 'first-rate',
        'good', 'honest', 'just', 'premium', 'prime', 'profitable',
        'propitious', 'reputable', 'right', 'sincere', 'sufficient',
        'superior', 'true', 'upright', 'virtuous', 'worthy',
      ];
      final entry = DictService.lookup('bad')!;
      final phrases = DictService.relatedPhrases('bad');
      final g = buildDerivedSemanticGraph(
        word: entry.word,
        phonetic: entry.phonetic,
        translation: entry.translation,
        tags: entry.examLabels,
        exchange: entry.exchange,
        sameRootWords: const <String>[],
        phrases: phrases.map((DictEntry e) => e.word).toList(),
        phraseGlosses: const <String, String>{},
        confusable: confusableGroupFrom(DictService.confusableWords, entry.word),
        allowedSameRootWords: DictService.wordSet ?? const <String>{},
        keepAllRelations: true,
      )!;
      final merged = mergeOnlineAntonyms(
        g,
        antonyms: raw26,
        frequencyRank: DictService.frequencyRank,
      );
      final slice = sliceRelationsForDisplay(merged.relations, maxNodes: merged.uiHint.maxNodes);
      final onlineTargets = slice.visible
          .where((SemanticRelation r) => r.source.startsWith('在线·'))
          .map((SemanticRelation r) => r.target.toLowerCase())
          .toList();
      expect(onlineTargets.contains('good'), isTrue,
          reason: 'good 必须出现在 bad 图的可见节点里（大哥的核心诉求）');
    });

    test('UI 接线护栏：两处入口都要把词频回调传进去', () {
      final sheet = File('lib/widgets/word_sheet.dart').readAsStringSync();
      final preview = File('lib/widgets/semantic_graph_preview.dart').readAsStringSync();
      expect(sheet, contains('phraseFrequency: DictService.phraseFrequency'));
      expect(preview, contains('phraseFrequency: DictService.phraseFrequency'));
    });

    test('UI 接线护栏：解析层上限常量与新写法都在', () {
      final dict = File('lib/online_dict.dart').readAsStringSync();
      expect(dict, contains('kFreeDictCollectCap'));
      expect(dict, contains('ants.length < kFreeDictCollectCap'));
      // 旧的 10 条硬上限不能还在（否则 good 又被砍掉）
      final codeLines = dict
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//') && !l.trimLeft().startsWith('///'))
          .join('\n');
      expect(codeLines.contains('ants.length < 10'), isFalse);
    });

    test('词频资产已登记进包（目录声明 ⇒ 自动进包，但仍要钉住文件存在）', () {
      final f = File('assets/semantic_graph/phrase_freq.json');
      expect(f.existsSync(), isTrue, reason: '词频资产必须在仓库里，否则 App 端无频率可查');
      expect(f.lengthSync(), greaterThan(100000));
    });
  });
}
