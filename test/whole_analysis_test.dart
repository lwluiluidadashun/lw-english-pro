// 全篇语法解析纯函数测试：按句号切分 AI 返回、批量解析、导出提示词。
// 测试先行：先钉死口径，再写实现。
library;

import 'dart:convert';
import 'dart:io';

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

    test('语法清单进 system 段，关键词齐全且不污染句子列表', () {
      final prompt = buildWholePrompt(['Hello world.', 'Good morning.']);
      final cut = prompt.indexOf('句子如下：');
      final systemPart = prompt.substring(0, cut);
      final userPart = prompt.substring(cut);
      for (final k in ['长难句', '动名词', '不定式', '现在分词', '过去分词',
          '从句', '时态', '虚拟', '倒装', '不要硬凑']) {
        expect(systemPart, contains(k), reason: 'system 缺 $k');
      }
      // 深度口径同样进 system 段，不污染 user 句子列表
      for (final k in ['主谓宾', '主系表', '词根', '格林法则']) {
        expect(systemPart, contains(k), reason: 'system 缺深度项 $k');
      }
      expect(userPart, isNot(contains('长难句')));
      expect(userPart, isNot(contains('格林法则')));
      expect(userPart, contains('1. Hello world.'));
    });

    test('默认档不出现档位词（零回归）', () {
      final prompt = buildWholePrompt(['Hello world.']);
      expect(prompt, isNot(contains('高考')));
      expect(prompt, isNot(contains('四级')));
    });

    test('默认版（链路A）仍要求只返回JSON数组，不含文件生成指令', () {
      final prompt = buildWholePrompt(['Hello world.', 'Good morning.']);
      expect(prompt, contains('只返回 JSON 数组，不要其他文字'));
      expect(prompt, isNot(contains('可下载')));
      expect(prompt, isNot(contains('.json')));
    });

    test('豆包版（链路B）要求生成可下载JSON文件+生成前自检，且去掉只返回那句', () {
      final prompt = buildWholePrompt(['Hello world.', 'Good morning.'], forDoubao: true);
      expect(prompt, contains('可下载'));
      expect(prompt, contains('.json'));
      expect(prompt, contains('生成前自检'));
      expect(prompt, contains('index'));
      expect(prompt, contains('连续'));
      expect(prompt, isNot(contains('只返回 JSON 数组，不要其他文字')));
    });

    test('豆包版仍保留句子锚点与行号列表、四块schema、清单（内容不回归）', () {
      final prompt = buildWholePrompt(['Hello world.', 'Good morning.'], forDoubao: true);
      final cut = prompt.indexOf('句子如下：');
      expect(cut, greaterThan(0));
      final systemPart = prompt.substring(0, cut);
      final userPart = prompt.substring(cut);
      // 文件指令与自检在 system 段，不污染 user 句子列表
      expect(systemPart, contains('可下载'));
      expect(systemPart, contains('生成前自检'));
      expect(userPart, isNot(contains('可下载')));
      expect(userPart, contains('1. Hello world.'));
      expect(userPart, contains('2. Good morning.'));
      // 四块 schema 与语法清单不丢
      for (final k in ['translation', 'structure', 'phrases', 'grammar', '长难句', '不定式']) {
        expect(systemPart, contains(k), reason: '豆包版 system 缺 $k');
      }
    });

    test('豆包版默认档同样不出现档位词（零回归）', () {
      final prompt = buildWholePrompt(['Hello world.'], forDoubao: true);
      expect(prompt, isNot(contains('高考')));
      expect(prompt, isNot(contains('四级')));
    });

    test('词根词缀可选规则：仅链路B含，链路A零回归', () {
      final a = buildWholePrompt(['Hello world.']);
      final b = buildWholePrompt(['Hello world.'], forDoubao: true);
      // 链路 A 不含任何"词汇："格式指令
      expect(a, isNot(contains('词汇：')));
      expect(a, isNot(contains('organized')));
      // 链路 B 含主动筛选 + 词汇：格式 + 优先词举例
      expect(b, contains('词汇：'));
      expect(b, contains('organized'));
      expect(b, contains('immediately'));
      expect(b, contains('subscribe'));
      expect(b, contains('routine'));
      expect(b, contains('有把握'));
      expect(b, contains('不硬凑'));
    });

    test('词根词缀规则在 system 段、不污染 user 句子列表', () {
      final b = buildWholePrompt(['Hello world.'], forDoubao: true);
      final cut = b.indexOf('句子如下：');
      final systemPart = b.substring(0, cut);
      final userPart = b.substring(cut);
      expect(systemPart, contains('词汇：'));
      expect(userPart, isNot(contains('词汇：')));
    });

    test('词根词缀规则不改schema/不新增字段/不影响五字段校验', () {
      // 规则只在 grammar 数组内追加"词汇："字符串，schema 仍五字段
      final schemaKeys = ['index', 'translation', 'structure', 'phrases', 'grammar'];
      final b = buildWholePrompt(['Hello world.'], forDoubao: true);
      for (final k in schemaKeys) {
        expect(b, contains(k), reason: '链路B schema 缺 $k');
      }
      // 校验器对 grammar 里多一条 "词汇：..." 不报错（五字段齐即通过）
      final raw = '[{"index":1,"translation":"你好","structure":["意群"],'
          '"phrases":[{"phrase":"p","meaning":"m"}],'
          '"grammar":["主谓宾","词汇：organ- 器官"]}]';
      final check = validateWholeImport(raw, lineCount: 1);
      expect(check.ok, isTrue, reason: 'grammar 内多一条词汇：不应触发校验失败');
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

  group('导入前校验（validateWholeImport）', () {
    // 构造一条完整结果，便于逐项破坏字段做负值测试
    Map<String, dynamic> one(int i) => {
          'index': i,
          'translation': '译文$i',
          'structure': ['意群$i'],
          'phrases': [
            {'phrase': 'p$i', 'meaning': '释义$i'}
          ],
          'grammar': ['要点$i'],
        };

    test('N 条连续、五字段齐全 → ok', () {
      final raw = jsonEncode([one(1), one(2)]);
      final v = validateWholeImport(raw, lineCount: 2);
      expect(v.ok, isTrue, reason: v.message);
      expect(v.missing, isEmpty);
      expect(v.duplicate, isEmpty);
      expect(v.invalid, isEmpty);
      expect(v.count, 2);
    });

    test('条数少于字幕行数 → 不通过并指出缺哪条', () {
      final raw = jsonEncode([one(1)]); // 缺第 2 条
      final v = validateWholeImport(raw, lineCount: 2);
      expect(v.ok, isFalse);
      expect(v.missing, contains(2));
      expect(v.message, contains('缺'));
    });

    test('index 跳号 → 不通过并指出缺口', () {
      final raw = jsonEncode([one(1), one(3)]); // 缺第 2 条
      final v = validateWholeImport(raw, lineCount: 3);
      expect(v.ok, isFalse);
      expect(v.missing, contains(2));
    });

    test('index 重复 → 不通过并列出重复号（拒绝覆盖）', () {
      final raw = jsonEncode([one(1), one(1), one(2)]);
      final v = validateWholeImport(raw, lineCount: 2);
      expect(v.ok, isFalse);
      expect(v.duplicate, contains(1));
    });

    test('index 越界 → 不通过并列出', () {
      final raw = jsonEncode([one(1), one(99)]);
      final v = validateWholeImport(raw, lineCount: 2);
      expect(v.ok, isFalse);
      expect(v.invalid, isNotEmpty);
    });

    test('五字段缺失（如 grammar 缺键）→ 不通过并指出条号', () {
      final m = one(1);
      m.remove('grammar');
      final v = validateWholeImport(jsonEncode([m]), lineCount: 1);
      expect(v.ok, isFalse);
      expect(v.invalid, anyOf(contains(1), isNotEmpty));
      expect(v.message, contains('字段'));
    });

    test('phrases 结构非法（多出未知键）→ 不通过', () {
      final m = one(1);
      m['phrases'] = [
        {'phrase': 'p', 'meaning': 'm', 'extra': '不该有'}
      ];
      final v = validateWholeImport(jsonEncode([m]), lineCount: 1);
      expect(v.ok, isFalse);
      expect(v.invalid, contains(1));
    });

    test('phrases 用中文键 word 也判非法（契约只认 phrase/meaning）', () {
      final m = one(1);
      m['phrases'] = [
        {'word': 'p', 'meaning': 'm'}
      ];
      final v = validateWholeImport(jsonEncode([m]), lineCount: 1);
      expect(v.ok, isFalse);
    });

    test('空数组字段（不硬凑）→ 通过，不算缺字段', () {
      final m = one(1);
      m['grammar'] = [];
      m['phrases'] = [];
      m['structure'] = [];
      final v = validateWholeImport(jsonEncode([m]), lineCount: 1);
      expect(v.ok, isTrue, reason: v.message);
    });

    test('markdown 围栏 JSON 也能被校验', () {
      final raw = '```json\n${jsonEncode([one(1)])}\n```';
      final v = validateWholeImport(raw, lineCount: 1);
      expect(v.ok, isTrue, reason: v.message);
    });

    test('分段文本格式不做字段校验，只报需人工核对', () {
      final raw = '【句1】\n翻译：你好\n语法：主谓';
      final v = validateWholeImport(raw, lineCount: 1);
      // 分段文本由 parseWholeAnalysis 兜底，校验器不误杀，但标记非标准契约
      expect(v.missing, isEmpty);
      expect(v.duplicate, isEmpty);
    });

    test('坏 JSON → 不通过且不抛异常', () {
      final v = validateWholeImport('[{"index":1', lineCount: 1);
      expect(v.ok, isFalse);
      expect(v.message, isNotEmpty);
    });
  });

  group('导入校验接线护栏（源码层）', () {
    test('整篇导入调用方在解析前调 validateWholeImport 且不通过即拒收', () {
      final src = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(src, contains('validateWholeImport(raw, lineCount: lines.length)'));
      expect(src, contains('if (!check.ok)'));
      expect(src, contains('导入校验未通过'));
      // 必须在 parseWholeAnalysis 之前调用，否则校验失去意义
      expect(src.indexOf('validateWholeImport(raw'),
          lessThan(src.indexOf('map = parseWholeAnalysis(raw')));
    });
  });
}
