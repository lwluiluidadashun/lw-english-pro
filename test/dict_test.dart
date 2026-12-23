import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/dict.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await DictService.ensureLoaded();
  });

  test('富词库：音标 + 中文/英文释义 + 标签 + 词形', () {
    final e = DictService.lookup('abandon');
    expect(e, isNotNull);
    expect(e!.phonetic, isNotEmpty);
    expect(e.translation, contains('放弃'));
    expect(e.definition, isNotEmpty);
    expect(e.collins, greaterThan(0));
    expect(e.examLabels, contains('四级'));
    expect(e.forms.map((f) => f.key), contains('过去式'));
  });

  test('变形回退：took -> take', () {
    final t = DictService.lookup('took');
    expect(t, isNotNull);
    expect(t!.word, 'take');
  });

  test('常用短语索引', () {
    final ph = DictService.relatedPhrases('take');
    expect(ph, isNotEmpty);
    expect(ph.any((p) => p.word.contains('take')), isTrue);
  });

  test('v2.37.0 精选短语包：time 能搜到高频固定搭配且带中文释义', () {
    final ph = DictService.relatedPhrases('time');
    final byWord = <String, String>{
      for (final e in ph) e.word.toLowerCase(): e.translation,
    };
    // 用户点名要的高频搭配，全部应命中且释义正确
    expect(byWord.containsKey('in time'), isTrue);
    expect(byWord['in time'], contains('及时'));
    expect(byWord.containsKey('on time'), isTrue);
    expect(byWord['on time'], contains('准时'));
    expect(byWord.containsKey('all the time'), isTrue);
    expect(byWord['all the time'], contains('一直'));
    expect(byWord.containsKey('at the same time'), isTrue);
    expect(byWord.containsKey('from time to time'), isTrue);
    // 覆盖度：含 time 的短语应远多于旧词库的 10 条
    expect(ph.length, greaterThan(60));
  });

  test('v2.37.0 精选短语包不吞掉旧词库短语', () {
    // 旧 887 条里不在新包的词（如 ad hoc）必须仍在
    final ph = DictService.relatedPhrases('ad');
    expect(ph.any((p) => p.word.toLowerCase() == 'ad hoc'), isTrue);
    // 词库规模护栏：新包并入后短语总数应大幅增长
    expect(DictService.phraseCount, greaterThan(15000));
  });

  test('词库规模', () {
    expect(DictService.baseWordCount, greaterThan(50000));
    expect(DictService.phraseCount, greaterThan(500));
  });

  test('同根词：relax 能找到同族词', () {
    final sr = DictService.sameRoot('relax');
    expect(sr, isNotEmpty);
    // 同根词不应包含自己
    expect(sr.any((e) => e.word == 'relax'), isFalse);
  });

  test('同根词：短词不返回噪声', () {
    expect(DictService.sameRoot('a'), isEmpty);
  });
}
