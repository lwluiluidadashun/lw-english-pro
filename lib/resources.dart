/// 合法英语学习资源导航：只提供官方/公开频道链接，不托管、不破解任何内容。
/// 用户点条目后把 URL 交给现有 link_import_sheet 走合规下载/导入链路。
library;

enum ResourceCategory { ted, youtube, bilibili, news }

String categoryLabel(ResourceCategory c) => switch (c) {
      ResourceCategory.ted => 'TED 演讲',
      ResourceCategory.youtube => 'YouTube 频道',
      ResourceCategory.bilibili => 'B站学习',
      ResourceCategory.news => '每日快讯',
    };

class LearningResource {
  final String name;
  final String url;
  final String note;
  final ResourceCategory category;

  const LearningResource({
    required this.name,
    required this.url,
    required this.note,
    required this.category,
  });
}

const List<LearningResource> _kResources = [
  LearningResource(
    name: 'TED Talks 官方',
    url: 'https://www.ted.com/talks',
    note: '官方演讲库，带英文字幕，适合精听',
    category: ResourceCategory.ted,
  ),
  LearningResource(
    name: 'TED-Ed 教育',
    url: 'https://ed.ted.com/',
    note: '动画科普，语速适中，生词友好',
    category: ResourceCategory.ted,
  ),
  LearningResource(
    name: 'TED Talks YouTube',
    url: 'https://www.youtube.com/@TED/videos',
    note: '官方频道，可用链接导入下载带字幕视频',
    category: ResourceCategory.youtube,
  ),
  LearningResource(
    name: 'BBC Learning English',
    url: 'https://www.youtube.com/@bbclearningenglish/videos',
    note: 'BBC 官方英语教学频道',
    category: ResourceCategory.youtube,
  ),
  LearningResource(
    name: 'VOA Learning English',
    url: 'https://www.youtube.com/@VOALearningEnglish/videos',
    note: '慢速英语，适合入门精听',
    category: ResourceCategory.youtube,
  ),
  LearningResource(
    name: 'B站 TED 官方账号',
    url: 'https://space.bilibili.com/640387361',
    note: 'B站官方转载，支持多 P 链接导入',
    category: ResourceCategory.bilibili,
  ),
  LearningResource(
    name: 'B站 BBC 英语',
    url: 'https://search.bilibili.com/all?keyword=BBC%20%E8%8B%B1%E8%AF%AD%E5%AD%A6%E4%B9%A0',
    note: 'B站学习区搜索入口',
    category: ResourceCategory.bilibili,
  ),
  LearningResource(
    name: 'BBC News',
    url: 'https://www.bbc.com/news',
    note: '每日新闻，地道英文报道',
    category: ResourceCategory.news,
  ),
  LearningResource(
    name: 'VOA News',
    url: 'https://www.voanews.com/',
    note: '美国之音新闻，附带慢速版',
    category: ResourceCategory.news,
  ),
  LearningResource(
    name: 'NPR Podcasts',
    url: 'https://www.npr.org/podcasts',
    note: '播客音频，适合泛听与精听',
    category: ResourceCategory.news,
  ),
];

List<LearningResource> allResources() => List.unmodifiable(_kResources);

List<LearningResource> resourcesByCategory(ResourceCategory c) =>
    _kResources.where((r) => r.category == c).toList();

List<LearningResource> searchResources(String keyword) {
  final k = keyword.trim().toLowerCase();
  if (k.isEmpty) return allResources();
  return _kResources
      .where((r) =>
          r.name.toLowerCase().contains(k) || r.note.toLowerCase().contains(k))
      .toList();
}
