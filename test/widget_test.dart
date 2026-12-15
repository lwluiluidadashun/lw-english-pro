import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/srt.dart';
import 'package:engpro/fsrs.dart';
import 'package:engpro/models.dart';

void main() {
  group('SRT/VTT 解析', () {
    test('解析标准 SRT', () {
      const raw = '1\r\n00:00:01,000 --> 00:00:03,500\r\nHello world.\r\n\r\n'
          '2\r\n00:00:04,000 --> 00:00:06,000\r\n<i>Second</i> line\r\n';
      final subs = parseSubtitles(raw);
      expect(subs.length, 2);
      expect(subs[0].start, const Duration(seconds: 1));
      expect(subs[0].end, const Duration(milliseconds: 3500));
      expect(subs[0].text, 'Hello world.');
      expect(subs[1].text, 'Second line');
    });

    test('解析 WebVTT（点号毫秒 + 无序号）', () {
      const raw = 'WEBVTT\n\n00:01.000 --> 00:02.500\nHi there\n\n'
          '00:03.000 --> 00:04.000 align:start\nNext one\n';
      final subs = parseSubtitles(raw);
      expect(subs.length, 2);
      expect(subs[0].start, const Duration(seconds: 1));
      expect(subs[1].text, 'Next one');
    });

    test('容错：BOM / 无效块跳过', () {
      const raw = '\uFEFFgarbage block\n\n1\n00:00:05,000 --> 00:00:07,000\nOK\n';
      final subs = parseSubtitles(raw);
      expect(subs.length, 1);
      expect(subs.first.text, 'OK');
    });
  });

  group('分词', () {
    test('英文行切分并识别可点词', () {
      final toks = tokenizeLine("I can't do it, well-known!");
      expect(toks.where(isWordToken).toList(), ["I", "can't", "do", "it", "well-known"]);
    });
  });

  group('FSRS 调度', () {
    test('新词按评分给出间隔且良好 > 重来', () {
      final now = DateTime(2026, 12, 15, 10);
      final card = WordCard(word: 'test', reps: 0, dueMs: now.millisecondsSinceEpoch, difficulty: 5);
      final again = Fsrs.review(WordCard.fromMap(card.toMap()), 1, now);
      final good = Fsrs.review(WordCard.fromMap(card.toMap()), 3, now);
      expect(again.reps, 1);
      expect(again.lapses, 1);
      expect(good.lapses, 0);
      expect(good.due.isAfter(now), true);
      expect(good.due.difference(now).inMinutes, greaterThan(again.due.difference(now).inMinutes));
    });

    test('复习后再次良好，稳定性不下降', () {
      final now = DateTime(2026, 12, 15, 10);
      final card = WordCard(word: 'test', reps: 1, stability: 2.0, difficulty: 5, dueMs: now.millisecondsSinceEpoch);
      final r = Fsrs.review(card, 3, now);
      expect(r.stability, greaterThanOrEqualTo(2.0));
      expect(r.reps, 2);
    });
  });
}
