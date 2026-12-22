import 'package:engpro/analysis.dart';
import 'package:engpro/models.dart';
import 'package:engpro/srt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('字幕解析', () {
    test('解析 SRT 基本结构', () {
      const srt = '''1
00:00:01,000 --> 00:00:03,500
Hello world

2
00:00:04,000 --> 00:00:06,000
Second line here
''';
      final subs = parseSubtitles(srt);
      expect(subs.length, 2);
      expect(subs[0].text, 'Hello world');
      expect(subs[0].start, const Duration(seconds: 1));
      expect(subs[0].end, const Duration(milliseconds: 3500));
      expect(subs[1].start, const Duration(seconds: 4));
    });

    test('解析 VTT', () {
      const vtt = '''WEBVTT

00:00:02.000 --> 00:00:04.000
VTT line
''';
      final subs = parseSubtitles(vtt);
      expect(subs.length, 1);
      expect(subs[0].text, 'VTT line');
      expect(subs[0].start, const Duration(seconds: 2));
    });

    test('分词与可查词判定', () {
      final toks = tokenizeLine("Don't stop me now!");
      expect(toks.contains("Don't"), isTrue);
      expect(toks.contains('now'), isTrue);
      expect(isWordToken('now'), isTrue);
      expect(isWordToken('!'), isFalse);
      expect(isWordToken(' '), isFalse);
    });
  });

  group('字幕同步定位（二分查找）', () {
    // 复制播放器里的定位算法做单元验证
    int findSubIndex(List<SubtitleLine> subs, Duration t) {
      var lo = 0, hi = subs.length - 1, ans = 0;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (subs[mid].start <= t) {
          ans = mid;
          lo = mid + 1;
        } else {
          hi = mid - 1;
        }
      }
      return ans;
    }

    final subs = <SubtitleLine>[
      SubtitleLine(index: 0, start: Duration.zero, end: const Duration(seconds: 2), text: 'a'),
      SubtitleLine(index: 1, start: const Duration(seconds: 2), end: const Duration(seconds: 4), text: 'b'),
      SubtitleLine(index: 2, start: const Duration(seconds: 4), end: const Duration(seconds: 6), text: 'c'),
      SubtitleLine(index: 3, start: const Duration(seconds: 6), end: const Duration(seconds: 8), text: 'd'),
    ];

    test('落在句内定位正确', () {
      expect(findSubIndex(subs, const Duration(milliseconds: 1500)), 0);
      expect(findSubIndex(subs, const Duration(milliseconds: 2500)), 1);
      expect(findSubIndex(subs, const Duration(milliseconds: 5000)), 2);
      expect(findSubIndex(subs, const Duration(milliseconds: 7000)), 3);
    });

    test('句间空隙保持在上一句，不会跳错行', () {
      expect(findSubIndex(subs, const Duration(milliseconds: 1900)), 0);
      expect(findSubIndex(subs, const Duration(milliseconds: 2100)), 1);
      expect(findSubIndex(subs, const Duration(milliseconds: 5900)), 2);
    });

    test('偏移后定位随之平移（对齐校准语义）', () {
      // 字幕整体偏晚 1 秒：视频位置 3 秒时应命中第 2 句（start=2s）
      const offsetMs = 1000;
      final t = const Duration(milliseconds: 3000) + const Duration(milliseconds: -offsetMs);
      expect(findSubIndex(subs, t), 1);
    });

    test('超出末尾定位到最后一句', () {
      expect(findSubIndex(subs, const Duration(seconds: 100)), 3);
    });
  });

  group('语法分析 · 离线导入', () {
    test('解析英文键 JSON', () {
      const json = '{"translation":"你好","structure":["How are you|怎么样"],'
          '"phrases":[{"phrase":"give up","meaning":"放弃"}],"grammar":["主语+系动词"]}';
      final r = AnalysisService.parseImported(json);
      expect(r.translation, '你好');
      expect(r.structure.length, 1);
      expect(r.phrases.length, 1);
      expect(r.phrases.first.phrase, 'give up');
      expect(r.phrases.first.meaning, '放弃');
      expect(r.grammar.length, 1);
    });

    test('解析豆包式中文键 JSON', () {
      const json = '{"1.翻译":"今天天气很好","2.意群":["Today | 今天","weather | 天气"],'
          '"3.重点词组":"give up — 放弃","4.语法要点":["there be 就近原则"]}';
      final r = AnalysisService.parseImported(json);
      expect(r.translation, '今天天气很好');
      expect(r.structure.length, 2);
      expect(r.phrases.first.phrase, 'give up');
      expect(r.grammar.length, 1);
    });

    test('解析 Markdown 分段', () {
      const md = '''翻译：这是一个测试句子

意群：
- How do you do | 你好
- Fine | 很好

语法要点：
1. 一般疑问句用 do
''';
      final r = AnalysisService.parseImported(md);
      expect(r.translation, '这是一个测试句子');
      expect(r.structure.length, 2);
      expect(r.grammar.length, 1);
    });

    test('解析带代码围栏的 JSON', () {
      const raw = '''```json
{"translation":"围栏测试","grammar":["要点1"]}
```''';
      final r = AnalysisService.parseImported(raw);
      expect(r.translation, '围栏测试');
      expect(r.grammar.length, 1);
    });

    test('纯文本兜底为翻译', () {
      final r = AnalysisService.parseImported('就是一段普通解释文字');
      expect(r.translation, '就是一段普通解释文字');
    });

    test('空内容抛异常', () {
      expect(() => AnalysisService.parseImported('   '), throwsA(isA<Exception>()));
    });
  });

  realWorldImportTest();

  group('AnalysisResult 序列化', () {
    test('JSON 往返不丢字段', () {
      final r = AnalysisResult(
        translation: '译文',
        structure: ['a|b'],
        phrases: [AnalysisService.parseImported('{"phrases":[{"phrase":"p","meaning":"m"}]}').phrases.first],
        grammar: ['g1'],
      );
      final back = AnalysisResult.fromJson(r.toJson());
      expect(back.translation, '译文');
      expect(back.structure.length, 1);
      expect(back.phrases.first.phrase, 'p');
      expect(back.grammar.first, 'g1');
    });
  });
}

/// 真实场景：豆包/其他 AI 的常见输出格式（回归用）
void realWorldImportTest() {
  test('Markdown 带 # 标题正确分段', () {
    const md = '''## 翻译
我很好，谢谢。

## 意群拆分
1. I am | 我
2. fine | 很好

## 重点词组
- thank you — 谢谢

## 语法要点
- be动词跟在主语后''';
    final r = AnalysisService.parseImported(md);
    expect(r.translation, '我很好，谢谢。');
    expect(r.structure.length, 2);
    expect(r.phrases.length, 1);
    expect(r.phrases.first.phrase, 'thank you');
    expect(r.grammar.length, 1);
  });

  test('豆包口语化输出正确分段', () {
    const raw = '''好的！这句 "I am doing well, thank you" 的意思是：
我挺好的，谢谢你。

意群：
1. I am doing well | 我挺好的
2. thank you | 谢谢

重点表达：
thank you - 谢谢
take care - 保重

语法点：
1. 现在进行时：am + doing
2. well 在这里是副词，修饰 doing''';
    final r = AnalysisService.parseImported(raw);
    expect(r.structure.length, 2);
    expect(r.phrases.length, 2);
    expect(r.phrases.map((p) => p.phrase), contains('take care'));
    expect(r.grammar.length, 2);
  });

  test('**加粗** 标题也能识别', () {
    const md = '''**翻译**：这是译文

**意群**：
1. A | 甲

**语法要点**：
- 某要点''';
    final r = AnalysisService.parseImported(md);
    expect(r.translation, '这是译文');
    expect(r.structure.length, 1);
    expect(r.grammar.length, 1);
  });
}
