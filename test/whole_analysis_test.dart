// 全篇语法解析纯函数测试：按句号切分 AI 返回、批量解析、导出提示词。
// 测试先行：先钉死口径，再写实现。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/whole_analysis.dart';

void main() {
  group('导出全篇提示词', () {
    test('带上全部句子与一号一句的行号', () {
      final prompt = buildWholePrompt(['Hello world.', 'Good morning.']);
      expect(prompt, contains('1'));
      expect(prompt, contains('Hello world.'));
      expect(prompt, contains('2'));
      expect(prompt, contains('Good morning.'));
      expect(prompt, contains('translation'));
      expect(prompt, contains('grammar'));
    });

    test('通篇消歧约束在 system 部分，不污染句子列表', () {
      final prompt = buildWholePrompt(['Hello world.', 'Good morning.']);
      final cut = prompt.indexOf('句子如下：');
      expect(cut, greaterThan(0));
      final systemPart = prompt.substring(0, cut);
      final userPart = prompt.substring(cut);
      expect(systemPart, contains('上下文'));
      expect(systemPart, contains('不合并'));
      expect(userPart, isNot(contains('上下文')));
      expect(userPart, contains('1. Hello world.'));
      expect(userPart, contains('2. Good morning.'));
    });

    test('档位约束与通篇消歧约束同在 system，档位仍在最前', () {
      final prompt = buildWholePrompt(['Hello world.'], level: 'gaokao');
      final cut = prompt.indexOf('句子如下：');
      expect(prompt.substring(0, cut), contains('高考'));
      expect(prompt.indexOf('高考'), lessThan(prompt.indexOf('上下文')));
      expect(prompt.substring(0, cut), contains('上下文'));
    });
  });

  group('解析全篇 JSON 数组', () {
    test('标准 JSON 数组按 index 分配到行', () {
      final raw = '''
[
  {"index":1,"translation":"你好世界","grammar":["主谓宾"]},
  {"index":2,"translation":"早上好","structure":["Good / morning"]}
]''';
      final map = parseWholeAnalysis(raw, lineCount: 2);
      expect(map.length, 2);
      expect(map[0]!.translation, '你好世界');
      expect(map[0]!.grammar, ['主谓宾']);
      expect(map[1]!.translation, '早上好');
      expect(map[1]!.structure, ['Good / morning']);
    });

    test('行号键用 line 或 句号 也能识别', () {
      final raw = '''
[
  {"line":3,"translation":"第三句"},
  {"句号":5,"translation":"第五句"}
]''';
      final map = parseWholeAnalysis(raw, lineCount: 6);
      expect(map[2]!.translation, '第三句');
      expect(map[4]!.translation, '第五句');
    });

    test('越界行号被丢弃', () {
      final raw = '[{"index":99,"translation":"越界"}]';
      final map = parseWholeAnalysis(raw, lineCount: 2);
      expect(map.isEmpty, true);
    });
  });

  group('解析【句N】分段文本', () {
    test('按【句N】标题切段，每段走现有单句解析', () {
      final raw = '''
【句1】
翻译：你好
语法：主谓结构

【句2】
翻译：世界
意群：Hello / world''';
      final map = parseWholeAnalysis(raw, lineCount: 2);
      expect(map[0]!.translation, '你好');
      expect(map[0]!.grammar, ['主谓结构']);
      expect(map[1]!.translation, '世界');
      expect(map[1]!.structure, ['Hello / world']);
    });

    test('缺号或乱序不影响已给的句子', () {
      final raw = '''
【句2】
翻译：第二句''';
      final map = parseWholeAnalysis(raw, lineCount: 3);
      expect(map.length, 1);
      expect(map[1]!.translation, '第二句');
    });
  });

  group('容错', () {
    test('空文本返回空映射', () {
      expect(parseWholeAnalysis('   ', lineCount: 3).isEmpty, true);
    });

    test('包着 markdown 代码围栏的 JSON 也能解析', () {
      final raw = '```json\n[{"index":1,"translation":"OK"}]\n```';
      final map = parseWholeAnalysis(raw, lineCount: 1);
      expect(map[0]!.translation, 'OK');
    });
  });
}
