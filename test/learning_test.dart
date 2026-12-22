import 'package:engpro/export.dart';
import 'package:engpro/learning.dart';
import 'package:engpro/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('断点续学', () {
    test('只在合理区间恢复，开头/结尾/越界都回 0', () {
      expect(resumePositionMs(0, 60000), 0);
      expect(resumePositionMs(-1, 60000), 0);
      expect(resumePositionMs(12345, 60000), 12345); // 正常恢复
      expect(resumePositionMs(59000, 60000), 0); // 结尾 1 秒 → 不恢复
      expect(resumePositionMs(58000, 60000), 0); // 结尾 2 秒 → 不恢复
      expect(resumePositionMs(57999, 60000), 57999); // 差 1ms → 恢复
      expect(resumePositionMs(99999, 60000), 0); // 超过时长 → 不恢复
      expect(resumePositionMs(1000, 0), 0); // 时长未知 → 不恢复
    });
  });

  group('A-B 区间循环', () {
    test('规范化：A>B 交换不了就夹住，B 越界截到时长，区间至少 200ms', () {
      final a = normalizeAbRange(5000, 9000, 60000);
      expect(a.aMs, 5000);
      expect(a.bMs, 9000);
      expect(a.lengthMs, 4000);

      final b = normalizeAbRange(5000, 1000, 60000);
      expect(b.aMs, 5000);
      expect(b.bMs, 5200); // 太短 → 补到 200ms
      expect(b.lengthMs, 200);

      final c = normalizeAbRange(5000, 99999, 60000);
      expect(c.bMs, 60000); // 超出时长 → 截到结尾

      final d = normalizeAbRange(-100, 3000, 60000);
      expect(d.aMs, 0); // 负数夹到 0
    });

    test('到 B 才回跳，A 内和 B 后 3 秒外都不跳；字幕偏移参与换算', () {
      final r = normalizeAbRange(10000, 15000, 60000);
      expect(shouldLoopBackAb(posMs: 10000, range: r, subOffsetMs: 0), false);
      expect(shouldLoopBackAb(posMs: 14999, range: r, subOffsetMs: 0), false);
      expect(shouldLoopBackAb(posMs: 15000, range: r, subOffsetMs: 0), true);
      expect(shouldLoopBackAb(posMs: 17999, range: r, subOffsetMs: 0), true);
      expect(shouldLoopBackAb(posMs: 18000, range: r, subOffsetMs: 0), false);
      // 字幕延后 2 秒（偏移 -2000）→ 播放到 13000 就到 B 的字幕时间
      expect(shouldLoopBackAb(posMs: 13000, range: r, subOffsetMs: -2000), true);
      expect(shouldLoopBackAb(posMs: 12999, range: r, subOffsetMs: -2000), false);
    });

    test('单句循环沿用句尾 3 秒窗，偏移一致', () {
      expect(shouldLoopBackLine(posMs: 9999, lineEndMs: 10000, subOffsetMs: 0), false);
      expect(shouldLoopBackLine(posMs: 10000, lineEndMs: 10000, subOffsetMs: 0), true);
      expect(shouldLoopBackLine(posMs: 12999, lineEndMs: 10000, subOffsetMs: 0), true);
      expect(shouldLoopBackLine(posMs: 13000, lineEndMs: 10000, subOffsetMs: 0), false);
      // 字幕延后 2 秒 → 播放到 8000 就到句尾（10000 + (-2000)）
      expect(shouldLoopBackLine(posMs: 7999, lineEndMs: 10000, subOffsetMs: -2000), false);
      expect(shouldLoopBackLine(posMs: 8000, lineEndMs: 10000, subOffsetMs: -2000), true);
      expect(shouldLoopBackLine(posMs: 12000, lineEndMs: 10000, subOffsetMs: -2000), false);
    });
  });

  group('CSV 导出', () {
    test('逗号/引号/换行都转义，中文原样，空值不写 null', () {
      expect(csvCell('hello'), 'hello');
      expect(csvCell('a,b'), '"a,b"');
      expect(csvCell('say "hi"'), '"say ""hi"""');
      expect(csvCell('line1\nline2'), '"line1\nline2"');
      expect(csvCell('原句，中文'), '原句，中文'); // 中文逗号不触发
      expect(csvCell(null), '');
    });

    test('整行按列拼，带引号的列不污染相邻列', () {
      expect(csvLine(['word', 'a,b', 3]), 'word,"a,b",3');
      expect(csvLine(['ា', '"x"', '']), 'ា,"""x""",');
    });
  });

  group('生词语境', () {
    test('原句+翻译+时间点格式化，无翻译不留空行', () {
      expect(formatWordContext(sentence: 'I know a word.'),
          'I know a word.');
      expect(formatWordContext(sentence: '  I know a word.  ', translation: ' 我认识一个词 ', timeMs: 65000),
          'I know a word.\n译：我认识一个词\n@01:05');
      expect(formatWordContext(sentence: 'Hi', timeMs: 0), 'Hi');
    });

    test('难句键同资料同句唯一，跨资料区分', () {
      expect(sentenceKey(3, 12), '3:12');
      expect(sentenceKey(3, 12), sentenceKey(3, 12));
      expect(sentenceKey(4, 12), isNot(sentenceKey(3, 12)));
    });

    test('时间栏格式', () {
      expect(formatSeconds(0), '00:00');
      expect(formatSeconds(65), '01:05');
      expect(formatSeconds(-1), '00:00');
    });
  });

  group('CSV 导出内容', () {
    test('生词 CSV 带 BOM、表头与带逗号原句转义', () {
      final csv = wordsCsv([
        WordCard(
          word: 'test',
          phonetic: '/test/',
          meaning: '测试',
          context: 'Say "test", please',
          contextTranslation: '请说 test',
          timeMs: 65000,
          reps: 2,
        ),
      ]);
      expect(csv.startsWith('\uFEFF'), true);
      expect(csv, contains('单词,音标,释义,原句,原句翻译,时间点,复习次数'));
      expect(csv, contains('"Say ""test"", please"'));
      expect(csv, contains('01:05,2'));
    });

    test('难句 CSV 带翻译与时间，逗号不污染列数', () {
      final csv = sentencesCsv([
        SavedSentence(
          materialId: 1,
          lineIndex: 3,
          text: 'Well, I think so',
          translation: '嗯，我也这么想',
          timeMs: 9000,
        ),
      ]);
      expect(csv.startsWith('\uFEFF'), true);
      expect(csv, contains('原句,中文翻译,时间点,句序号'));
      expect(csv, contains('"Well, I think so"'));
      expect(csv, contains('00:09,3'));
    });

    test('导出文件名带日期前缀', () {
      expect(exportFileName('生词', DateTime(2026, 12, 16)), '李武英语进阶_生词_20261216.csv');
    });
  });

  group('字幕当前句居中偏移', () {
    test('首行不滚出负数', () {
      expect(centerScrollOffset(index: 0, itemHeight: 100, viewportHeight: 400, maxScrollExtent: 10000), 0);
    });

    test('中间行落在视口正中', () {
      expect(centerScrollOffset(index: 5, itemHeight: 100, viewportHeight: 400, maxScrollExtent: 10000), 350);
    });

    test('末尾行被最大滚动距离截断，不超过底', () {
      expect(centerScrollOffset(index: 100, itemHeight: 100, viewportHeight: 400, maxScrollExtent: 9000), 9000);
    });

    test('内容短于一屏时不滚动', () {
      expect(centerScrollOffset(index: 3, itemHeight: 100, viewportHeight: 800, maxScrollExtent: 0), 0);
    });

    test('异常尺寸不抛错且返回 0', () {
      expect(centerScrollOffset(index: 5, itemHeight: 0, viewportHeight: 400, maxScrollExtent: 10000), 0);
      expect(centerScrollOffset(index: -1, itemHeight: 100, viewportHeight: 400, maxScrollExtent: 10000), 0);
    });
  });
}
