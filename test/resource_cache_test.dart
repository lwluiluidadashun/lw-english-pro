// 缓存治理：①覆盖安装后新增内置源要自动出现（一次性迁移，不复活用户删过的源）
// ②应用内能自己清缓存，且只清临时数据、不动用户配置与资料库。先红后绿。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/resource_sources.dart';
import 'package:engpro/resources.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('内置源一次性迁移 mergeWithDefaults', () {
    final defs = defaultSources();

    test('存量 2 条 + 未见过的第 3/4 条 → 补齐，原有启停状态不动', () {
      final saved = [defs[0], defs[1].copyWith(enabled: false)];
      final out = mergeWithDefaults(saved, <String>{});
      expect(out.length, defs.length);
      expect(out[0].url, defs[0].url);
      expect(out[1].enabled, false, reason: '用户停用的源不能被迁移复活');
      expect(out[2].url, kBuiltInSearchFeedUrl);
      expect(out.last.url, defs.last.url);
      expect(out.last.url, kBuiltInOpenFeedUrl);
      expect(out.last.enabled, true);
      expect(out.last.custom, false);
    });

    test('用户删过/停过的内置源（seen 已含）永不复活', () {
      final saved = [defs[0], defs[2]];
      final seen = defs.map((e) => e.url).toSet();
      final out = mergeWithDefaults(saved, seen);
      expect(out.length, 2);
      expect(out.any((e) => e.url == defs[1].url), false);
    });

    test('全新安装（saved 已是默认源）不重复追加', () {
      final out = mergeWithDefaults(defs, <String>{});
      expect(out.map((e) => e.url).toList(), defs.map((e) => e.url).toList());
    });

    test('自定义源与非法源按同一护栏处理，顺序稳定', () {
      const custom = FeedSource(
        name: '第三页',
        url: 'https://api.bilibili.com/x/web-interface/popular?ps=50&pn=3',
        custom: true,
      );
      final out = mergeWithDefaults([defs[0], custom], <String>{});
      expect(out[1].url, custom.url);
      expect(out.last.url, defs.last.url);
      expect(out.length, defs.length + 1);
    });

    test('迁移后 seen 集合＝全部默认源 URL（下次启动不再补）', () {
      final out = mergeWithDefaults([defs[0]], <String>{});
      final seen = out.where((e) => !e.custom).map((e) => e.url).toSet();
      final again = mergeWithDefaults(out.where((e) => e.url != defs[1].url).toList(), seen);
      expect(again.any((e) => e.url == defs[1].url), false);
    });
  });

  group('应用内清理缓存（源码护栏）', () {
    final s = _read('lib/screens/resources_screen.dart');

    test('有可见入口、清临时帧/图片缓存/素材缓存，不动用户配置', () {
      expect(s, contains('清理缓存'));
      expect(s, contains('_clearCache('));
      expect(s, contains('prefs.remove(_kFeedCache)'));
      expect(s, contains('imageCache.clear()'));
      expect(s, contains('ocr_frames'));
      expect(s, contains('getTemporaryDirectory'));
      for (final k in [
        'remove(_kSourcesCache)',
        'remove(_kCustomCache)',
        'remove(_kImportedCache)',
        'remove(_kKeywordsCache)',
        'remove(_kSubsOnlyCache)',
      ]) {
        expect(s.contains(k), false, reason: '清缓存误删用户配置：$k');
      }
    });

    test('一次性迁移键与纯函数在页面真接上', () {
      expect(s, contains('resource_seen_defaults_v1'));
      expect(s, contains('_kSeenDefaults'));
      expect(s, contains('mergeWithDefaults('));
      expect(_read('lib/resource_sources.dart'), contains('List<FeedSource> mergeWithDefaults('));
    });
  });
}
