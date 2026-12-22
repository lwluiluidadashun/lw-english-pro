// 端侧语法解析「模型解析没有豆包的好」修补护栏：
// ①提示词不许带示例值 ②示例复读必须拒收、不入库 ③端侧不覆盖已有在线/导入结果
// ④端侧能产 phrases ⑤UI 如实标注兜底定位。先红后绿。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ondevice_llm.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('提示词不再把示例值递给 0.5B 模型', () {
    test('主提示词无示例占位值，但交代了 phrases 字段与真实英文', () {
      final p = buildGrammarPrompt('And no matter what you want to do with your life', '不管你这辈子想做什么');
      expect(p, contains('JSON'));
      expect(p, contains('And no matter what you want to do with your life'));
      expect(p, contains('phrases'));
      expect(p.contains('不得使用示例文字') || p.contains('不要复述提示词'), isTrue);
      for (final bad in ['意群1', '意群2', '语法要点1', '语法要点2', '"中文翻译"']) {
        expect(p.contains(bad), false, reason: '提示词又带示例值：$bad');
      }
    });

    test('重试提示词更短、仍不带示例值', () {
      final p = buildGrammarRetryPrompt('He needs it.');
      expect(p, contains('He needs it.'));
      expect(p.contains('意群1'), false);
      expect(p.contains('语法要点1'), false);
    });
  });

  group('示例复读 / 模板文本拒收', () {
    test('截图里那类占位符结果被判无效', () {
      const g = LlmGrammar(
        structure: ['语群1', '语群2'],
        grammar: ['语法要点1', '语法要点2'],
        translation: '这句话的中文翻译是：无论你想做什么…',
      );
      expect(isPlaceholderGrammar(g), true);
      expect(isPromptEchoText('语法要点2'), true);
      expect(isPromptEchoText('这句话的中文翻译是：无论你想做什么'), true);
    });

    test('真实解析结果不被误杀', () {
      const g = LlmGrammar(
        structure: ['And no matter what you want to do with your life', 'I guarantee'],
        grammar: ['no matter what 引导让步状语从句', 'that 引导宾语从句'],
        translation: '不管你这辈子想做什么，我敢保证，你都需要教育才能做到。',
        phrases: [LlmPhrase('no matter what', '无论什么')],
      );
      expect(isPlaceholderGrammar(g), false);
    });

    test('全空结果也算无效，不许入库', () {
      expect(isPlaceholderGrammar(const LlmGrammar()), true);
    });

    test('parseLlmGrammar 能接 phrases，旧字段行为不变', () {
      final r = parseLlmGrammar('{"structure":["He / needs it"],"grammar":["主谓宾"],'
          '"translation":"他需要它","phrases":[{"phrase":"need","meaning":"需要"}]}');
      expect(r.structure, ['He / needs it']);
      expect(r.grammar, ['主谓宾']);
      expect(r.translation, '他需要它');
      expect(r.phrases.length, 1);
      expect(r.phrases.first.phrase, 'need');
      expect(r.phrases.first.meaning, '需要');
    });
  });

  group('覆盖保护：端侧不覆盖已有在线/导入结果', () {
    test('已有 online/import/whole 的行不写，已有 ondevice 或无结果的行可写', () {
      final out = planOnDeviceOverwrite(
        {0, 1, 2, 3, 4},
        {0: 'online', 1: 'import', 2: 'whole', 3: 'ondevice'},
      );
      expect(out, {3, 4});
    });

    test('空来源映射全放行；空候选返回空集', () {
      expect(planOnDeviceOverwrite({0, 1}, {}), {0, 1});
      expect(planOnDeviceOverwrite(<int>{}, {0: 'online'}), isEmpty);
    });
  });

  group('源码护栏：链路真接上，UI 如实', () {
    test('service 用低温度、拒收与重试', () {
      final s = _read('lib/ondevice_llm_service.dart');
      expect(s, contains('temp: 0.15'));
      expect(s, contains('isPlaceholderGrammar('));
      expect(s, contains('buildGrammarRetryPrompt('));
      expect(s, contains('skipped'));
    });

    test('页面先查来源再决定可写行', () {
      final s = _read('lib/screens/player_screen.dart');
      expect(s, contains('listAnalysisSources('));
      expect(s, contains('planOnDeviceOverwrite('));
      final db = _read('lib/db.dart');
      expect(db, contains('listAnalysisSources('));
    });

    test('端侧页文案写明兜底定位与质量差距，不夸大', () {
      final s = _read('lib/widgets/whole_analysis_sheet.dart');
      expect(s, contains('兜底'));
      expect(s, contains('不如'));
      expect(s.contains('不会被覆盖') || s.contains('不覆盖'), isTrue);
    });
  });
}
