import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ai.dart';
import 'package:engpro/ai_request.dart';

/// v2.9.0：把「AI 汉化重开就丢」「导入完看不到结果」「提示词看不见」
/// 「整篇长 JSON 被截断还静默少回填」四类真机反馈一次性锁死。
/// 护栏一律读源码做内容断言，不测「节点存在」。
void main() {
  String src(String rel) => File(rel).readAsStringSync();

  group('planTranslationOverlay：已落库译文叠加回内存字幕', () {
    List<String> texts(List<String> t) => t;
    SavedTranslation st(String src, String t) => SavedTranslation(src, t);

    test('纯英文行补上已存译文', () {
      expect(
        planTranslationOverlay(
          lineCount: 3,
          existing: [null, '', null],
          texts: texts(['A', 'B', 'C']),
          saved: {0: st('A', '第一句中文'), 2: st('C', '第三句中文')},
        ),
        {0: '第一句中文', 2: '第三句中文'},
      );
    });

    test('双语 SRT 自带中文不被 AI 译文覆盖', () {
      expect(
        planTranslationOverlay(
          lineCount: 2,
          existing: ['原字幕中文', null],
          texts: texts(['A', 'B']),
          saved: {0: st('A', 'AI 译文'), 1: st('B', '第二句')},
        ),
        {1: '第二句'},
      );
    });

    test('换过字幕：英文原句对不上就不叠加，绝不串句', () {
      expect(
        planTranslationOverlay(
          lineCount: 2,
          existing: [null, null],
          texts: texts(['新字幕第一句', '新字幕第二句']),
          saved: {0: st('旧字幕第一句', '旧译文'), 1: st('新字幕第二句', '仍有效')},
        ),
        {1: '仍有效'},
      );
    });

    test('旧备份没有 source_text 时按行号兼容', () {
      expect(
        planTranslationOverlay(
          lineCount: 1,
          existing: [null],
          texts: texts(['A']),
          saved: {0: st('', '旧译文')},
        ),
        {0: '旧译文'},
      );
    });

    test('越界行号与空译文不进计划', () {
      expect(
        planTranslationOverlay(
          lineCount: 2,
          existing: [null, null],
          texts: texts(['A', 'B']),
          saved: {
            -1: st('A', '负号'),
            2: st('B', '越界'),
            3: st('B', '更远'),
            0: st('A', '  '),
            1: st('B', ' 正常 '),
          },
        ),
        {1: '正常'},
      );
    });

    test('existing 比 lineCount 短时按 existing 长度收敛', () {
      expect(
        planTranslationOverlay(
          lineCount: 10,
          existing: [null],
          texts: texts(['A']),
          saved: {0: st('A', '第一句'), 5: st('A', '越界')},
        ),
        {0: '第一句'},
      );
    });

    test('没有已存译文返回空计划，不改任何行', () {
      expect(
        planTranslationOverlay(
            lineCount: 3, existing: [null, null, null], texts: texts(['A', 'B', 'C']), saved: {}),
        isEmpty,
      );
    });
  });

  group('planOnDeviceTranslations：端侧译文只作备用', () {
    test('只补还没有中文的行，已有译文不覆盖', () {
      expect(
        planOnDeviceTranslations(
          translated: ['端侧第一句', '端侧第二句', '端侧第三句'],
          existing: [null, '豆包译文', ''],
        ),
        {0: '端侧第一句', 2: '端侧第三句'},
      );
    });

    test('端侧空输出与越界行都不写入', () {
      expect(
        planOnDeviceTranslations(
          translated: ['', '端侧第二句', '越界'],
          existing: [null, null],
        ),
        {1: '端侧第二句'},
      );
    });

    test('双语 SRT 自带中文也算已有译文', () {
      expect(
        planOnDeviceTranslations(
          translated: ['端侧译文'],
          existing: ['原字幕中文'],
        ),
        isEmpty,
      );
    });

    test('端侧翻译入口真的接上护栏，不直接 upsert 全部结果', () {
      final s = src('lib/screens/player_screen.dart');
      final start = s.indexOf('Future<void> _translateOnDevice()');
      final end = s.indexOf('/// 全篇词汇表');
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      expect(s.substring(start, end), contains('planOnDeviceTranslations'));
    });
  });

  group('在线整篇请求参数', () {
    test('整篇超时随句数放宽但封顶，下限不低于单句的 45 秒', () {
      expect(wholeTimeoutSeconds(1), 48);
      expect(wholeTimeoutSeconds(30), 135);
      expect(wholeTimeoutSeconds(500), 180);
      expect(wholeTimeoutSeconds(0), 45);
      // 单句 explain 不传 timeoutSeconds，仍走 _chat 默认 45 秒
      expect(src('lib/ai.dart'), contains('int timeoutSeconds = 45'));
    });

    test('输出上限随句数增长且封顶', () {
      expect(wholeMaxTokens(1), 2048);
      expect(wholeMaxTokens(30), 7800);
      expect(wholeMaxTokens(500), 16384);
    });

    test('回填不足才提示，全篇回填不提示', () {
      expect(completionHint(18, 30), contains('18/30'));
      expect(completionHint(30, 30), isNull);
      expect(completionHint(0, 0), isNull);
    });
  });

  group('提示词常量可查看', () {
    test('单句 system 提示词含四字段与纯 JSON 约束', () {
      final p = AiService.explainSystemPrompt;
      expect(p, contains('translation'));
      expect(p, contains('structure'));
      expect(p, contains('phrases'));
      expect(p, contains('grammar'));
      expect(p, contains('JSON'));
      expect(p, contains('不要 markdown 代码块'));
    });

    test('语法清单覆盖长难句/动名词/不定式/从句/虚拟/特殊句式且不硬凑', () {
      final c = AiService.grammarChecklist;
      for (final k in ['长难句', '主干', '动名词', '不定式', '现在分词', '过去分词',
          '从句', '时态', '语态', '虚拟', '情态', '倒装', '强调', '省略', '比较']) {
        expect(c, contains(k), reason: '清单缺 $k');
      }
      expect(c, contains('不要硬凑'));
      // 清单写进基础提示词，两处同源
      expect(AiService.explainSystemPrompt, contains(c));
    });

    test('深度口径：五种基本句型每条必写含简单句，另列词根词缀与格林法则护栏', () {
      final c = AiService.grammarChecklist;
      // 五种基本句型全在，且明确「简单句也要写」——取消旧的「简单句可不写主干」宽松口径
      for (final k in ['主谓', '主谓宾', '主系表', '主谓双宾', '主谓宾补']) {
        expect(c, contains(k), reason: '清单缺基本句型 $k');
      }
      expect(c, contains('简单句也要'), reason: '未要求简单句也写主干');
      // 词根词缀 + 格林法则两项深度拓展
      expect(c, contains('词根'), reason: '缺词根');
      expect(c, contains('词缀'), reason: '缺词缀');
      expect(c, contains('格林法则'), reason: '缺格林法则');
      // 护栏：不许生造词源，且保留「有把握才写、不硬凑」的深度层语义
      expect(c, contains('生造'), reason: '缺禁生造护栏');
      expect(c, contains('有把握'), reason: '缺有把握才写护栏');
    });

    test('豆包复制模板与在线解析共用同一份语法清单常量', () {
      final s = src('lib/screens/player_screen.dart');
      expect(s, contains('AiService.grammarChecklist'));
      expect(s, contains(r'${AiService.grammarChecklist}'));
    });
  });

  group('源码护栏：译文持久化真的接上各入口', () {
    test('db 升到 version 6 且建 sub_translations 表', () {
      final s = src('lib/db.dart');
      expect(s, contains('version: 6'));
      expect(s, contains('CREATE TABLE sub_translations'));
      expect(s, contains("if (from < 5)"));
      expect(s, contains("if (from < 6)"));
      expect(s, contains('saveTranslationBatch'));
      expect(s, contains('listTranslations'));
    });

    test('删除资料级联清理译文；备份与恢复都带上译文', () {
      final s = src('lib/db.dart');
      expect(s, contains("'sub_translations'"));
      expect(s, contains('subTranslations: await d.query'));
      expect(s, contains("'saved_sentences', 'analyses', 'sub_translations'"));
      expect(s, contains("'version': 4"));
    });

    test('播放器加载字幕后叠加已存译文，三条 AI 路径都写库', () {
      final s = src('lib/screens/player_screen.dart');
      expect(s, contains('planTranslationOverlay'));
      expect(s, contains('listTranslations('));
      expect(s, contains('saveTranslationBatch('));
      // 三处写库：全篇解析 / 端侧翻译 / 单句句解，统一收口到一个私有方法
      expect(s, contains('saveTranslationBatch('));
      expect('_persistTranslations('.allMatches(s).length, greaterThanOrEqualTo(3));
    });

    test('弹窗有已存结果时直接停在结果页签', () {
      final s = src('lib/screens/player_screen.dart');
      expect(s, contains('initialIndex:'));
      expect(s, contains('? 2 : 0'));
      expect(s, contains('widget.savedPayload'));
    });
  });

  group('源码护栏：提示词可见 / 解析一览 / 在线加固', () {
    test('全篇解析面板在线页签可查看提示词', () {
      final s = src('lib/widgets/whole_analysis_sheet.dart');
      expect(s, contains('查看提示词'));
      expect(s, contains('Clipboard'));
    });

    test('单句句解在线页签可查看提示词', () {
      final s = src('lib/screens/player_screen.dart');
      expect(s, contains('AiService.explainSystemPrompt'));
    });

    test('控制条有解析一览入口且面板读整份 analyses', () {
      expect(src('lib/screens/player_screen.dart'), contains('解析一览'));
      final o = src('lib/widgets/whole_analysis_overview_sheet.dart');
      expect(o, contains('listAnalyses('));
      expect(o, contains('已解析'));
    });

    test('在线请求带输出上限与可变超时，且回填不足给提示', () {
      final a = src('lib/ai.dart');
      expect(a, contains('max_tokens'));
      expect(a, contains('timeoutSeconds'));
      final p = src('lib/screens/player_screen.dart');
      expect(p, contains('wholeTimeoutSeconds('));
      expect(p, contains('wholeMaxTokens('));
      expect(p, contains('completionHint('));
    });
  });
}
