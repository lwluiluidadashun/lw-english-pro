// 开放素材源（v2.13.0）：自域受控 feed + 通用解析。
// 护栏锁的是「能被现有下载链路真导入」，不是「URL 长得像链接」（12-17 假链接教训）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/resource_feed.dart';
import 'package:engpro/resource_sources.dart';
import 'package:engpro/resources.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  const demoMedia = 'https://engpro-download.app.workbuddy.host/feed/demo.mp4';
  const demoBili = 'https://www.bilibili.com/video/BV1xx411c7mD';

  group('开放素材源护栏：只放行自域 /feed/*.json', () {
    test('正值：内置开放源 + 同域其它 json', () {
      expect(isValidFeedUrl(kBuiltInOpenFeedUrl), true);
      expect(isOpenFeedUrl(kBuiltInOpenFeedUrl), true);
      expect(isValidFeedUrl('https://engpro-download.app.workbuddy.host/feed/librivox.json'), true);
    });

    test('内置开放源必须带 sharecode：静态站对不带分享码的路径一律 403「链接不完整」', () {
      // 15:02 线上回读实证：/feed/open_materials.json 403，带 ?sharecode= 才 200。
      // 网关按 URL 拦截，与 UA/Referer 无关；App 内 _refresh 也走这条 URL。
      expect(Uri.parse(kBuiltInOpenFeedUrl).queryParameters['sharecode'], 'TZL2ZFQEYA');
      expect(isOpenFeedUrl(kBuiltInOpenFeedUrl), isTrue);
      expect(isValidFeedUrl(kBuiltInOpenFeedUrl), isTrue);
    });

    test('负值：其它域、非 https、非 /feed/ 路径、非 .json、超长', () {
      expect(isValidFeedUrl('https://engpro-download.app.workbuddy.host/index.html'), false);
      expect(isValidFeedUrl('https://engpro-download.app.workbuddy.host/feed/x.txt'), false);
      expect(isValidFeedUrl('https://engpro-download.app.workbuddy.host/other/x.json'), false);
      expect(isValidFeedUrl('http://engpro-download.app.workbuddy.host/feed/x.json'), false);
      expect(isValidFeedUrl('https://evil.example.com/feed/x.json'), false);
      expect(isValidFeedUrl('https://www.youtube.com/feeds/videos.xml'), false);
      expect(isValidFeedUrl('https://${'a' * 300}.com/feed/x.json'), false);
      expect(isOpenFeedUrl(kBuiltInFeedUrls[0]), false);
    });

    test('旧护栏不回归：B站端点与唯一搜索白名单照旧', () {
      expect(isValidFeedUrl(kBuiltInFeedUrls[0]), true);
      expect(isValidFeedUrl(kBuiltInFeedUrls[1]), true);
      expect(isValidFeedUrl(kBuiltInSearchFeedUrl), true);
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd?ps=10'), false);
    });
  });

  group('parseGenericFeed 复用 ResourceItem.fromJson 的可用性判定', () {
    test('正值：字段映射、许可 note、时长/时间/来源', () {
      final body = '''
      {"items":[
        {"title":"英语朗读演示","url":"$demoMedia","source":"自域素材",
         "note":"公共领域 / 自录演示","durationSec":42,"publishedAt":1734163200000,"viewCount":7},
        {"title":"B站单条","url":"$demoBili","source":"B站"}
      ]}''';
      final items = parseGenericFeed(body, source: '开放素材');
      expect(items.length, 2);
      expect(items[0].title, '英语朗读演示');
      expect(items[0].url, demoMedia);
      expect(items[0].note, contains('公共领域'));
      expect(items[0].durationSec, 42);
      expect(items[0].publishedAt, 1734163200000);
      expect(items[0].viewCount, 7);
      expect(items[1].url, demoBili);
    });

    test('负值：坏 JSON / 非 items 结构 / 空标题 / 不可导入 URL 一律过滤', () {
      expect(parseGenericFeed('不是 json'), isEmpty);
      expect(parseGenericFeed('{"data":{"list":[]}}'), isEmpty);
      expect(parseGenericFeed('{"items":"oops"}'), isEmpty);
      final body = '{"items":['
          '{"title":"","url":"$demoMedia"},'
          '{"title":"官网首页","url":"https://www.ted.com/"},'
          '{"title":"频道页","url":"https://www.youtube.com/@TED"},'
          '{"title":"缺 url"},'
          '{"title":"可用条目","url":"$demoMedia"}'
          ']}';
      final items = parseGenericFeed(body);
      expect(items.length, 1);
      expect(items.single.title, '可用条目');
    });

    test('source 缺省时回落到传入的源名', () {
      final items = parseGenericFeed('{"items":[{"title":"X","url":"$demoMedia"}]}', source: '开放素材');
      expect(items.single.source, '开放素材');
    });
  });

  group('内置源与一次性迁移', () {
    test('defaultSources 含开放素材源，且每条都过护栏', () {
      final defs = defaultSources();
      expect(defs.length, 4);
      expect(defs.any((e) => e.url == kBuiltInOpenFeedUrl), isTrue);
      expect(defs.every((e) => isValidFeedUrl(e.url)), isTrue);
    });

    test('用户删掉开放源后 mergeWithDefaults 不复活', () {
      final defs = defaultSources();
      final seen = defs.map((e) => e.url).toSet();
      final saved = defs.where((e) => e.url != kBuiltInOpenFeedUrl).toList();
      final out = mergeWithDefaults(saved, seen);
      expect(out.any((e) => e.url == kBuiltInOpenFeedUrl), isFalse);
    });
  });

  group('开放素材排在源列表末尾也不能被 30 条上限截掉', () {
    test('40+ 条英语向条目里，20 条开放素材全部保留', () {
      final all = <ResourceItem>[];
      for (var i = 0; i < 25; i++) {
        all.add(ResourceItem(
          title: '英语精听 $i',
          url: 'https://www.bilibili.com/video/BV1xx411c7m$i',
          note: 'B站',
        ));
      }
      for (var i = 0; i < 20; i++) {
        all.add(ResourceItem(
          title: 'LibriVox chapter $i',
          url: 'https://engpro-download.app.workbuddy.host/feed/c$i.mp3',
          source: '开放素材',
          note: '公共领域 · English 有声书 · LibriVox',
        ));
      }
      final out = selectFeedItems(all);
      expect(out.where((e) => e.source == '开放素材').length, 20,
          reason: '开放素材源在 _sources 末尾，不能被 selectFeedItems 的 limit 截掉');
    });
  });

  group('资源页真接上开放源分流', () {
    test('_refresh 按 isOpenFeedUrl 分流到 parseGenericFeed', () {
      final s = _read('lib/screens/resources_screen.dart');
      expect(s, contains('isOpenFeedUrl('));
      expect(s, contains('parseGenericFeed('));
      expect(s, contains('parseBiliFeed(')); // 旧链路保留
    });
  });
}
