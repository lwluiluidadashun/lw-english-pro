// 全篇解析「粘贴导入」护栏：把「豆包回复不用先存文件」钉成口径。
// 纯函数层验内容，源码护栏层验面板真接上（本工程 widget 层测试仍为 0，不冒充）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/whole_import.dart';

void main() {
  String src(String rel) => File(rel).readAsStringSync();

  group('normalizePastedWhole：粘贴内容只做空白归一化，不改内容', () {
    test('空串不导入', () {
      expect(normalizePastedWhole(''), isNull);
    });

    test('纯空白（含换行/Tab）不导入', () {
      expect(normalizePastedWhole('  \n \t \r\n '), isNull);
    });

    test('首尾空白去掉，正文原样保留', () {
      const raw = '  [{"index":1,"translation":"你好"}]  ';
      expect(normalizePastedWhole(raw), '[{"index":1,"translation":"你好"}]');
    });

    test('带行号分段文本原样保留（交给 parseWholeAnalysis 分配）', () {
      const raw = '【句1】第一句中文\n【句2】第二句中文\n';
      expect(normalizePastedWhole(raw), '【句1】第一句中文\n【句2】第二句中文');
    });

    test('Markdown 围栏不在这里剥，避免两处口径分家', () {
      const raw = '```json\n[{"index":1}]\n```';
      expect(normalizePastedWhole(raw), raw);
    });
  });

  group('源码护栏：全篇面板真有粘贴框且接到导入结果', () {
    final sheet = src('lib/widgets/whole_analysis_sheet.dart');

    test('纯函数单独成文件，不塞进 UI', () {
      expect(src('lib/whole_import.dart').contains('String? normalizePastedWhole('), isTrue);
    });

    test('面板有 TextField 与专用 controller', () {
      expect(sheet.contains('TextField('), isTrue);
      expect(sheet.contains('_pasteCtrl'), isTrue);
      expect(sheet.contains('controller: _pasteCtrl'), isTrue);
    });

    test('controller 有 dispose，避免面板反复打开泄漏', () {
      expect(sheet.contains('void dispose()'), isTrue);
      expect(sheet.contains('_pasteCtrl.dispose()'), isTrue);
    });

    test('有粘贴导入按钮且入口调纯函数', () {
      expect(sheet.contains('导入粘贴内容'), isTrue);
      expect(sheet.contains('_submitPasted'), isTrue);
      expect(sheet.contains('normalizePastedWhole('), isTrue);
      final i = sheet.indexOf('Future<void> _submitPasted()');
      expect(i, greaterThan(-1));
      final body = sheet.substring(i, sheet.indexOf('\n  }', i));
      expect(body.contains('Navigator.pop(context'), isTrue);
      expect(body.contains("source: 'import'"), isTrue);
    });

    test('空内容不关闭面板并给出提示', () {
      final i = sheet.indexOf('Future<void> _submitPasted()');
      final body = sheet.substring(i, sheet.indexOf('\n  }', i));
      expect(body.contains('请先粘贴'), isTrue);
      expect(body.contains('return;'), isTrue);
    });

    test('原有两条链路仍在：复制提示词 + 导入结果文件', () {
      expect(sheet.contains('复制提示词'), isTrue);
      expect(sheet.contains('导入结果文件'), isTrue);
      expect(sheet.contains('_pickResultFile'), isTrue);
    });

    test('底部弹层加 SingleChildScrollView 防键盘顶起溢出', () {
      expect(sheet.contains('SingleChildScrollView('), isTrue);
    });
  });
}
