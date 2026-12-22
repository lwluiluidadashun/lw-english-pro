import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ai_request.dart';

/// v2.14.0 工作树｜analyses 加 source_text 内容指纹。
/// 口径 A（大哥 2026-12-18 拍板）：**空指纹＝信任旧行为**，不丢已有句解；
/// 只有「存过的英文」与「当前字幕英文」都非空且不相等时才判为串句。
/// 护栏一律读源码做内容断言，不测「节点存在」。
void main() {
  String src(String rel) => File(rel).readAsStringSync();

  group('analysisSourceMatches：A 口径（空指纹信任旧行为）', () {
    test('指纹等于当前英文 → 有效', () {
      expect(analysisSourceMatches('He saw a bat', 'He saw a bat'), isTrue);
    });

    test('换字幕后指纹对不上 → 判失效，不串句', () {
      expect(analysisSourceMatches('He saw a bat', 'I left my bag'), isFalse);
    });

    test('升级前老行 / 旧备份恢复行：空指纹放行（A 的关键）', () {
      expect(analysisSourceMatches('', 'I left my bag'), isTrue);
    });

    test('当前英文为空（越界/无字幕）不擅判失效', () {
      expect(analysisSourceMatches('He saw a bat', ''), isTrue);
    });

    test('两边都空也放行', () {
      expect(analysisSourceMatches('', ''), isTrue);
    });

    test('不是 B 口径：空指纹不能被写成失效（行为反向验证）', () {
      // 若实现改成 `stored.isEmpty || stored != current` 判失效，上一条必红。
      expect(analysisSourceMatches('', '任意当前英文'), isTrue);
      expect(analysisSourceMatches('旧英文', '新英文'), isFalse);
    });
  });

  group('源码护栏：DB v6 + 加列 + 读写全接上', () {
    test('db 升到 version 6，onCreate 与 onUpgrade 都给 analyses 加 source_text', () {
      final s = src('lib/db.dart');
      expect(s, contains('version: 6'));
      expect(s, contains('if (from < 6)'));
      expect(s,
          contains("ALTER TABLE analyses ADD COLUMN source_text TEXT NOT NULL DEFAULT ''"));
      final create = s.substring(
        s.indexOf('CREATE TABLE analyses('),
        s.indexOf('CREATE TABLE saved_sentences('),
      );
      expect(create, contains('source_text'));
    });

    test('三个读入口都按同一判定过滤，不搞第二套口径', () {
      final s = src('lib/db.dart');
      final block = s.substring(
        s.indexOf('// ---------- analyses'),
        s.indexOf('// ---------- sub_translations'),
      );
      expect(block, contains('getAnalysis('));
      expect(block, contains('listAnalyses('));
      expect(block, contains('listAnalysisSources('));
      expect('analysisSourceMatches('.allMatches(block).length, greaterThanOrEqualTo(3));
    });

    test('两个写入口都落 source_text 指纹', () {
      final s = src('lib/db.dart');
      final block = s.substring(
        s.indexOf('// ---------- analyses'),
        s.indexOf('// ---------- sub_translations'),
      );
      expect("'source_text':".allMatches(block).length, greaterThanOrEqualTo(2));
    });

    test('四个调用点真的把当前英文传进去', () {
      final p = src('lib/screens/player_screen.dart');
      expect(p, contains('currentText: line.text'));
      expect(p, contains('listAnalysisSources(id, texts: lines)'));
      expect(p, contains('saveAnalysesBatch(id, payloads,'));
      expect(p, contains('source: picked.source, lines: lines'));
      expect(p, contains('sourceText: widget.sentence'));
      final o = src('lib/widgets/whole_analysis_overview_sheet.dart');
      expect(o, contains('texts: widget.lines'));
    });

    test('备份载荷版本不变，旧备份缺列靠 DEFAULT 兼容 A 口径', () {
      final s = src('lib/db.dart');
      expect(s, contains("'version': 4"));
      expect(s, contains("'saved_sentences', 'analyses', 'sub_translations'"));
      expect(src('lib/screens/player_screen.dart'), contains('planTranslationOverlay'));
    });
  });
}
