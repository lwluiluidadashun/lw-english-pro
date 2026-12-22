import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/thumbnail.dart';

/// v2.3.2：两条真机反馈的回归护栏。
/// 1) 设置页「关于」把版本号写死成 v1.3.0，与 pubspec 长期不同步；
/// 2) 封面只在「新导入/新下载」时抽帧，覆盖安装前已有的老视频永远没封面。
void main() {
  String src(String rel) => File(rel).readAsStringSync();

  group('needsThumbBackfill：只有缺封面的本地视频才补抽', () {
    test('视频 + 有 id + 无缓存 + 未在抽取中 → 需要补', () {
      expect(
        needsThumbBackfill(kind: 'video', id: 3, hasCached: false, pending: false),
        isTrue,
      );
    });

    test('已有缓存不重复抽', () {
      expect(
        needsThumbBackfill(kind: 'video', id: 3, hasCached: true, pending: false),
        isFalse,
      );
    });

    test('正在抽取中不重复起 ffmpeg', () {
      expect(
        needsThumbBackfill(kind: 'video', id: 3, hasCached: false, pending: true),
        isFalse,
      );
    });

    test('音频不补', () {
      expect(
        needsThumbBackfill(kind: 'audio', id: 3, hasCached: false, pending: false),
        isFalse,
      );
    });

    test('id 为空不补', () {
      expect(
        needsThumbBackfill(kind: 'video', id: null, hasCached: false, pending: false),
        isFalse,
      );
    });

    test('未知类型不补', () {
      expect(
        needsThumbBackfill(kind: '', id: 3, hasCached: false, pending: false),
        isFalse,
      );
    });
  });

  group('版本号单一权威：设置页显示版本必须等于 pubspec', () {
    test('设置页不再残留过时的 v1.3.0', () {
      expect(src('lib/screens/settings_screen.dart').contains('v1.3.0'), isFalse);
    });

    test('设置页版本 == pubspec version 的主版本', () {
      final pub = RegExp(r'^version:\s*(\S+)', multiLine: true)
          .firstMatch(src('pubspec.yaml'))!
          .group(1)!;
      final shown = RegExp(r'李武英语进阶 v(\d+\.\d+\.\d+)')
          .firstMatch(src('lib/screens/settings_screen.dart'))!
          .group(1)!;
      expect(shown, pub.split('+').first);
    });
  });

  group('源码护栏：进资料库要补抽历史封面', () {
    final ui = src('lib/screens/library_screen.dart');

    test('提供纯函数层判定', () {
      expect(src('lib/thumbnail.dart').contains('bool needsThumbBackfill('), isTrue);
    });

    test('_reload 之后调用 _backfillThumbs', () {
      expect(ui.contains('_backfillThumbs('), isTrue);
      final reload = ui.indexOf('Future<void> _reload()');
      final call = ui.indexOf('_backfillThumbs(');
      expect(reload, greaterThan(-1));
      expect(call, greaterThan(reload));
    });

    test('补抽有 pending 去重集合，避免重复起 ffmpeg', () {
      expect(ui.contains('_thumbPending'), isTrue);
    });
  });
}
