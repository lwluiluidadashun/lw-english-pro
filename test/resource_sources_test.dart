// 源可编辑、关键词订阅、时长/播放/耗时格式化的纯函数测试（先红后绿）。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/resource_feed.dart';
import 'package:engpro/resource_sources.dart';
import 'package:engpro/resources.dart';

void main() {
  group('isValidFeedUrl 只收同类匿名可达接口', () {
    test('正值：B站匿名 web-interface 端点', () {
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/popular?ps=50&pn=1'), true);
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/ranking/v2?rid=36&type=all'), true);
      expect(isValidFeedUrl('https://api.bilibili.com/x/web-interface/popular?ps=50&pn=2'), true);
    });

    test('负值：WBI 签名/空间接口/境外源/普通网页/http/空串', () {
      expect(isValidFeedUrl('https://api.bilibili.com/x/space/wbi/arc/search'), false);
      expect(isValidFeedUrl('https://api.bilibili.com/x/space/arc/search'), false);
      expect(isValidFeedUrl('http://api.bilibili.com/x/web-interface/popular'), false);
      expect(isValidFeedUrl('https://www.bilibili.com/video/BV1xx411c7mD'), false);
      expect(isValidFeedUrl('https://www.youtube.com/feeds/videos.xml'), false);
      expect(isValidFeedUrl('https://podcasts.files.bbci.co.uk/p05hw4bq.rss'), false);
      expect(isValidFeedUrl('随便一段文字'), false);
      expect(isValidFeedUrl(''), false);
    });

    test('normalizeFeedUrl 去空白后过同一护栏', () {
      expect(normalizeFeedUrl('  https://api.bilibili.com/x/web-interface/popular?ps=50&pn=3  '),
          'https://api.bilibili.com/x/web-interface/popular?ps=50&pn=3');
      expect(normalizeFeedUrl('https://www.ted.com/talks/rss'), isNull);
    });
  });

  group('FeedSource 默认源 / 编解码 / 去重', () {
    test('默认源来自实测可达常量且全部启用', () {
      final def = defaultSources();
      // 两条 feed 端点 + 一条匿名搜索端点 + 一条自域开放素材（结构不同，单独常量）。
      expect(def.length, kBuiltInFeedUrls.length + 2);
      expect(def.map((e) => e.url).take(kBuiltInFeedUrls.length).toList(), kBuiltInFeedUrls);
      expect(def[2].url, kBuiltInSearchFeedUrl);
      expect(def.last.url, kBuiltInOpenFeedUrl);
      expect(def.every((e) => e.enabled), true);
      expect(def.every((e) => !e.custom), true);
      expect(def.first.name, isNotEmpty);
    });

    test('往返保留启用状态与自定义标记，非法源被丢弃', () {
      final list = [
        ...defaultSources(),
        FeedSource(name: '第三页', url: 'https://api.bilibili.com/x/web-interface/popular?ps=50&pn=3', custom: true),
        FeedSource(name: '坏源', url: 'https://www.ted.com/talks/rss', custom: true),
      ];
      list[1] = list[1].copyWith(enabled: false);
      final back = decodeSources(encodeSources(list));
      expect(back.length, 5);
      expect(back[1].enabled, false);
      expect(back.last.name, '第三页');
      expect(back.last.custom, true);
      expect(back.any((e) => e.url.contains('ted.com')), false);
    });

    test('坏缓存回落默认源，不返回空白页', () {
      expect(decodeSources('坏 json').length, defaultSources().length);
      expect(decodeSources(null).length, defaultSources().length);
      expect(decodeSources('[]'), isNotEmpty);
    });

    test('mergeSources 按 url 去重且保留顺序', () {
      final merged = mergeSources([
        ...defaultSources(),
        defaultSources().first.copyWith(name: '重复源'),
      ]);
      expect(merged.length, defaultSources().length);
      expect(merged.first.name, defaultSources().first.name);
    });
  });

  group('关键词订阅', () {
    test('normalizeKeywords 去空、去重、限量', () {
      // 去重大小写不敏感（matchesSubscription 也是不区分大小写）。
      expect(normalizeKeywords(['TED', ' ted ', '', '雅思', '雅思']), ['TED', '雅思']);
      expect(normalizeKeywords(List.generate(30, (i) => 'k$i')).length, 12);
    });

    test('matchesSubscription 命中标题或说明，大小写不敏感', () {
      final item = ResourceItem(
        title: 'TED 英语演讲',
        url: 'https://www.bilibili.com/video/BV1aa411c7mD',
        note: '精听素材',
      );
      expect(matchesSubscription(item, ['ted']), true);
      expect(matchesSubscription(item, ['精听']), true);
      expect(matchesSubscription(item, ['雅思']), false);
      expect(matchesSubscription(item, []), false);
    });

    test('applySubscriptions 订阅命中的排前面，且不打乱剩余顺序', () {
      final items = [
        ResourceItem(title: '游戏实况', url: 'https://www.bilibili.com/video/BV1aa411c7mD'),
        ResourceItem(title: 'TED 演讲', url: 'https://www.bilibili.com/video/BV1bb411c7mE'),
        ResourceItem(title: '美食探店', url: 'https://www.bilibili.com/video/BV1cc411c7mF'),
        ResourceItem(title: '雅思口语', url: 'https://www.bilibili.com/video/BV1dd411c7mG'),
      ];
      final picked = applySubscriptions(items, ['ted', '雅思']);
      expect(picked.length, 4);
      expect(picked[0].title, 'TED 演讲');
      expect(picked[1].title, '雅思口语');
      expect(picked[2].title, '游戏实况');
      expect(picked[3].title, '美食探店');
    });
  });

  group('显示格式化（字段来自实测返回的 duration / stat.view）', () {
    test('formatDuration', () {
      expect(formatDuration(570), '09:30');
      expect(formatDuration(65), '01:05');
      expect(formatDuration(3723), '1:02:03');
      expect(formatDuration(0), '');
      expect(formatDuration(-1), '');
    });

    test('formatViews', () {
      expect(formatViews(295667), '29.6万');
      expect(formatViews(1234), '1234');
      expect(formatViews(0), '');
    });

    test('formatElapsed 带每句耗时，句数为 0 只给总耗时', () {
      expect(formatElapsed(12300, 30), contains('12.3'));
      expect(formatElapsed(12300, 30), contains('0.4'));
      expect(formatElapsed(12300, 0), contains('12.3'));
      expect(formatElapsed(12300, 0), isNot(contains('秒/句')));
    });
  });
}
