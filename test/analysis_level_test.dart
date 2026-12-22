// 语法分析目标档位：纯函数内容断言（测试先行）。
// 钉死三条口径：默认档零回归、档位只改深度不改 schema、未知值回落默认。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ai.dart';
import 'package:engpro/analysis_level.dart';
import 'package:engpro/whole_analysis.dart';

void main() {
  group('档位表', () {
    test('四档、id 唯一、默认档存在且指令为空', () {
      expect(kAnalysisLevels.length, 4);
      expect(kAnalysisLevels.map((e) => e.id).toSet().length, 4);
      expect(isValidAnalysisLevel(kDefaultAnalysisLevel), isTrue);
      expect(analysisLevelInstruction(kDefaultAnalysisLevel), '');
    });

    test('未知/空档位回落默认，不抛异常', () {
      expect(isValidAnalysisLevel('not-exist'), isFalse);
      expect(analysisLevelInstruction('not-exist'), '');
      expect(analysisLevelInstruction(null), '');
      expect(analysisLevelLabel('not-exist'), '通用精读');
      expect(analysisLevelLabel('gaokao'), '高中 / 高考');
    });

    test('各档指令带对应水平关键词', () {
      expect(analysisLevelInstruction('middle'), contains('中学生'));
      expect(analysisLevelInstruction('gaokao'), contains('高考'));
      expect(analysisLevelInstruction('cet4'), contains('CET-4'));
    });
  });

  group('拼接护栏', () {
    test('默认档原样返回，保证覆盖安装零回归', () {
      expect(withAnalysisLevel('ABC', 'general'), 'ABC');
      expect(withAnalysisLevel('ABC', 'not-exist'), 'ABC');
    });

    test('约束在最前，不破坏「句子如下：」的切分点', () {
      final p = withAnalysisLevel('请逐句分析。\n句子如下：\n1. Hello.', 'cet4');
      expect(p.startsWith('讲解面向大学英语四级考生'), isTrue);
      expect(p.indexOf('句子如下：'), greaterThan(p.indexOf('CET-4')));
      expect(p.substring(p.indexOf('句子如下：')), contains('1. Hello.'));
    });
  });

  group('接入三套提示词', () {
    test('全篇提示词带档位且仍保留 schema 与行号', () {
      const base = 'Hello world.';
      final p = buildWholePrompt([base], level: 'gaokao');
      expect(p, contains('高考'));
      expect(p, contains('句子如下：'));
      expect(p, contains(base));
      expect(p, contains('translation'));
      expect(p, contains('grammar'));
      expect(buildWholePrompt([base]), isNot(contains('高考')));
    });

    test('单句 system 提示词带档位且四块字段名不变', () {
      final p = AiService.explainSystemPromptFor('cet4');
      expect(p, contains('CET-4'));
      for (final k in ['translation', 'structure', 'phrases', 'grammar']) {
        expect(p, contains(k));
      }
      expect(AiService.explainSystemPromptFor('general'), AiService.explainSystemPrompt);
      expect(AiService.explainSystemPromptFor('not-exist'), AiService.explainSystemPrompt);
    });
  });
}
