/// 资源源可编辑、关键词订阅、显示格式化的纯函数层。
/// 只做计算，不碰 IO / UI；源是否可达由实测决定，不引入境外或需签名的接口。
library;

import 'dart:convert';

import 'resource_feed.dart';
import 'resources.dart';

export 'learning.dart' show formatElapsed;

/// 唯一的例外白名单：`wbi/search/type` 实测匿名可达（2026-12-17，5/5 code=0、20 条/页），
/// 但返回结构是 data.result，必须由 parseBiliSearch 分流解析，不是普通 feed。
bool isSearchFeedUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null && uri.path == '/x/web-interface/wbi/search/type';
}

/// 只认 video 类型 + 非空关键词的搜索 URL，避免把任意 /wbi/ 端点放进来。
bool _isValidSearchQuery(Uri uri) =>
    uri.queryParameters['search_type'] == 'video' &&
    (uri.queryParameters['keyword'] ?? '').trim().isNotEmpty;

/// 由关键词构造搜索源（关键词现编码，走同一护栏）。
String buildSearchFeedUrl(String keyword) =>
    'https://api.bilibili.com/x/web-interface/wbi/search/type'
    '?search_type=video&keyword=${Uri.encodeComponent(keyword.trim())}&page=1';

/// 开放素材源：只认自域下载页的 /feed/*.json，由 parseGenericFeed 解析。
/// 白名单限定到我们自己可控的域，不引入任意第三方 RSS，从源头堵死假链接。
bool isOpenFeedUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme != 'https') return false;
  if (uri.host != kOpenFeedHost) return false;
  return uri.path.startsWith('/feed/') && uri.path.endsWith('.json');
}

/// 自定义源护栏：B站匿名 web-interface 端点 + 自域受控 feed。
/// WBI 签名(/wbi/)、空间(/space/)接口匿名会 -352/-799；境外源实测全超时。
/// 这不是「任意 RSS 都能解析」的承诺——两路解析口径分别是
/// parseBiliFeed 的 data.list + bvid 与 parseGenericFeed 的 items。
bool isValidFeedUrl(String url) {
  final u = url.trim();
  if (u.isEmpty || u.length > 300) return false;
  final uri = Uri.tryParse(u);
  if (uri == null || uri.scheme != 'https') return false;
  if (uri.host == kOpenFeedHost) return isOpenFeedUrl(u);
  if (uri.host != 'api.bilibili.com') return false;
  if (!uri.path.startsWith('/x/web-interface/')) return false;
  if (isSearchFeedUrl(u)) return _isValidSearchQuery(uri);
  if (uri.path.contains('/wbi/') || uri.path.contains('/space/')) return false;
  return true;
}

String? normalizeFeedUrl(String raw) {
  final u = raw.trim();
  return isValidFeedUrl(u) ? u : null;
}

/// 资源源条目。enabled 让用户可停用偶发风控的源；custom 标记是否自建（可删）。
class FeedSource {
  final String name;
  final String url;
  final bool enabled;
  final bool custom;

  const FeedSource({
    required this.name,
    required this.url,
    this.enabled = true,
    this.custom = false,
  });

  FeedSource copyWith({String? name, String? url, bool? enabled, bool? custom}) => FeedSource(
        name: name ?? this.name,
        url: url ?? this.url,
        enabled: enabled ?? this.enabled,
        custom: custom ?? this.custom,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'url': url,
        'enabled': enabled,
        'custom': custom,
      };

  static FeedSource? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final url = (raw['url'] ?? '').toString();
    if (!isValidFeedUrl(url)) return null;
    return FeedSource(
      name: (raw['name'] ?? '').toString().trim().isEmpty
          ? '自定义源'
          : (raw['name'] ?? '').toString().trim(),
      url: url,
      enabled: raw['enabled'] != false,
      custom: raw['custom'] == true,
    );
  }
}

/// 默认源＝实测可达的匿名端点；名字给页面显示用。
/// 第三条是搜索源（data.result），第四条是自域受控开放素材（items），
/// _refresh 分别按 isSearchFeedUrl / isOpenFeedUrl 分流解析。
/// 新增内置源靠 mergeWithDefaults 的一次性迁移落到存量用户，不复活删过的源。
List<FeedSource> defaultSources() => [
      FeedSource(name: 'B站热门', url: kBuiltInFeedUrls[0]),
      FeedSource(name: '知识区排行', url: kBuiltInFeedUrls[1]),
      FeedSource(name: '英语搜索', url: kBuiltInSearchFeedUrl),
      FeedSource(name: '开放素材', url: kBuiltInOpenFeedUrl),
    ];

/// 覆盖安装后「新增内置源」的一次性迁移。
///
/// [seenDefaultUrls] 累积记录本 App 已经向用户展示过的内置源 URL：用户主动删除/停用的
/// 内置源一定在 seen 里，所以不会被复活；saved 里的启停状态与自定义源一律保留。
/// 只补「从未见过且当前列表里也没有」的默认源，追加在末尾，不改用户已有顺序。
List<FeedSource> mergeWithDefaults(List<FeedSource> saved, Set<String> seenDefaultUrls) {
  final existing = saved.map((e) => e.url).toSet();
  final added = <FeedSource>[];
  for (final d in defaultSources()) {
    if (seenDefaultUrls.contains(d.url)) continue;
    if (!existing.add(d.url)) continue;
    added.add(d);
  }
  return mergeSources([...saved, ...added]);
}

/// 按 url 去重，保留先出现的（用户自定义不改内置源顺序）。
List<FeedSource> mergeSources(List<FeedSource> sources) {
  final seen = <String>{};
  final out = <FeedSource>[];
  for (final s in sources) {
    if (!isValidFeedUrl(s.url) || !seen.add(s.url)) continue;
    out.add(s);
  }
  return out;
}

String encodeSources(List<FeedSource> sources) =>
    json.encode(sources.map((e) => e.toJson()).toList());

/// 坏缓存 / 空缓存一律回落默认源，绝不返回空白页。
List<FeedSource> decodeSources(String? raw) {
  if (raw == null || raw.isEmpty) return defaultSources();
  try {
    final decoded = json.decode(raw);
    if (decoded is! List) return defaultSources();
    final out = decoded.map(FeedSource.fromJson).whereType<FeedSource>().toList();
    return out.isEmpty ? defaultSources() : mergeSources(out);
  } catch (_) {
    return defaultSources();
  }
}

/// 关键词订阅：去空、去重、限量 12 个（纯本地筛选，不需要新接口）。
List<String> normalizeKeywords(List<String> raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final k in raw) {
    final t = k.trim();
    if (t.isEmpty || !seen.add(t.toLowerCase())) continue;
    out.add(t);
    if (out.length >= 12) break;
  }
  return out;
}

bool matchesSubscription(ResourceItem item, List<String> keywords) {
  if (keywords.isEmpty) return false;
  final t = '${item.title} ${item.note} ${item.source}'.toLowerCase();
  return keywords.any((k) => t.contains(k.toLowerCase()));
}

/// 订阅命中排前面，其余保持原顺序（不删条目，避免筛成空白页）。
List<ResourceItem> applySubscriptions(List<ResourceItem> items, List<String> keywords) {
  if (keywords.isEmpty) return items;
  final hit = <ResourceItem>[];
  final rest = <ResourceItem>[];
  for (final e in items) {
    (matchesSubscription(e, keywords) ? hit : rest).add(e);
  }
  return [...hit, ...rest];
}

/// duration 是 B站实测返回的秒数（如 570）。
String formatDuration(int sec) {
  if (sec <= 0) return '';
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

String formatViews(int n) {
  if (n <= 0) return '';
  if (n < 10000) return '$n';
  return '${(n / 10000).toStringAsFixed(1)}万';
}

