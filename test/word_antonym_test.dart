import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/online_dict.dart';
import 'package:engpro/word_family.dart';

void main() {
  group('Free Dictionary 反义词解析（v2.33.0 新增）', () {
    test('从 meanings[i].antonyms 取反义词（对象形态）', () {
      final data = [
        {
          'word': 'good',
          'meanings': [
            {
              'partOfSpeech': 'adjective',
              'antonyms': [
                {'word': 'bad'},
                {'word': 'evil'},
              ],
              'synonyms': [
                {'word': 'fine'},
              ],
              'definitions': <Object>[],
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.status, OnlineDictStatus.ok);
      expect(r.antonyms, containsAll(<String>['bad', 'evil']));
      expect(r.synonyms, contains('fine'));
    });

    test('兼容纯字符串形态的 antonyms（实测该 API 两种形态都出现）', () {
      final data = [
        {
          'word': 'cold',
          'meanings': [
            {
              'partOfSpeech': 'adjective',
              'antonyms': ['hot', 'warm'],
              'definitions': <Object>[],
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.antonyms, containsAll(<String>['hot', 'warm']));
    });

    test('同一词多义项的反义词会去重（bad 重复出现只留一次）', () {
      final data = [
        {
          'word': 'good',
          'meanings': [
            {
              'partOfSpeech': 'adjective',
              'antonyms': [
                {'word': 'bad'},
                {'word': 'evil'},
              ],
              'definitions': <Object>[],
            },
            {
              'partOfSpeech': 'noun',
              'antonyms': [
                {'word': 'bad'},
              ],
              'definitions': <Object>[],
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.antonyms.where((w) => w == 'bad').length, 1);
    });

    test('反义词与反义自身的同形词不互相污染（good 的反义 bad 不进同义组）', () {
      final data = [
        {
          'word': 'good',
          'meanings': [
            {
              'partOfSpeech': 'adjective',
              'antonyms': [
                {'word': 'bad'},
              ],
              'synonyms': [
                {'word': 'fine'},
                {'word': 'bad'},
              ],
              'definitions': <Object>[],
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      // 两个列表各自独立，是否交叉由词族分区的跨组去重处理
      expect(r.antonyms, contains('bad'));
      expect(r.synonyms, contains('bad'));
    });

    test('没有 antonyms 字段时返回空列表，不报错', () {
      final data = [
        {
          'word': 'bank',
          'meanings': [
            {
              'partOfSpeech': 'noun',
              'synonyms': [
                {'word': 'money'},
              ],
              'definitions': <Object>[],
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.antonyms, isEmpty);
      expect(r.synonyms, contains('money'));
    });

    test('只有反义词没有例句/同义词时，状态仍为 ok（反义词也算有效数据）', () {
      final data = [
        {
          'word': 'good',
          'meanings': [
            {
              'partOfSpeech': 'adjective',
              'antonyms': [
                {'word': 'bad'},
              ],
              'definitions': <Object>[],
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.status, OnlineDictStatus.ok);
      expect(r.hasData, isTrue);
    });
  });

  group('词族分区新增反义词组（v2.33.0）', () {
    test('反义词组排在同义词之后、同根词之前', () {
      final groups = buildWordFamily(
        synonyms: ['excellent'],
        antonyms: ['bad'],
        sameRoot: ['goodness'],
        phrases: ['good news'],
      );
      expect(groups.map((g) => g.label).toList(),
          ['同义词', '反义词', '同根词', '常用搭配']);
      expect(groups[1].words, ['bad']);
    });

    test('反义词为空时该组自动剔除（不显示空标题）', () {
      final groups = buildWordFamily(
        synonyms: ['excellent'],
        sameRoot: ['goodness'],
      );
      expect(groups.map((g) => g.label).toList(), ['同义词', '同根词']);
    });

    test('跨组去重：同义词优先，反义词里的同形词被剔除', () {
      final groups = buildWordFamily(
        synonyms: ['Great', 'excellent'],
        antonyms: ['great', 'bad'],
        sameRoot: ['goodness'],
      );
      expect(groups[0].words, ['Great', 'excellent']);
      // 'great' 已被同义词组占用，反义词组不应再出现
      expect(groups[1].words, ['bad']);
    });

    test('反义词组自身也去重且限幅', () {
      final groups = buildWordFamily(
        antonyms: ['bad', 'Bad', 'evil', 'poor', 'nasty', 'mean', 'awful', 'lousy', 'poor', 'wicked'],
        maxPerGroup: 3,
      );
      expect(groups.length, 1);
      expect(groups[0].words.length, 3);
      expect(groups[0].words.first, 'bad');
      expect(groups[0].words.where((w) => w.toLowerCase() == 'bad').length, 1);
    });

    test('全部为空 → 空列表（词族区不显示）', () {
      expect(buildWordFamily(), isEmpty);
    });
  });

  group('UI 接线护栏（testWidgets=0，只断言接线）', () {
    final sheet = File('lib/widgets/word_sheet.dart').readAsStringSync();
    final dict = File('lib/online_dict.dart').readAsStringSync();

    test('OnlineDictResult 有 antonyms 字段', () {
      expect(dict, contains('final List<String> antonyms;'));
    });

    test('词条弹窗把在线反义词喂给词族分区', () {
      // v2.41.0：反义词先按词频降序排序成 onlineAntonyms，再喂给词族分区。
      // 护栏钉「接线链路」不钉字面量写法：数据源必须仍是 _online?.antonyms，
      // 且必须作为 antonyms 参数传进 buildWordFamily。
      expect(sheet, contains('_online?.antonyms'));
      expect(sheet, contains('antonyms: onlineAntonyms'));
    });

    test('v2.41.0：反义词组按词频降序后才限量取前 N（口径与语义图一致）', () {
      // 排序必须在「限量取前 8」之前发生，否则 good 排不进弹窗，
      // 而语义图里却看得到 ⇒ 同一屏两套口径。
      final sortIdx = sheet.indexOf('onlineAntonyms');
      final familyIdx = sheet.indexOf('buildWordFamily(');
      expect(sortIdx, greaterThan(-1), reason: '必须存在词频排序步骤');
      expect(familyIdx, greaterThan(sortIdx),
          reason: '排序必须在 buildWordFamily 之前（限量取前 8 之前）');
      expect(sheet, contains('DictService.frequencyRank'));
    });

    test('词族分区渲染反义词组', () {
      expect(sheet, contains('反义词'));
    });

    test('反义来源在界面上如实标注（在线词典 / 维基词典 CC BY-SA）', () {
      expect(sheet.contains('维基') || sheet.contains('Wiktionary') || sheet.contains('CC BY'),
          isTrue,
          reason: '反义词来自 Wiktionary（CC BY-SA 4.0），界面须标注来源');
    });

    test('有道命中时仍要补拉 Free Dictionary 取反义词（否则反义整个拿不到）', () {
      // 有道只给近义词/例句、不给反义词；若有道命中就直接 return，
      // Free Dictionary 永远不会被调用 ⇒ 反义词永远为空。
      expect(dict, contains('primary.antonyms.isEmpty'));
      expect(dict, contains('antonyms: extra.antonyms'));
    });

    test('Free Dictionary 的词条元素形态兼容（字符串 or 对象）', () {
      expect(dict, contains('static String _wordOf(dynamic item)'));
      // 旧的 `'$s'.trim()` 只对字符串正确，遇对象会产出 {word: hot} 脏串。
      // ⚠ 只查代码行、跳过注释——注释里为了说明问题会引用这个模式（12-21 同款坑）。
      final codeLines = dict
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//') && !l.trimLeft().startsWith('///'))
          .join('\n');
      expect(codeLines.contains("'\$s'.trim()"), isFalse);
    });
  });
}
