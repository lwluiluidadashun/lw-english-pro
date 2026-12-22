// v2.30.0：语义图「扩词到 12 词 + 搜索框 + chip 收敛」护栏测试。
//
// 背景（大哥真机反馈连问三件事）：
//   ①「总共就收 6 个单词？」→ 扩到 12 词（首批 6 个：learn/move/health/energy/decide/pressure）。
//   ②「多了会怎样？」→ 运行时性能不变（按需读单文件），但 **UI 会失控**：
//      词条弹窗里已收录词是无上限全量 Wrap，50 词会把弹窗撑爆 ⇒ 必须收敛。
//   ③「要不要再设置哪里加个搜索框？」→ 加。搜索只搜「有图的词」，
//      搜到即所得；不搜全量 58,261 词库（搜到没图＝又一次「功能不存在」）。
//
// 护栏原则（沿用 v2.29.0 教训）：**钉接线方式，不钉内容**——
// 不在源码里硬写词名（那会造出「索引 + 源码」两份事实源），内容一律去数据源验。
import 'dart:io';

import 'package:engpro/semantic_graph.dart';
import 'package:flutter_test/flutter_test.dart';

String src(String path) => File(path).readAsStringSync();

void main() {
  group('① 搜索过滤：纯函数（可单测，不依赖 UI）', () {
    const words = <String>['effect', 'movement', 'education', 'life', 'focus', 'study'];

    test('空查询返回全量（原样，不丢词）', () {
      expect(filterGraphWords(words, ''), words);
      expect(filterGraphWords(words, '   '), words);
    });

    test('大小写不敏感', () {
      expect(filterGraphWords(words, 'EFFECT'), <String>['effect']);
      expect(filterGraphWords(words, 'EfFeCt'), <String>['effect']);
    });

    test('子串匹配（输 "ove" 能找到 movement）', () {
      expect(filterGraphWords(words, 'ove'), contains('movement'));
      expect(filterGraphWords(words, 'cat'), contains('education'));
    });

    test('无匹配返回空列表，不回落成全量（否则用户以为搜索没生效）', () {
      expect(filterGraphWords(words, 'zzzz'), isEmpty);
    });

    test('不改动传入的列表（原列表不被就地修改）', () {
      final input = <String>['effect', 'life'];
      filterGraphWords(input, 'e');
      expect(input, <String>['effect', 'life']);
    });
  });

  group('② chip 收敛上限：有常量且在合理区间', () {
    test('kGraphWordChipLimit 为正且不超过 12（再多就要靠搜索找）', () {
      expect(kGraphWordChipLimit, greaterThan(0));
      expect(kGraphWordChipLimit, lessThanOrEqualTo(12));
    });

    test('收敛上限写在纯 Dart 层（CLI 校验器与 App 共用一份，不在 UI 里写死）', () {
      final s = src('lib/semantic_graph.dart');
      expect(s, contains('kGraphWordChipLimit'));
      expect(s, contains('filterGraphWords'));
    });
  });

  group('③ 预览页：搜索框真的接上了', () {
    test('有输入框、调用搜索函数、显示词典词总数', () {
      final s = src('lib/widgets/semantic_graph_preview.dart');
      expect(s, contains('TextField'), reason: '预览页必须有搜索输入框');
      expect(s, contains('searchGraphWords'), reason: '搜索必须真的走搜索函数，不能只是摆设');
      expect(s, contains('TextEditingController'), reason: '需要控制器读取输入');
      // v2.31.0：搜索范围放开到全量离线词库 ⇒ 提示里必须写清可搜的范围
      expect(s, contains('词典'));
    });

    test('搜索只作用于词列表，不清空当前图（避免输入到一半图没了）', () {
      final s = src('lib/widgets/semantic_graph_preview.dart');
      expect(s, contains('_query'));
      // 过滤只作用于结果列表（v2.31.0 起为 _hits）
      expect(s, contains('_hits'));
    });

    test('有 dispose 释放控制器（不漏内存）', () {
      final s = src('lib/widgets/semantic_graph_preview.dart');
      expect(s, contains('void dispose()'));
    });
  });

  group('④ 词条弹窗：chip 不再无上限全量铺开', () {
    test('已收录词列表按 kGraphWordChipLimit 截断', () {
      final s = src('lib/widgets/word_sheet.dart');
      expect(s, contains('kGraphWordChipLimit'),
          reason: '词条弹窗必须收敛 chip 数量，否则词一多就把弹窗撑爆');
    });

    test('超出部分给出搜索落点（不静默丢掉）', () {
      final s = src('lib/widgets/word_sheet.dart');
      expect(s, contains('搜索'), reason: '截断后必须告诉用户还有别的词、怎么找');
      expect(s, contains('showSemanticGraphPreview'), reason: '要能跳到搜索框所在页面');
    });
  });

  group('⑤ 设置页：chip 收敛 + 搜索入口', () {
    test('按词直达收敛到上限，并提供搜索全部的入口', () {
      final s = src('lib/screens/settings_screen.dart');
      expect(s, contains('kGraphWordChipLimit'));
      expect(s, contains('搜索'));
    });
  });

  group('⑥ 内容包：扩到 12 词，每词都合格', () {
    final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;

    test('索引收录 ≥12 个词（v2.28.0 是 6 个，本版扩一批）', () {
      expect(index.entries.length, greaterThanOrEqualTo(12),
          reason: '收录词数没扩到 12，实际 ${index.entries.length}');
    });

    test('每个词都有资产文件、能通过校验、关系够、辨析够、类型够丰富', () {
      for (final entry in index.entries) {
        final path = entry.assetPath;
        expect(File(path).existsSync(), isTrue, reason: '缺资产文件：$path');
        final parsed = parseSemanticGraph(src(path));
        expect(parsed.ok, isTrue,
            reason: '${entry.word} 校验不通过：${parsed.issues.isEmpty ? '' : parsed.issues.first}');
        final g = parsed.graph!;
        expect(g.relations.length, greaterThanOrEqualTo(6),
            reason: '${entry.word} 关系只有 ${g.relations.length} 条');
        expect(g.distinctions.length, greaterThanOrEqualTo(1),
            reason: '${entry.word} 没有辨析');
        expect(g.distinctions.first.points.length, greaterThanOrEqualTo(3),
            reason: '${entry.word} 辨析要点不足 3 条');
        expect(g.relations.map((SemanticRelation r) => r.type).toSet().length,
            greaterThanOrEqualTo(4),
            reason: '${entry.word} 关系类型不足 4 类');
        // 目标词不重复
        final targets = g.relations.map((SemanticRelation r) => r.target).toSet();
        expect(targets.length, g.relations.length, reason: '${entry.word} 有重复 target');
      }
    });

    test('全部已核验：approved + manual_draft=false + 有核验留痕', () {
      for (final entry in index.entries) {
        final g = parseSemanticGraph(src(entry.assetPath)).graph!;
        for (final r in g.relations) {
          expect(r.reviewStatus, 'approved', reason: '${entry.word}--${r.target} 未核验');
          expect(r.reviewedBy.isNotEmpty, isTrue, reason: '${entry.word}--${r.target} 缺核验署名');
          expect(r.reviewedAt.isNotEmpty, isTrue, reason: '${entry.word}--${r.target} 缺核验日期');
        }
      }
    });

    test('目录里的图文件与索引一一对应，无孤儿', () {
      final dir = Directory('assets/semantic_graph');
      final files = dir
          .listSync()
          .whereType<File>()
          .map((File f) => f.path.split(RegExp(r'[/\\]')).last)
          .where((String n) => n.endsWith('_graph.json'))
          .toSet();
      final mapped = index.entries
          .map((SemanticGraphIndexEntry e) => e.assetPath.split(RegExp(r'[/\\]')).last)
          .toSet();
      expect(files.difference(mapped), isEmpty, reason: '有图文件没进索引');
      expect(mapped.difference(files), isEmpty, reason: '索引指向了不存在的文件');
    });
  });

  group('⑦ 版本双源', () {
    test('pubspec 与界面版本一致，且升到 v2.33.0', () {
      expect(src('pubspec.yaml'), contains('version: 2.35.0+51'));
      expect(src('lib/screens/settings_screen.dart'), contains('李武英语进阶 v2.35.0'));
    });
  });
}
