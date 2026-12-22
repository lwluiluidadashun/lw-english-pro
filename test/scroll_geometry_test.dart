import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/learning.dart';

/// v2.3.1：字幕列表「当前句居中」不再用固定估算行高线性累加，
/// 改为读取真实几何（RenderAbstractViewport.getOffsetToReveal）。
/// 本测试覆盖决策纯函数 + 源码护栏。
void main() {
  group('clampScrollTarget：目标偏移夹在可滚动范围内', () {
    test('正常范围内原样返回', () {
      expect(clampScrollTarget(target: 300, maxScrollExtent: 1000), 300);
    });

    test('超过上界夹到上界', () {
      expect(clampScrollTarget(target: 1800, maxScrollExtent: 1000), 1000);
    });

    test('小于 0 夹到 0', () {
      expect(clampScrollTarget(target: -120, maxScrollExtent: 1000), 0);
    });

    test('不可滚动时返回 0', () {
      expect(clampScrollTarget(target: 500, maxScrollExtent: 0), 0);
      expect(clampScrollTarget(target: 500, maxScrollExtent: -10), 0);
    });

    test('上界为负也夹到 0', () {
      expect(clampScrollTarget(target: -5, maxScrollExtent: -10), 0);
    });
  });

  group('needRoughJump：大跨度跳转才需要先用估算粗定位', () {
    test('连续切句不需要粗定位', () {
      expect(
        needRoughJump(
          indexGap: 1,
          estimatedItemHeight: 88,
          viewportHeight: 540,
        ),
        isFalse,
      );
    });

    test('跨度导致的位移超过视口 1.5 倍才粗定位', () {
      expect(
        needRoughJump(
          indexGap: 10,
          estimatedItemHeight: 88,
          viewportHeight: 540,
        ),
        isTrue,
      );
    });

    test('取跨度绝对值，往回跳同样判定', () {
      expect(
        needRoughJump(
          indexGap: -20,
          estimatedItemHeight: 88,
          viewportHeight: 540,
        ),
        isTrue,
      );
    });

    test('非法输入不粗定位', () {
      expect(
        needRoughJump(indexGap: 100, estimatedItemHeight: 0, viewportHeight: 540),
        isFalse,
      );
      expect(
        needRoughJump(indexGap: 100, estimatedItemHeight: 88, viewportHeight: 0),
        isFalse,
      );
      expect(
        needRoughJump(indexGap: 0, estimatedItemHeight: 88, viewportHeight: 540),
        isFalse,
      );
    });
  });

  group('源码护栏：不再用估算行高做精调', () {
    final ui = File('lib/screens/player_screen.dart').readAsStringSync();
    final learning = File('lib/learning.dart').readAsStringSync();

    test('UI 接入真实几何 API', () {
      expect(ui.contains('RenderAbstractViewport.of'), isTrue);
      expect(ui.contains('getOffsetToReveal'), isTrue);
    });

    test('UI 使用夹取与粗定位决策', () {
      expect(ui.contains('clampScrollTarget'), isTrue);
      expect(ui.contains('needRoughJump'), isTrue);
    });

    test('_scrollToCurrent 里不再调用估算偏移做精调', () {
      final body = ui.substring(ui.indexOf('void _scrollToCurrent()'));
      final end = body.indexOf('\n  /// ', 10);
      final fn = end > 0 ? body.substring(0, end) : body;
      expect(fn.contains('centerScrollOffset('), isFalse);
      expect(fn.contains('centerScrollOffset(') || fn.contains('itemHeight: _lineHeightEstimate'), isFalse);
    });

    test('active 行挂 GlobalKey 供几何读取', () {
      expect(ui.contains('_activeKey'), isTrue);
      expect(ui.contains('key: active ? _activeKey : null'), isTrue);
    });

    test('纯函数层已提供两个新决策', () {
      expect(learning.contains('double clampScrollTarget('), isTrue);
      expect(learning.contains('bool needRoughJump('), isTrue);
    });
  });
}
