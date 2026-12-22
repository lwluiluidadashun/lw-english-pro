// 全篇词汇表 UI 接入护栏：先红后绿。
// 锁死：播放器有「全篇词汇」入口、调用纯函数分析层、词表面板存在且支持跳回原句。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('全篇词汇表 UI 接入', () {
    test('播放器引入分析层与词表面板，并有全篇词汇入口', () {
      final p = _read('lib/screens/player_screen.dart');
      expect(p, contains("import '../widgets/vocab_sheet.dart'"));
      expect(p, contains("const Text('全篇词汇')"));
      expect(p, contains('_openVocabSheet'));
    });

    test('词表面板调用 analyzeVocabulary 并支持点词跳回句子', () {
      final s = _read('lib/widgets/vocab_sheet.dart');
      expect(s, contains('analyzeVocabulary('));
      expect(s, contains('VocabSort.frequency'));
      expect(s, contains('VocabSort.difficulty'));
      expect(s, contains('onJumpToLine'));
    });
  });
}
