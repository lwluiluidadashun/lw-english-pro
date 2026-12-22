// 端侧 LLM 纯函数测试：翻译/语法提示词、GGUF 输出清洗、批量结果解析、下载源。
// 测试先行：先钉死口径，再写实现。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ondevice_llm.dart';

void main() {
  group('模型登记', () {
    test('两个 GGUF 模型都有 URL 与实测字节数', () {
      for (final key in [kLlmTranslateModel, kLlmGrammarModel]) {
        expect(llmModelUrl(key), startsWith('https://hf-mirror.com/'));
        expect(llmModelBytes(key) > 0, true);
      }
    });
    test('未知模型字节数为 0', () {
      expect(llmModelBytes('nope'), 0);
    });
  });

  group('翻译提示词与输出清洗', () {
    test('翻译提示词要求只输出中文译文', () {
      final p = buildTranslatePrompt('He desperately needs national press.');
      expect(p, contains('中文'));
      expect(p, contains('He desperately needs national press.'));
    });

    test('清洗输出：去掉 stripping 标签、引号、前后空白与多余前缀', () {
      expect(cleanLlmOutput(' <|im_start|>assistant\n他急需国家媒体。<|im_end|>'), '他急需国家媒体。');
      expect(cleanLlmOutput('"早上好"'), '早上好');
      expect(cleanLlmOutput(' 译文：你好  '), '你好');
    });

    test('多行输出只取第一行非空', () {
      expect(cleanLlmOutput('\n\n你好世界\n这是一句解释'), '你好世界');
    });
  });

  group('语法提示词与输出解析', () {
    test('语法提示词要求 JSON', () {
      final p = buildGrammarPrompt('He needs it.', '他需要它。');
      expect(p, contains('JSON'));
      expect(p, contains('He needs it.'));
      expect(p, contains('他需要它。'));
    });

    test('从 JSON 输出里抽语法要点与意群', () {
      final raw = '{"structure":["He / needs it"],"grammar":["主谓宾"],"translation":"他需要它"}';
      final r = parseLlmGrammar(raw);
      expect(r.structure, ['He / needs it']);
      expect(r.grammar, ['主谓宾']);
      expect(r.translation, '他需要它');
    });

    test('代码围栏包裹的 JSON 也能解析', () {
      final raw = '```json\n{"grammar":["虚拟语气"]}\n```';
      expect(parseLlmGrammar(raw).grammar, ['虚拟语气']);
    });

    test('非 JSON 输出整段当语法说明', () {
      final r = parseLlmGrammar('这里是语法说明文本');
      expect(r.grammar, ['这里是语法说明文本']);
    });
  });

  group('任务类型', () {
    test('translate 与 grammar 任务标签不同', () {
      expect(llmTaskLabel(LlmTask.translate).isNotEmpty, true);
      expect(llmTaskLabel(LlmTask.grammar).isNotEmpty, true);
      expect(llmTaskLabel(LlmTask.translate), isNot(llmTaskLabel(LlmTask.grammar)));
    });
  });
}
