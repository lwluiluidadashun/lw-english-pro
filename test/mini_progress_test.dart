import 'dart:io';

import 'package:engpro/learning.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('小窗口细进度条：位置换算', () {
    test('中点/四分之一/终点按比例换算', () {
      expect(seekMsFromDx(dx: 100, width: 200, durationMs: 60000), 30000);
      expect(seekMsFromDx(dx: 50, width: 200, durationMs: 60000), 15000);
      expect(seekMsFromDx(dx: 200, width: 200, durationMs: 60000), 60000);
      expect(seekMsFromDx(dx: 0, width: 200, durationMs: 60000), 0);
    });

    test('越界夹在 0..时长，负 dx 不会 seek 到负时间', () {
      expect(seekMsFromDx(dx: -30, width: 200, durationMs: 60000), 0);
      expect(seekMsFromDx(dx: 999, width: 200, durationMs: 60000), 60000);
    });

    test('宽度或时长非法时返回 0，不除零不越界', () {
      expect(seekMsFromDx(dx: 10, width: 0, durationMs: 60000), 0);
      expect(seekMsFromDx(dx: 10, width: -5, durationMs: 60000), 0);
      expect(seekMsFromDx(dx: 10, width: 200, durationMs: 0), 0);
      expect(seekMsFromDx(dx: 10, width: 200, durationMs: -1), 0);
    });

    test('毫秒取整且不超时长', () {
      expect(seekMsFromDx(dx: 1, width: 3, durationMs: 1000), 333);
      expect(seekMsFromDx(dx: 2, width: 3, durationMs: 1000), 667);
    });
  });

  group('小窗口细进度条：已播比例', () {
    test('0 / 半 / 满 / 越界都夹在 0..1', () {
      expect(progressFraction(posMs: 0, durationMs: 60000), 0);
      expect(progressFraction(posMs: 30000, durationMs: 60000), 0.5);
      expect(progressFraction(posMs: 60000, durationMs: 60000), 1);
      expect(progressFraction(posMs: 99999, durationMs: 60000), 1);
      expect(progressFraction(posMs: -5, durationMs: 60000), 0);
    });

    test('时长未知时为 0', () {
      expect(progressFraction(posMs: 5000, durationMs: 0), 0);
      expect(progressFraction(posMs: 5000, durationMs: -1), 0);
    });
  });

  group('源码护栏', () {
    test('非全屏分支必须挂上小窗口细进度条，且拖动时不让 tick 回写进度', () {
      final src = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(src.contains('_buildMiniProgress'), isTrue);
      expect(src.contains('_miniDragging'), isTrue);
      expect(src.contains('if (!_miniDragging) _pos = pos;'), isTrue);
      expect(src.contains('return Stack('), isTrue);
    });
  });
}
