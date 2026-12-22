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
