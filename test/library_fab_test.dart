import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/scroll_fab.dart';

void main() {
  group('资料库悬浮导入按钮：滚动显隐纯函数', () {
    test('到顶时强制显示，即使正在下滚', () {
      expect(fabVisibleOnScroll(scrollingDown: true, pixels: 0), isTrue);
      expect(fabVisibleOnScroll(scrollingDown: true, pixels: -20), isTrue);
    });

    test('向下滚隐藏、向上滚复现', () {
      expect(fabVisibleOnScroll(scrollingDown: true, pixels: 300), isFalse);
      expect(fabVisibleOnScroll(scrollingDown: false, pixels: 300), isTrue);
    });

    test('底部留白要盖过 extended FAB 高 56 + 边距 16', () {
      expect(kLibraryListBottomPadding, greaterThanOrEqualTo(72));
    });
  });

  group('源码护栏：列表留白与滚动监听真的接上', () {
    final String screen = File('lib/screens/library_screen.dart').readAsStringSync();
    final String pure = File('lib/scroll_fab.dart').readAsStringSync();

    test('纯函数层有常量与显隐函数', () {
      expect(pure, contains('kLibraryListBottomPadding'));
      expect(pure, contains('fabVisibleOnScroll'));
    });

    test('ListView 底部留白用常量，不再写死 24', () {
      expect(screen, contains('kLibraryListBottomPadding'));
      expect(screen.contains('EdgeInsets.fromLTRB(12, 8, 12, 24)'), isFalse);
    });

    test('挂了滚动通知监听并调用显隐纯函数', () {
      expect(screen, contains('NotificationListener<ScrollNotification>'));
      expect(screen, contains('fabVisibleOnScroll('));
      expect(screen, contains('_showFab'));
    });

    test('FAB 受 _showFab 控制，不再无条件常驻', () {
      expect(screen.contains('floatingActionButton: FloatingActionButton.extended('), isFalse);
      expect(screen, contains('_showFab'));
      expect(screen, contains('FloatingActionButton.extended('));
    });

    test('导入入口仍在：AppBar ⊕ 与 FAB 都在，不丢功能', () {
      expect(screen, contains('_import(true)'));
      expect(screen, contains('链接导入（下载）'));
    });
  });
}
