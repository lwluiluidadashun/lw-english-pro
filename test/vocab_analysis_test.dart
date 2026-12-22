// 全篇字幕词汇分析纯函数测试：先红后绿。
// 锁死：词形归并、频次统计、出现句索引、考试标签/难度、生词本标记、过滤与排序口径。
import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/dict.dart';
import 'package:engpro/vocab_analysis.dart';

DictEntry _e(String w, {int freq = 100000, String tag = '', int collins = 0, bool oxford = false}) =>
    DictEntry(word: w, freq: freq, tag: tag, collins: collins, oxford: oxford);

void main() {
  // 查词回调：复数归一 + 大小写归一，模拟真实词库 lookup 的健壮性要求。
  DictEntry? lookup(String raw) {
    final w = raw.toLowerCase().replaceFirst(RegExp(r's$'), '');
    final table = {
      'apple': _e('apple', freq: 200, tag: 'zk cet4', collins: 3, oxford: true),
      'run': _e('run', freq: 500, tag: 'gk cet4', collins: 4),
      'rare': _e('rare', freq: 9000, tag: 'gre ielts', collins: 2),
    };
    return table[w];
  }

  group('analyzeVocabulary 全篇词汇表', () {
    final lines = [
      'Apple apples run fast.',
      'He runs to the rare tree.',
      'An apple a day.',
    ];

    test('统计频次、归并词形、记录出现的句子索引', () {
      final rows = analyzeVocabulary(lines, lookup: lookup);
      final apple = rows.firstWhere((r) => r.word == 'apple');
      expect(apple.count, 3); // apple/apples/Apple/apple 四次中出现三次归一
      expect(apple.lineIndexes, [0, 2]);
      final run = rows.firstWhere((r) => r.word == 'run');
      expect(run.count, 2); // run + runs
      expect(run.lineIndexes, [0, 1]);
    });

    test('带出词库元数据：音标以外的难度/考试标签/词频', () {
      final rows = analyzeVocabulary(lines, lookup: lookup);
      final apple = rows.firstWhere((r) => r.word == 'apple');
      expect(apple.freq, 200);
      expect(apple.collins, 3);
      expect(apple.oxford, isTrue);
      expect(apple.examLabels, contains('中考'));
      expect(apple.examLabels, contains('四级'));
    });

    test('不在词库的词单独列出，count 保留，元数据留空不编造', () {
      final rows = analyzeVocabulary(['Zzqq word here.'], lookup: lookup);
      final unknown = rows.firstWhere((r) => r.word == 'zzqq');
      expect(unknown.count, 1);
      expect(unknown.freq, isNull);
      expect(unknown.examLabels, isEmpty);
    });

    test('生词本集合标记 isSaved，不影响统计', () {
      final rows = analyzeVocabulary(lines, lookup: lookup, savedWords: {'apple'});
      expect(rows.firstWhere((r) => r.word == 'apple').isSaved, isTrue);
      expect(rows.firstWhere((r) => r.word == 'run').isSaved, isFalse);
    });

    test('默认按词频从常用到生僻排序（freq 小在前）；未知词排最后', () {
      final rows = analyzeVocabulary(lines, lookup: lookup);
      final apple = rows.indexWhere((r) => r.word == 'apple');
      final run = rows.indexWhere((r) => r.word == 'run');
      final rare = rows.indexWhere((r) => r.word == 'rare');
      expect(apple, lessThan(run));
      expect(run, lessThan(rare));
    });

    test('可按难度排序：考试标签数多、柯林斯星级高的靠前', () {
      final rows = analyzeVocabulary(
        lines,
        lookup: lookup,
        sort: VocabSort.difficulty,
      );
      final rare = rows.indexWhere((r) => r.word == 'rare');
      final apple = rows.indexWhere((r) => r.word == 'apple');
      // rare 是 GRE/雅思生僻词，难度排序应在 apple 之前
      expect(rare, lessThan(apple));
    });

    test('过滤：只看生词本 / 只看有考试标签', () {
      final all = analyzeVocabulary(lines, lookup: lookup, savedWords: {'run'});
      // 未命中词库的词也会列出，故总数 > 3；下面按过滤口径分别断言。
      expect(all.length, greaterThan(3));
      final saved = analyzeVocabulary(lines,
          lookup: lookup, savedWords: {'run'}, filter: VocabFilter.savedOnly);
      expect(saved.map((r) => r.word).toList(), ['run']);
      const tagged = VocabFilter.examOnly;
      final exams = analyzeVocabulary(lines, lookup: lookup, filter: tagged);
      expect(exams.every((r) => r.examLabels.isNotEmpty), isTrue);
    });

    test('空字幕与空行返回空表，不抛异常', () {
      expect(analyzeVocabulary(const [], lookup: lookup), isEmpty);
      expect(analyzeVocabulary(['', '   ', '123 !!!'], lookup: lookup), isEmpty);
    });

    test('句子索引去重升序：同一句多次出现只记一次', () {
      final rows = analyzeVocabulary(['Run run run!'], lookup: lookup);
      expect(rows.firstWhere((r) => r.word == 'run').lineIndexes, [0]);
    });
  });
}
