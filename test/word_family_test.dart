import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/word_family.dart';

void main() {
  group('词族分区 UI 源码护栏（testWidgets=0，只断言接线）', () {
    final ui = File('lib/widgets/word_sheet.dart').readAsStringSync();
    test('点词弹窗已接入 word_family 纯函数', () {
      expect(ui, contains("import '../word_family.dart';"));
      expect(ui, contains('buildWordFamily('));
      expect(ui, contains("_wordFamilySection(cs)"));
    });
    test('旧的同义词/同根词独立标题块已删除（避免重复展示）', () {
      expect(ui, isNot(contains("_sectionTitle('同义词'")));
      expect(ui, isNot(contains("_sectionTitle('同根词'")));
    });
    test('常用短语带释义块保留（信息不回退）', () {
      expect(ui, contains("_sectionTitle('常用短语'"));
    });
  });

  group('词族分区（低风险版：只聚合已有数据）', () {
    test('三类都有 → 固定顺序 同义词→同根词→常用搭配', () {
      final groups = buildWordFamily(
        synonyms: ['excellent', 'great'],
        sameRoot: ['goodness', 'goodly'],
        phrases: ['good news', 'good quality'],
      );
      expect(groups.map((g) => g.label).toList(),
          ['同义词', '同根词', '常用搭配']);
      expect(groups[0].words, ['excellent', 'great']);
      expect(groups[1].words, ['goodness', 'goodly']);
      expect(groups[2].words, ['good news', 'good quality']);
    });

    test('v2.33.0：四组齐全 → 固定顺序 同义词→反义词→同根词→常用搭配', () {
      final groups = buildWordFamily(
        synonyms: ['excellent'],
        antonyms: ['bad'],
        sameRoot: ['goodness'],
        phrases: ['good news'],
      );
      expect(groups.map((g) => g.label).toList(),
          ['同义词', '反义词', '同根词', '常用搭配']);
    });

    test('v2.33.0：每组都标注来源（在线 / 在线·维基词典 / 离线）', () {
      final groups = buildWordFamily(
        synonyms: ['excellent'],
        antonyms: ['bad'],
        sameRoot: ['goodness'],
        phrases: ['good news'],
      );
      expect(groups[0].sourceNote, '在线');
      expect(groups[1].sourceNote, contains('维基词典'));
      expect(groups[2].sourceNote, '离线');
      expect(groups[3].sourceNote, '离线');
    });

    test('空组自动剔除，不展示空标题', () {
      final groups = buildWordFamily(
        synonyms: ['fine'],
        sameRoot: const [],
        phrases: const [],
      );
      expect(groups.length, 1);
      expect(groups[0].label, '同义词');
    });

    test('全部为空 → 空列表（词族区不显示）', () {
      expect(buildWordFamily(), isEmpty);
    });

    test('大小写不敏感去重：同义词优先，同根词重复词被剔除', () {
      final groups = buildWordFamily(
        synonyms: ['Great', 'excellent'],
        sameRoot: ['great', 'goodness'],
        phrases: ['good news'],
      );
      expect(groups[0].words, ['Great', 'excellent']);
      expect(groups[1].words, ['goodness']);
      expect(groups[2].words, ['good news']);
    });

    test('组内保留首次出现顺序，不排序（词频/相关性由数据源决定）', () {
      final groups = buildWordFamily(
        synonyms: ['superb', 'nice', 'fine'],
      );
      expect(groups[0].words, ['superb', 'nice', 'fine']);
    });

    test('每组最多取前 N 个，避免 chip 刷屏', () {
      final groups = buildWordFamily(
        synonyms: List.generate(20, (i) => 'w$i'),
        maxPerGroup: 8,
      );
      expect(groups[0].words.length, 8);
      expect(groups[0].words.last, 'w7');
    });

    test('trim 空白并跳过空串（脏数据不进 chip）', () {
      final groups = buildWordFamily(
        synonyms: ['  fine  ', '', '   '],
        phrases: [' good news '],
      );
      expect(groups[0].words, ['fine']);
      expect(groups[1].words, ['good news']);
    });
  });
}
