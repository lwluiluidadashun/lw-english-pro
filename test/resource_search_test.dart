// 资源页「搜索：英语没有资源」修补的测试（先红后绿）。
// 目标：内置一条实测可达的 B站搜索源，本地条目搜不到时再走在线搜索补真单条。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/resource_feed.dart';
import 'package:engpro/resource_sources.dart';
import 'package:engpro/resources.dart';

void main() {
  const searchSample = r'''
  {"code":0,"data":{"seid":"x","page":1,"pagesize":20,"numResults":1000,"result":[
    {"bvid":"BV1u1pq62EMv","title":"【慢速<em class=\"keyword\">英语</em>播客】沉浸式日常对话",
     "pic":"//i2.hdslb.com/bfs/archive/a.jpg","duration":"2867:3","pubdate":1792058400,
     "description":"中英对照文本+配套音频","author":"YouTube口语精选","typename":"知识",
     "play":1765430,"tag":"英语听力,英语"},
    {"bvid":"BV1GYsV6sE7r","title":"【全58集】刘晓燕初中<em class=\"keyword\">英语</em>语法",
     "pic":"//i0.hdslb.com/bfs/archive/b.jpg","duration":"22:17","pubdate":1794663258,
     "description":"","author":"英语君","typename":"校园学习","play":437808},
    {"bvid":"","title":"柴荣老师28考研英语全年班","pic":"//x/c.jpg","duration":"17:23"},
    {"bvid":"BAD","title":"编号不合法","pic":"//x/d.jpg","duration":"17:23"}
  ]}}
  ''';

  group('parseBiliSearch：搜索接口的 data.result', () {
    test('只留 bvid 合法的真单条，剥高亮、补 pic 协议、字段映射', () {
      final items = parseBiliSearch(searchSample, source: 'B站搜索');
      expect(items.length, 2);
      final first = items.first;
      expect(first.title, '【慢速英语播客】沉浸式日常对话');
      expect(first.url, 'https://www.bilibili.com/video/BV1u1pq62EMv');
      expect(first.cover, 'https://i2.hdslb.com/bfs/archive/a.jpg');
      expect(first.note, '中英对照文本+配套音频');
      expect(first.source, contains('YouTube口语精选'));
      expect(first.publishedAt, 1792058400 * 1000);
      expect(first.viewCount, 1765430);
      expect(items.every((e) => isImportableUrl(e.url)), true);
    });

    test('duration 是「分:秒」字符串，单条正常解析，合集/异常值不显示时长', () {
      final items = parseBiliSearch(searchSample);
      // 2867:3 = 47 小时级合集，不按单条时长显示（合集保护）。
      expect(items.first.durationSec, 0);
      expect(items.first.source, contains('合集'));
      expect(items.last.durationSec, 22 * 60 + 17);
      expect(formatDuration(items.last.durationSec), '22:17');
    });

    test('坏 JSON / code 非 0 / 缺 result / 空串都返回空，不抛异常', () {
      expect(parseBiliSearch('不是 json'), isEmpty);
      expect(parseBiliSearch('{"code":-352,"message":"风控"}'), isEmpty);
      expect(parseBiliSearch('{"code":0,"data":{}}'), isEmpty);
      expect(parseBiliSearch('{"code":0,"data":{"result":[]}}'), isEmpty);
      expect(parseBiliSearch('[]'), isEmpty);
    });
  });

  group('搜索源精确白名单（不再一律拒 /wbi/）', () {
    test('内置搜索源合法，且 search_type=video、keyword 非空', () {
      expect(isSearchFeedUrl(kBuiltInSearchFeedUrl), true);
      expect(isValidFeedUrl(kBuiltInSearchFeedUrl), true);
      expect(Uri.parse(kBuiltInSearchFeedUrl).queryParameters['keyword'], '英语');
      expect(Uri.parse(kBuiltInSearchFeedUrl).queryParameters['search_type'], 'video');
    });

    test('buildSearchFeedUrl 编码关键词并过同一护栏', () {
      final u = buildSearchFeedUrl(' 雅思 口语 ');
      expect(Uri.parse(u).queryParameters['keyword'], '雅思 口语');
      expect(isValidFeedUrl(u), true);
      expect(isSearchFeedUrl(u), true);
      expect(isValidFeedUrl(buildSearchFeedUrl('')), false);
    });

    test('负值：其他 /wbi/ 端点、空间接口、缺 search_type、缺 keyword、境外', () {
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/wbi/search/type?keyword=英语'), false);
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/wbi/search/type?search_type=video'), false);
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/wbi/search/type?search_type=bangumi&keyword=英语'), false);
      expect(isValidFeedUrl('https://api.bilibili.com/x/space/wbi/arc/search'), false);
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd?ps=10'), false);
      expect(isValidFeedUrl('https://www.youtube.com/feeds/videos.xml'), false);
    });
  });

  group('defaultSources 带上实测可达的英语搜索源', () {
    test('默认源 = 两条 feed + 一条搜索 + 一条开放素材，全部过护栏', () {
      final def = defaultSources();
      expect(def.length, kBuiltInFeedUrls.length + 2);
      expect(def[2].url, kBuiltInSearchFeedUrl);
      expect(def.last.url, kBuiltInOpenFeedUrl);
      expect(isOpenFeedUrl(def.last.url), true);
      expect(def.where((e) => isSearchFeedUrl(e.url)).length, 1);
      expect(def.every((e) => isValidFeedUrl(e.url)), true);
      expect(def.every((e) => e.enabled), true);
    });

    test('搜索源与开放源往返编码不丢（不再被护栏当非法源丢弃）', () {
      final encoded = encodeSources(defaultSources());
      final back = decodeSources(encoded);
      expect(back.length, defaultSources().length);
      expect(back[2].url, kBuiltInSearchFeedUrl);
      expect(back.last.url, kBuiltInOpenFeedUrl);
    });
  });

  group('源码护栏：拉取与搜索都真接上', () {
    test('资源页按源类型分流解析，且搜索框无本地命中时发在线搜索', () {
      final s = File('lib/screens/resources_screen.dart').readAsStringSync();
      expect(s, contains('parseBiliSearch('));
      expect(s, contains('isSearchFeedUrl('));
      expect(s, contains('buildSearchFeedUrl('));
      expect(s, contains('isValidFeedUrl('));
    });
  });
}
