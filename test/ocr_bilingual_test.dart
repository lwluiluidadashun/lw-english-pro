// 双语 OCR 纯函数测试：双框默认位置、命中、双语时间配对、双行 SRT 生成。
// 测试先行：先钉死边界，再写实现。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/auto_subtitle.dart';
import 'package:engpro/ocr_bilingual.dart';
import 'package:engpro/srt.dart';

SubtitleCue cue(int s, int e, String t) =>
    SubtitleCue(Duration(milliseconds: s), Duration(milliseconds: e), t);

void main() {
  group('双框状态', () {
    test('默认英文框在上、中文框在下，均夹在画面内', () {
      final r = defaultBilingualRegions();
      expect(r.english.y + r.english.height, lessThanOrEqualTo(r.chinese.y + 0.001));
      expect(r.english.x, greaterThanOrEqualTo(0));
      expect(r.chinese.y + r.chinese.height, lessThanOrEqualTo(1.0001));
    });

    test('命中测试：点在上框返回 english，下框返回 chinese，框外返回 outside', () {
      final r = defaultBilingualRegions();
      final enMid = (x: r.english.x + r.english.width / 2, y: r.english.y + r.english.height / 2);
      final zhMid = (x: r.chinese.x + r.chinese.width / 2, y: r.chinese.y + r.chinese.height / 2);
      expect(hitBilingualRegion(enMid, r), OcrLang.english);
      expect(hitBilingualRegion(zhMid, r), OcrLang.chinese);
      expect(hitBilingualRegion((x: 0.5, y: 0.02), r), isNull);
    });

    test('两框重叠区域优先判给当前激活的框', () {
      final r = defaultBilingualRegions();
      final overlapPt = (x: r.english.x + r.english.width / 2, y: r.chinese.y + 0.001);
      expect(hitBilingualRegion(overlapPt, r, active: OcrLang.chinese), OcrLang.chinese);
    });
  });

  group('双语时间配对', () {
    test('英文句与同一时间的中文句配对', () {
      final pairs = pairBilingualCues(
        [cue(1000, 4000, 'Hello world')],
        [cue(1000, 4000, '你好世界')],
      );
      expect(pairs.length, 1);
      expect(pairs.first.en.text, 'Hello world');
      expect(pairs.first.zh?.text, '你好世界');
    });

    test('中文句时间偏移但在容差内仍配对', () {
      final pairs = pairBilingualCues(
        [cue(1000, 4000, 'Hello')],
        [cue(1200, 4200, '你好')],
        toleranceMs: 500,
      );
      expect(pairs.first.zh?.text, '你好');
    });

    test('超出容差不配对，中文为 null', () {
      final pairs = pairBilingualCues(
        [cue(1000, 4000, 'Hello')],
        [cue(20000, 23000, '无关')],
        toleranceMs: 500,
      );
      expect(pairs.first.zh, isNull);
    });

    test('数量不等时按时间就近，中文不重复用', () {
      final pairs = pairBilingualCues(
        [cue(1000, 3000, 'A'), cue(5000, 7000, 'B')],
        [cue(1000, 3000, '甲')],
      );
      expect(pairs.length, 2);
      expect(pairs[0].zh?.text, '甲');
      expect(pairs[1].zh, isNull);
    });
  });

  group('双行 SRT 生成', () {
    test('双语配对生成双行 SRT，parseSubtitles 拆出英文+中文', () {
      final pairs = pairBilingualCues(
        [cue(1000, 4000, 'Hello world'), cue(5000, 8000, 'Good morning')],
        [cue(1000, 4000, '你好世界'), cue(5000, 8000, '早上好')],
      );
      final srt = bilingualCuesToSrt(pairs);
      final subs = parseSubtitles(srt);
      expect(subs.length, 2);
      expect(subs[0].text, 'Hello world');
      expect(subs[0].translation, '你好世界');
      expect(subs[1].text, 'Good morning');
      expect(subs[1].translation, '早上好');
    });

    test('未配对的英文句只写单行，translation 为 null', () {
      final pairs = pairBilingualCues(
        [cue(1000, 4000, 'Only English')],
        const [],
      );
      final srt = bilingualCuesToSrt(pairs);
      final subs = parseSubtitles(srt);
      expect(subs.single.text, 'Only English');
      expect(subs.single.translation, isNull);
    });

    test('序号从 1 开始，时间用英文句', () {
      final pairs = pairBilingualCues([cue(1000, 4000, 'Hi there')], const []);
      final srt = bilingualCuesToSrt(pairs);
      expect(srt, contains('1\n'));
      expect(srt, contains('00:00:01,000 --> 00:00:04,000'));
    });
  });
}
