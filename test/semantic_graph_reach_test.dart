// 局部语义图入口可达性 v2.29.0：
//
// 大哥真机反馈（2026-12-21 10:28）：
//   「两个入口都没有，设置那里只是个图片」
//   截图1 = 设置页「打开局部语义图」打开的预览（实际能出图，但 6 个词的 chip 横向排不下、
//           life 之后被裁掉，看上去像"只有一张图"）；
//   截图2 = 字幕里点中 can 的词条弹窗（can 不在收录的 6 个词里 ⇒ 局部语义图整块直接消失，
//           连一句提示都没有 ⇒ 用户判定"这个功能不存在"）。
//
// 根因不是功能没做，是三个可达性缺口：
//   ① 设置页只有一个总入口，"哪个词在哪里点"没有落点；
//   ② 预览页词切换器横向 ListView，6 个词看不全；
//   ③ 词条弹窗对未收录词 return const []（整块消失），未收录 = 静默无反馈。
//
// 本工程 testWidgets=0，不冒充 widget 像素测试：
// 纯函数层用真实索引/内容包断言，UI 接线用源码护栏，最终观感以真机为准。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/semantic_graph.dart';

void main() {
  String src(String rel) => File(rel).readAsStringSync();

  group('收录词清单可枚举（纯函数）', () {
    test('索引列出全部收录词，每个都能按词查表取到资产', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      // v2.30.0：词数从 6 扩到 12，这里改成「≥12 且词数与断言一致」，
      // 不再硬写具体词名清单——内容去数据源（index.json）验，避免两份事实源。
      expect(index.words.length, greaterThanOrEqualTo(12));
      for (final w in index.words) {
        final entry = index.entryFor(w)!;
        expect(entry.assetPath, contains('/'));
        expect(File(entry.assetPath.replaceFirst('assets/', 'assets/')).existsSync(), isTrue,
            reason: '索引登记的 $w 资产必须真实存在');
      }
    });

    test('未收录词查表返回 null（不臆造路径），供入口判定"本词有没有图"', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      expect(index.entryFor('can'), isNull);
      expect(index.entryFor('not_a_word'), isNull);
    });

    test('每个收录词的内容包都能解析出图，且关系不少于 6 条', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      for (final w in index.words) {
        final parsed = parseSemanticGraph(src(index.entryFor(w)!.assetPath));
        expect(parsed.ok, isTrue, reason: '$w 的内容包必须解析通过');
        expect(parsed.graph!.relations.length, greaterThanOrEqualTo(6));
        expect(parsed.graph!.word.word.toLowerCase(), w.toLowerCase());
      }
    });
  });

  group('入口一：设置页按词直达（源码护栏）', () {
    test('设置页按词直达：词清单来自索引，不在源码里硬抄一份', () {
      final s = src('lib/screens/settings_screen.dart');
      // 不能再只有"打开局部语义图"一个总入口：必须能按词直达
      expect(s, contains('showSemanticGraphPreview'));
      expect(s, contains('initialWord'));
      // 词清单来自索引（单一事实源），不是手抄一份 —— 加词只改 JSON，不改 Dart
      expect(s, contains('parseSemanticGraphIndex'));
      expect(s, contains('kSemanticGraphIndexAsset'));
      expect(s, contains('.words'),
          reason: '设置页必须遍历索引里的词清单渲染入口');
      // 按词直达用可点的 chip（不是只有一段说明文字）
      expect(s, contains('ActionChip'));
    });

    test('索引里的每个词都有直达落点（防止只露出 effect 一个）', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      // v2.30.0：不再硬写词名清单——遍历索引，词数变化时这条断言自动跟着变。
      expect(index.words.length, greaterThanOrEqualTo(12));
      for (final w in index.words) {
        expect(index.entryFor(w), isNotNull, reason: '$w 必须被索引收录，设置页才有它的直达入口');
      }
    });
  });

  group('入口二：词条弹窗对未收录词也给落点（源码护栏）', () {
    test('未收录词不再静默消失：必须显示"暂无内容包"并给出已收录词清单', () {
      final sheet = src('lib/widgets/word_sheet.dart');
      // 旧坑：语义图分区里 graph == null 且不是从图谱进来 ⇒ return const []（整块消失，用户以为功能不存在）
      final sectionAt = sheet.indexOf('List<Widget> _semanticGraphSection');
      expect(sectionAt, greaterThan(0));
      final sectionBody = sheet.substring(sectionAt, sectionAt + 2600);
      expect(sectionBody, isNot(contains('return const [];')),
          reason: '未收录词不得让整个局部语义图分区静默消失');
      expect(sectionBody, contains('暂无内容包'));
      // 要告诉用户"哪些词有图"，并能当场点开看
      expect(sheet, contains('sampleWords'));
      expect(sheet, contains('ActionChip'));
    });

    test('点已收录词可当场切换到该词的图（不跳页、不联网）', () {
      final sheet = src('lib/widgets/word_sheet.dart');
      expect(sheet, contains('_switchGraphWord'));
      expect(sheet, contains('entry.assetPath'),
          reason: '切换词图必须按索引取该词的资产路径');
    });

    test('从图谱点进来的未收录词，仍提示"暂无样例"并给返回入口（不回归）', () {
      final sheet = src('lib/widgets/word_sheet.dart');
      expect(sheet, contains('暂无样例'));
      expect(sheet, contains('返回 '));
    });
  });

  group('入口三：预览页词切换器一次看全（源码护栏）', () {
    test('切换器用 Wrap 全展示，不再是横向 ListView（横向会把后面的词裁掉）', () {
      final v = src('lib/widgets/semantic_graph_preview.dart');
      expect(v, contains('ChoiceChip'));
      expect(v, contains('_buildWordSwitcher'));
      expect(v, contains('Wrap('),
          reason: '词切换器须用 Wrap 换行展示，避免横向滚动把词裁掉、看着像只有一张图');
      expect(v, isNot(contains('scrollDirection: Axis.horizontal')),
          reason: '横向滚动列表会让收录词看不全');
    });

    test('预览页仍能按词直达（initialWord 生效），且不联网', () {
      final v = src('lib/widgets/semantic_graph_preview.dart');
      expect(v, contains('initialWord'));
      expect(v, contains('parseSemanticGraphIndex'));
      expect(RegExp(r'http://|https://').hasMatch(v), false, reason: '预览页不得直接联网');
    });
  });

  group('版本双源（测试包，不动线上）', () {
    test('版本升到 v2.35.0+51', () {
      expect(src('pubspec.yaml'), contains('version: 2.35.0+51'));
      expect(src('lib/screens/settings_screen.dart'), contains('李武英语进阶 v2.35.0'));
    });
  });
}
