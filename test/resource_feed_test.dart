// 资源素材流纯函数测试：可用性护栏（真单条链接）、B站可达源解析、自定义源、缓存编解码。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/resource_feed.dart';

void main() {
  group('isImportableUrl 只认真单条，不认频道/搜索/官网首页', () {
    test('正值：B站单条 / YouTube 单条 / 音视频直链 / 裸 BV 号', () {
      expect(isImportableUrl('https://www.bilibili.com/video/BV1xx411c7mD'), true);
      expect(isImportableUrl('https://www.bilibili.com/video/BV1xx411c7mD?p=2'), true);
      expect(isImportableUrl('https://www.youtube.com/watch?v=abcdefghijk'), true);
      expect(isImportableUrl('https://youtu.be/abcdefghijk'), true);
      expect(isImportableUrl('https://example.com/lesson01.mp3'), true);
      expect(isImportableUrl('https://example.com/lesson01.mp4'), true);
      expect(isImportableUrl('https://example.com/live.m3u8'), true);
      expect(isImportableUrl('BV1xx411c7mD'), true);
    });

    test('负值：频道页 / 搜索页 / 个人空间 / 官网首页 / 空串', () {
      expect(isImportableUrl('https://www.youtube.com/@TED/videos'), false);
      expect(isImportableUrl('https://www.youtube.com/@bbclearningenglish/videos'), false);
      expect(isImportableUrl('https://space.bilibili.com/640387361'), false);
      expect(isImportableUrl('https://search.bilibili.com/all?keyword=BBC'), false);
      expect(isImportableUrl('https://www.ted.com/talks'), false);
      expect(isImportableUrl('https://www.bbc.com/news'), false);
      expect(isImportableUrl('https://www.voanews.com/'), false);
      expect(isImportableUrl('https://www.npr.org/podcasts'), false);
      expect(isImportableUrl(''), false);
      expect(isImportableUrl('随便一段文字'), false);
    });
  });

  group('normalizeCustomUrl 自定义源', () {
    test('裸 BV 号补齐成单条链接', () {
      expect(normalizeCustomUrl('BV1xx411c7mD'),
          'https://www.bilibili.com/video/BV1xx411c7mD');
    });
    test('整段分享文字里抠出真单条', () {
      expect(normalizeCustomUrl('看看这个 https://www.bilibili.com/video/BV1xx411c7mD 不错'),
          'https://www.bilibili.com/video/BV1xx411c7mD');
    });
    test('mp3 直链原样返回', () {
      expect(normalizeCustomUrl('https://example.com/lesson01.mp3'),
          'https://example.com/lesson01.mp3');
    });
    test('频道页/官网首页一律拒绝（不许再进假链接）', () {
      expect(normalizeCustomUrl('https://www.youtube.com/@TED/videos'), isNull);
      expect(normalizeCustomUrl('https://space.bilibili.com/640387361'), isNull);
      expect(normalizeCustomUrl('https://www.ted.com/talks'), isNull);
      expect(normalizeCustomUrl(''), isNull);
    });
  });

  group('parseBiliFeed 解析实测可达端点结构', () {
    const sample = '''
    {"code":0,"data":{"list":[
      {"bvid":"BV1aa411c7mD","title":"TED 演讲：如何学好英语","pic":"http://i1.hdslb.com/bfs/archive/a.jpg",
       "tname":"校园学习","pubdate":1765948800,"desc":"精听素材","owner":{"name":"英语君"},
       "duration":570,"stat":{"view":295667}},
      {"bvid":"BV1bb411c7mE","title":"日常口语 30 句","pic":"http://i0.hdslb.com/bfs/archive/b.jpg",
       "pubdate":1765862400,"desc":"","owner":{"name":"口语酱"}},
      {"bvid":"","title":"没有编号的坏行","pic":"x"},
      {"bvid":"BAD","title":"编号不合法的坏行","pic":"x"}
    ]}}
    ''';

    test('只留 bvid 合法的真单条，字段齐全', () {
      final items = parseBiliFeed(sample, source: 'B站热门');
      expect(items.length, 2);
      expect(items.first.title, 'TED 演讲：如何学好英语');
      expect(items.first.url, 'https://www.bilibili.com/video/BV1aa411c7mD');
      expect(items.first.cover, 'http://i1.hdslb.com/bfs/archive/a.jpg');
      expect(items.first.source, contains('校园学习'));
      expect(items.first.source, contains('英语君'));
      expect(items.first.publishedAt, 1765948800 * 1000);
      // 2026-12-17 实测 B站 popular 真实返回的 duration / stat.view 要能进模型。
      expect(items.first.durationSec, 570);
      expect(items.first.viewCount, 295667);
      expect(items.last.durationSec, 0);
      expect(items.last.viewCount, 0);
      expect(items.every(isImportableUrlOfItem), true);
    });

    test('坏 JSON / 缺 data.list / code 非 0 都返回空，不抛异常', () {
      expect(parseBiliFeed('不是 json'), isEmpty);
      expect(parseBiliFeed('{"data":{"list":null}}'), isEmpty);
      expect(parseBiliFeed('{"code":-352,"message":"风控"}'), isEmpty);
      expect(parseBiliFeed('[]'), isEmpty);
    });
  });

  group('英语相关筛选', () {
    test('命中英语学习关键词', () {
      expect(englishRelatedTitle('TED 演讲：如何学好英语'), true);
      expect(englishRelatedTitle('BBC 听力精讲'), true);
      expect(englishRelatedTitle('IELTS 口语练习'), true);
      expect(englishRelatedTitle('四六级单词'), true);
      expect(englishRelatedTitle('English Grammar 101'), true);
    });
    test('无关标题不命中（含实测误命中的考研政治/数学）', () {
      expect(englishRelatedTitle('原神新版本实况'), false);
      expect(englishRelatedTitle('今日美食探店'), false);
      expect(englishRelatedTitle('27考研政治——分析题抄材料教程！'), false);
      expect(englishRelatedTitle('考研数学最后一观'), false);
    });
    test('命中不足 5 条时用其他条目补齐，相关条目排前面，绝不只剩一条', () {
      final all = [
        ResourceItem(title: '游戏实况', url: 'https://www.bilibili.com/video/BV1aa411c7mD', source: 's'),
        ResourceItem(title: '美食探店', url: 'https://www.bilibili.com/video/BV1bb411c7mE', source: 's'),
        ResourceItem(title: 'TED 英语演讲', url: 'https://www.bilibili.com/video/BV1cc411c7mF', source: 's'),
        ResourceItem(title: '今日新闻', url: 'https://www.bilibili.com/video/BV1dd411c7mG', source: 's'),
      ];
      final picked = selectFeedItems(all, limit: 20);
      expect(picked.length, 4);
      expect(picked.first.title, 'TED 英语演讲');
      expect(selectFeedItems(all, limit: 2).length, 2);
    });

    test('命中足够时只留相关条目', () {
      final all = List.generate(
        6,
        (i) => ResourceItem(
          title: '英语听力 $i',
          url: 'https://www.bilibili.com/video/BV1aa411c7m$i',
          source: 's',
        ),
      );
      final picked = selectFeedItems(all, limit: 30);
      expect(picked.length, 6);
      expect(picked.every((e) => e.title.contains('英语')), true);
    });
  });

  group('缓存编解码', () {
    test('往返保留字段，坏数据返回空不抛异常', () {
      final items = [
        ResourceItem(
          title: '一条素材',
          url: 'https://www.bilibili.com/video/BV1aa411c7mD',
          source: 'B站热门',
          cover: 'http://x/a.jpg',
          note: '说明',
          publishedAt: 1765948800000,
        ),
      ];
      final items2 = [
        items.first,
        ResourceItem(
          title: '带时长',
          url: 'https://www.bilibili.com/video/BV1bb411c7mE',
          durationSec: 570,
          viewCount: 295667,
        ),
      ];
      final back = decodeItems(encodeItems(items2));
      expect(back.length, 2);
      expect(back.first.title, '一条素材');
      expect(back.first.url, items.first.url);
      expect(back.first.publishedAt, items.first.publishedAt);
      expect(back.last.durationSec, 570);
      expect(back.last.viewCount, 295667);
      expect(decodeItems('坏 json'), isEmpty);
      expect(decodeItems(null), isEmpty);
      expect(decodeItems('[{"title":"缺字段"}]'), isEmpty);
    });
  });
}

bool isImportableUrlOfItem(ResourceItem item) => isImportableUrl(item.url);
