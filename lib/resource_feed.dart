/// 资源素材流纯函数层：只认「能直接下载的单条素材」，拒绝频道页/搜索页/官网首页。
/// 判定复用 DownloadService 的公开链接识别，不另立第二套口径。
library;

import 'dart:convert';

import 'download_service.dart';

class ResourceItem {
  final String title;
  final String url;
  final String source;
  final String cover;
  final String note;
  final int publishedAt;
  /// 2026-12-17 实测 B站 popular 返回 duration(秒) 与 stat.view；没有难度字段，不臆造。
  final int durationSec;
  final int viewCount;

  const ResourceItem({
    required this.title,
    required this.url,
    this.source = '',
    this.cover = '',
    this.note = '',
    this.publishedAt = 0,
    this.durationSec = 0,
    this.viewCount = 0,
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'url': url,
        'source': source,
        'cover': cover,
        'note': note,
        'publishedAt': publishedAt,
        'durationSec': durationSec,
        'viewCount': viewCount,
      };

  static ResourceItem? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final title = (raw['title'] ?? '').toString();
    final url = (raw['url'] ?? '').toString();
    if (title.isEmpty || !isImportableUrl(url)) return null;
    return ResourceItem(
      title: title,
      url: url,
      source: (raw['source'] ?? '').toString(),
      cover: (raw['cover'] ?? '').toString(),
      note: (raw['note'] ?? '').toString(),
      publishedAt: (raw['publishedAt'] as num?)?.toInt() ?? 0,
      durationSec: (raw['durationSec'] as num?)?.toInt() ?? 0,
      viewCount: (raw['viewCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 是否能被现有下载链路真正解析：
/// B站单条(BV/av)、YouTube 单条(watch/shorts/youtu.be)、音视频直链或裸 BV 号。
/// 频道页、搜索页、个人空间、官网首页一律 false——从源头堵死假链接。
bool isImportableUrl(String url) {
  final u = url.trim();
  if (u.isEmpty) return false;
  if (!u.startsWith('http://') && !u.startsWith('https://')) {
    return RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(u);
  }
  if (DownloadService.isBilibili(u)) {
    return DownloadService.bilibiliIdFromUrl(u) != null;
  }
  if (DownloadService.isYouTube(u)) {
    return RegExp(r'[?&]v=[\w-]{11}').hasMatch(u) ||
        RegExp(r'youtu\.be/[\w-]{11}').hasMatch(u) ||
        u.contains('/shorts/');
  }
  if (DownloadService.isHlsUrl(u) || DownloadService.isDirectMedia(u)) return true;
  return false;
}

/// 解析自域受控 feed（{"items":[...]}）。
/// 复用 ResourceItem.fromJson 的 isImportableUrl 判定：只有能被现有下载链路真导入的
/// 单条才留下，频道/首页/空标题/坏数据一律过滤；解析异常返回空列表，不抛异常。
/// 这是「文件即接口」的读方，源 URL 由 isValidFeedUrl 限死在自域 /feed/*.json。
List<ResourceItem> parseGenericFeed(String body, {String source = '开放素材'}) {
  try {
    final decoded = json.decode(body);
    if (decoded is! Map) return const [];
    final items = decoded['items'];
    if (items is! List) return const [];
    final out = <ResourceItem>[];
    for (final raw in items) {
      final it = ResourceItem.fromJson(raw);
      if (it == null) continue;
      out.add(it.source.isEmpty
          ? ResourceItem(
              title: it.title,
              url: it.url,
              source: source,
              cover: it.cover,
              note: it.note,
              publishedAt: it.publishedAt,
              durationSec: it.durationSec,
              viewCount: it.viewCount,
            )
          : it);
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// 自定义源输入：裸 BV 号补齐；整段分享文字抠出链接；不可导入的返回 null。
String? normalizeCustomUrl(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final bare = RegExp(r'^BV[0-9A-Za-z]{10}$').firstMatch(text);
  if (bare != null) return 'https://www.bilibili.com/video/${bare.group(0)}';
  final extracted = DownloadService.extractUrlFromText(text);
  if (!isImportableUrl(extracted)) return null;
  return extracted;
}

/// 解析 B站匿名可达端点（popular / ranking v2）的 data.list。
/// 只保留 bvid 合法、能真正导入的单条；坏数据返回空列表，不抛异常。
List<ResourceItem> parseBiliFeed(String body, {String source = 'B站'}) {
  try {
    final decoded = json.decode(body);
    if (decoded is! Map) return const [];
    final code = decoded['code'];
    if (code is num && code.toInt() != 0) return const [];
    final data = decoded['data'];
    final list = data is Map ? data['list'] : null;
    if (list is! List) return const [];
    final out = <ResourceItem>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final bvid = (raw['bvid'] ?? '').toString();
      final url = 'https://www.bilibili.com/video/$bvid';
      if (!isImportableUrl(url)) continue;
      final title = (raw['title'] ?? '').toString().trim();
      if (title.isEmpty) continue;
      final owner = raw['owner'];
      final ownerName = owner is Map ? (owner['name'] ?? '').toString() : '';
      final tname = (raw['tname'] ?? '').toString();
      final src = [
        tname.isNotEmpty ? tname : source,
        if (ownerName.isNotEmpty) ownerName,
      ].join(' · ');
      out.add(ResourceItem(
        title: title,
        url: url,
        source: src,
        cover: (raw['pic'] ?? '').toString(),
        note: (raw['desc'] ?? '').toString(),
        publishedAt: ((raw['pubdate'] as num?)?.toInt() ?? 0) * 1000,
        durationSec: (raw['duration'] as num?)?.toInt() ?? 0,
        viewCount: (raw['stat'] is Map ? (raw['stat']['view'] as num?)?.toInt() : null) ?? 0,
      ));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// B站搜索接口 `/x/web-interface/wbi/search/type` 的解析：
/// 2026-12-17 本机实测（5/5 code=0，20 条/页）字段与 popular 不同：
/// `data.result`（不是 data.list）、标题带 `<em class="keyword">` 高亮、
/// `pic` 是 `//i2.hdslb.com/...`、`duration` 是「分:秒」字符串、`play` 是播放数。
/// 仍只保留 bvid 合法、能真导入的单条，坏数据返回空列表不抛异常。
List<ResourceItem> parseBiliSearch(String body, {String source = 'B站搜索'}) {
  try {
    final decoded = json.decode(body);
    if (decoded is! Map) return const [];
    final code = decoded['code'];
    if (code is num && code.toInt() != 0) return const [];
    final data = decoded['data'];
    final list = data is Map ? data['result'] : null;
    if (list is! List) return const [];
    final out = <ResourceItem>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final bvid = (raw['bvid'] ?? '').toString();
      final url = 'https://www.bilibili.com/video/$bvid';
      if (!isImportableUrl(url)) continue;
      final title = stripSearchHighlight((raw['title'] ?? '').toString()).trim();
      if (title.isEmpty) continue;
      final pic = (raw['pic'] ?? '').toString();
      final cover = pic.startsWith('//') ? 'https:$pic' : pic;
      final durRaw = (raw['duration'] ?? '').toString();
      final author = (raw['author'] ?? '').toString();
      final tname = (raw['typename'] ?? '').toString();
      final parts = <String>[tname.isNotEmpty ? tname : source];
      if (author.isNotEmpty) parts.add(author);
      // 合集级超长时长不当单条显示，只在来源里标「合集」，不污染说明文本。
      if (isCollectionDuration(durRaw)) parts.add('合集');
      out.add(ResourceItem(
        title: title,
        url: url,
        source: parts.join(' · '),
        cover: cover,
        note: (raw['description'] ?? '').toString(),
        publishedAt: ((raw['pubdate'] as num?)?.toInt() ?? 0) * 1000,
        durationSec: parseSearchDurationSec(durRaw),
        viewCount: (raw['play'] as num?)?.toInt() ?? 0,
      ));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// 搜索结果标题里的高亮 `<em class="keyword">` 与常见 HTML 实体。
String stripSearchHighlight(String raw) => raw
    .replaceAll(RegExp(r'</?em[^>]*>'), '')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&#39;', "'");

/// 搜索接口的 duration 是「分:秒」（实测 "22:17"、"2867:3"、"2494:14"）。
/// 超过 6 小时的是合集总时长，不按单条视频时长显示（合集保护）。
const int kMaxSingleDurationSec = 6 * 3600;

int? _parseMinSec(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  final parts = s.split(':');
  if (parts.length != 2) return null;
  final m = int.tryParse(parts[0].trim());
  final sec = int.tryParse(parts[1].trim());
  if (m == null || sec == null || m < 0 || sec < 0 || sec > 59) return null;
  return m * 60 + sec;
}

int parseSearchDurationSec(String raw) {
  final sec = _parseMinSec(raw);
  if (sec == null || sec <= 0 || sec > kMaxSingleDurationSec) return 0;
  return sec;
}

bool isCollectionDuration(String raw) {
  final sec = _parseMinSec(raw);
  return sec != null && sec > kMaxSingleDurationSec;
}

// 不放「考研 / 新闻」这类泛词：实测会把「考研政治/数学」误判成英语素材。
const List<String> _kEnglishKeywords = [
  '英语', '英文', '口语', '听力', '精听', '外刊', '单词', '词汇', '语法', '翻译',
  '演讲', 'ted', 'voa', 'bbc', 'cnn', 'npr', '四级', '六级', '四六级',
  '雅思', 'toefl', 'ielts', 'gre', 'english', 'grammar', 'vocabulary',
  'pronunciation', 'listening', 'speaking', 'podcast', '双语',
];

bool englishRelatedTitle(String text) {
  final t = text.toLowerCase();
  return _kEnglishKeywords.any(t.contains);
}

/// 英语学习相关条目排前面；实测热门/排行里相关条目常只有 0~3 条，
/// 命中数不足 _kMinRelated 时用其他条目补齐到 limit，避免筛完只剩一条像空白页。
const int _kMinRelated = 5;

/// limit 2026-12-18 由 30 提到 60：开放素材源排在 _sources 末尾，
/// 前面 B站三源已能凑出 20+ 条英语向命中，30 会把新源截到只剩 5 条（实测）。
List<ResourceItem> selectFeedItems(List<ResourceItem> all, {int limit = 60}) {
  final matched = all.where((e) => englishRelatedTitle('${e.title} ${e.note}')).toList();
  if (matched.length >= _kMinRelated) return matched.take(limit).toList();
  final matchedUrls = matched.map((e) => e.url).toSet();
  final rest = all.where((e) => !matchedUrls.contains(e.url)).toList();
  return [...matched, ...rest].take(limit).toList();
}

String encodeItems(List<ResourceItem> items) =>
    json.encode(items.map((e) => e.toJson()).toList());

List<ResourceItem> decodeItems(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = json.decode(raw);
    if (decoded is! List) return const [];
    return decoded
        .map(ResourceItem.fromJson)
        .whereType<ResourceItem>()
        .toList();
  } catch (_) {
    return const [];
  }
}
