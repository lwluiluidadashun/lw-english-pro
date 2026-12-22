// 资源页接入护栏：旧 11 条假书签不许回来，新链路必须真接上。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('假链接清零', () {
    test('resources.dart 与资源页不含任何旧假链接域名', () {
      final src = _read('lib/resources.dart') + _read('lib/screens/resources_screen.dart');
      const fakes = [
        '@TED/videos',
        '@bbclearningenglish',
        '@VOALearningEnglish',
        'space.bilibili.com',
        'search.bilibili.com',
        'ted.com/talks',
        'ed.ted.com',
        'bbc.com/news',
        'voanews.com',
        'npr.org/podcasts',
        'feeds.acast.com',
        'podcasts.files.bbci.co.uk',
      ];
      for (final f in fakes) {
        expect(src.contains(f), false, reason: '假链接又回来了: $f');
      }
    });
  });

  group('本地优先 + 真单条链路', () {
    test('资源页有本地导入入口、自定义源、可达源拉取与缓存', () {
      final s = _read('lib/screens/resources_screen.dart');
      expect(s, contains('本地导入'));
      expect(s, contains('onGoLibrary'));
      expect(s, contains('normalizeCustomUrl('));
      expect(s, contains('parseBiliFeed('));
      expect(s, contains('SharedPreferences'));
      expect(s, contains('LinkImportSheet(initialUrl:'));
    });

    test('主导航把资料库跳转回调传进资源页', () {
      final m = _read('lib/main.dart');
      expect(m, contains('ResourcesScreen('));
      expect(m, contains('onGoLibrary'));
    });

    test('每条内置源都过可用性护栏', () {
      final s = _read('lib/resource_feed.dart');
      expect(s, contains('isImportableUrl(url)'));
      expect(s, contains('DownloadService.bilibiliIdFromUrl'));
    });

    test('源可编辑链路真接上：页面用源列表拉取、源护栏来自纯函数层', () {
      final s = _read('lib/screens/resources_screen.dart');
      expect(s, contains('decodeSources('));
      expect(s, contains('encodeSources('));
      expect(s, contains('normalizeFeedUrl('));
      expect(s, contains('applySubscriptions('));
      expect(s, contains('formatDuration('));
      expect(s, contains('for (final src in _sources'));
      final p = _read('lib/resource_sources.dart');
      expect(p, contains("uri.host != 'api.bilibili.com'"));
      expect(p, contains("uri.path.contains('/wbi/')"));
    });

    test('在线/端侧解析链路上有耗时统计，速度可真机量', () {
      final s = _read('lib/screens/player_screen.dart');
      expect(s, contains('Stopwatch()'));
      expect(s, contains('formatElapsed('));
    });
  });
}
