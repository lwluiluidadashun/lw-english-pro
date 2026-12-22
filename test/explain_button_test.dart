// 每句后 AI 解析小按钮护栏测试：先红后绿。
// 锁死三件事：①可传索引的 _explainAt 存在；②行内按钮显式传行号 i（不是当前播放 _cur）；③快照索引机制仍绑定打开时的行。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/learning.dart';

const playerPath = 'lib/screens/player_screen.dart';

String _src() => File(playerPath).readAsStringSync();

void main() {
  group('每句 AI 按钮源码护栏', () {
    test('存在可传索引的 _explainAt，全局按钮仍走当前句', () {
      final src = _src();
      expect(src, contains('Future<void> _explainAt(int idx)'));
      expect(src, contains('_explainCurrent() => _explainAt(_cur)'));
    });

    test('行内按钮在 _buildLine 内显式传 i，并带 AI 句解小按钮标识', () {
      final src = _src();
      final build = src.substring(src.indexOf('Widget _buildLine(int i)'));
      expect(build, contains('_explainAt(i)'));
      // 按钮须在“点词/整行 seek”之外单独一层，避免手势串台。
      expect(build, contains('Icons.auto_awesome'));
    });
  });

  group('快照索引：按钮句与播放推进解绑', () {
    test('打开第 5 句时播放已推进到第 7 句，译文仍写回第 5 句', () {
      final subs = List<String>.generate(10, (i) => 'line $i');
      final target = stableExplainIndex(openIndex: 5, currentIndex: 7, length: subs.length);
      expect(target, 5);
    });
    test('句号越界时回退到当前播放句，再回退到 0', () {
      expect(stableExplainIndex(openIndex: 99, currentIndex: 3, length: 10), 3);
      expect(stableExplainIndex(openIndex: -1, currentIndex: -1, length: 10), 0);
    });
  });
}
