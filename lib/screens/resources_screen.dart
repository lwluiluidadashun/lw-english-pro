/// 资源页：本地导入做一等公民，只展示「能真下载的单条素材」。
/// 源可在 App 内增删改/启停（不用发版），关键词订阅做英语定向，失败如实提示 + 缓存兜底。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db.dart';
import '../download_service.dart';
import '../models.dart';
import '../resource_feed.dart';
import '../resource_sources.dart';
import '../resources.dart';
import '../widgets/link_import_sheet.dart';

class ResourcesScreen extends StatefulWidget {
  /// 一键回到资料库（本地文件导入在资料库右上「＋」，不重造第二条导入链路）。
  final VoidCallback onGoLibrary;
  const ResourcesScreen({super.key, required this.onGoLibrary});

  @override
  State<ResourcesScreen> createState() => _ResourcesScreenState();
}

class _ResourcesScreenState extends State<ResourcesScreen> {
  static const _kFeedCache = 'resource_feed_cache_v1';
  static const _kCustomCache = 'resource_custom_cache_v1';
  static const _kImportedCache = 'resource_imported_cache_v1';
  static const _kSourcesCache = 'resource_sources_cache_v1';
  static const _kKeywordsCache = 'resource_keywords_cache_v1';
  static const _kSubsOnlyCache = 'resource_subs_only_cache_v1';

  final TextEditingController _customCtrl = TextEditingController();
  final TextEditingController _sourceCtrl = TextEditingController();
  final TextEditingController _keywordCtrl = TextEditingController();
  List<ResourceItem> _feed = [];
  List<ResourceItem> _custom = [];
  Set<String> _imported = <String>{};
  List<FeedSource> _sources = defaultSources();
  List<String> _keywords = [];
  bool _subsOnly = false;
  String _query = '';
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    _sourceCtrl.dispose();
    _keywordCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCache() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _feed = decodeItems(prefs.getString(_kFeedCache));
      _custom = decodeItems(prefs.getString(_kCustomCache));
      _imported = (prefs.getStringList(_kImportedCache) ?? []).toSet();
      _sources = decodeSources(prefs.getString(_kSourcesCache));
      _keywords = normalizeKeywords(prefs.getStringList(_kKeywordsCache) ?? []);
      _subsOnly = prefs.getBool(_kSubsOnlyCache) ?? false;
    });
    await _refresh();
  }

  Future<void> _saveCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFeedCache, encodeItems(_feed));
    await prefs.setString(_kCustomCache, encodeItems(_custom));
    await prefs.setStringList(_kImportedCache, _imported.toList());
    await prefs.setString(_kSourcesCache, encodeSources(_sources));
    await prefs.setStringList(_kKeywordsCache, _keywords);
    await prefs.setBool(_kSubsOnlyCache, _subsOnly);
  }

  /// 拉用户启用中的源，合并去重；失败如实提示并显示缓存，不留空白页。
  Future<void> _refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final merged = <String, ResourceItem>{};
    final failures = <String>[];
    for (final src in _sources.where((s) => s.enabled)) {
      try {
        final resp = await http
            .get(Uri.parse(src.url), headers: kBiliRequestHeaders)
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode != 200) {
          failures.add('${src.name} HTTP ${resp.statusCode}');
          continue;
        }
        final items = parseBiliFeed(utf8.decode(resp.bodyBytes), source: src.name);
        if (items.isEmpty) failures.add('${src.name} 无有效条目（可能风控）');
        for (final it in items) {
          merged.putIfAbsent(it.url, () => it);
        }
      } catch (e) {
        failures.add('${src.name} $e');
      }
    }
    if (!mounted) return;
    if (merged.isEmpty) {
      setState(() {
        _loading = false;
        _error = failures.isEmpty
            ? '没有启用中的源，去「源与订阅」开启或添加；下面是上次缓存'
            : '拉取失败（${failures.join('；')}），下面是上次缓存；也可直接用本地导入';
      });
      return;
    }
    setState(() {
      _feed = applySubscriptions(selectFeedItems(merged.values.toList()), _keywords);
      _loading = false;
      _error = failures.isEmpty ? null : '部分源失败，只显示已拉到的条目（${failures.join('；')}）';
    });
    await _saveCache();
  }

  /// 导入单条素材：预填 URL 走现有 LinkImportSheet → 下载 → 落资料库。
  Future<void> _import(ResourceItem item) async {
    final res = await showModalBottomSheet<DownloadResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => LinkImportSheet(initialUrl: item.url),
    );
    if (res == null || !mounted) return;
    final title = res.title.isNotEmpty ? res.title : item.title;
    await AppDb.instance.insertMaterial(MaterialItem(
      title: title,
      kind: 'video',
      mediaPath: res.mediaPath,
      srtPath: res.subtitlePath,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    setState(() => _imported = {..._imported, item.url});
    await _saveCache();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('《$title》已加入资料库')),
    );
  }

  /// 不预填的自由链接导入（自己贴任何单条链接）。
  Future<void> _openFreeImport() async {
    final res = await showModalBottomSheet<DownloadResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const LinkImportSheet(),
    );
    if (res == null || !mounted) return;
    await AppDb.instance.insertMaterial(MaterialItem(
      title: res.title,
      kind: 'video',
      mediaPath: res.mediaPath,
      srtPath: res.subtitlePath,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已加入资料库')),
    );
  }

  Future<void> _addCustom() async {
    final url = normalizeCustomUrl(_customCtrl.text);
    if (url == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('只收单条视频/音频链接或 BV 号；频道页、搜索页、官网首页不收')),
      );
      return;
    }
    if (_custom.any((e) => e.url == url)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这条已经在自定义列表里了')),
      );
      return;
    }
    final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(url)?.group(0);
    final label = bv ?? Uri.parse(url).pathSegments.last;
    setState(() {
      _custom = [
        ResourceItem(
          title: '自定义 · $label',
          url: url,
          source: '自定义',
          publishedAt: DateTime.now().millisecondsSinceEpoch,
        ),
        ..._custom,
      ];
      _customCtrl.clear();
    });
    await _saveCache();
  }

  Future<void> _removeCustom(ResourceItem item) async {
    setState(() => _custom = _custom.where((e) => e.url != item.url).toList());
    await _saveCache();
  }

  /// 添加自定义 feed 源：只收与内置源同结构的匿名端点，防止又摆一条打不开的假源。
  Future<void> _addSource() async {
    final url = normalizeFeedUrl(_sourceCtrl.text);
    if (url == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('只收 api.bilibili.com 的匿名 web-interface 接口；签名/空间接口与境外源不收')),
      );
      return;
    }
    if (_sources.any((e) => e.url == url)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这个源已经在列表里了')),
      );
      return;
    }
    final uri = Uri.parse(url);
    setState(() {
      _sources = [
        ..._sources,
        FeedSource(name: '自定义 ${uri.pathSegments.last}', url: url, custom: true),
      ];
      _sourceCtrl.clear();
    });
    await _saveCache();
    await _refresh();
  }

  Future<void> _toggleSource(FeedSource src, bool enabled) async {
    setState(() {
      _sources = _sources
          .map((e) => e.url == src.url ? e.copyWith(enabled: enabled) : e)
          .toList();
    });
    await _saveCache();
    await _refresh();
  }

  Future<void> _removeSource(FeedSource src) async {
    setState(() => _sources = _sources.where((e) => e.url != src.url).toList());
    await _saveCache();
    await _refresh();
  }

  Future<void> _resetSources() async {
    setState(() => _sources = defaultSources());
    await _saveCache();
    await _refresh();
  }

  Future<void> _addKeyword() async {
    final next = normalizeKeywords([..._keywords, _keywordCtrl.text]);
    if (next.length == _keywords.length) {
      _keywordCtrl.clear();
      return;
    }
    setState(() {
      _keywords = next;
      _feed = applySubscriptions(_feed, _keywords);
      _keywordCtrl.clear();
    });
    await _saveCache();
  }

  Future<void> _removeKeyword(String k) async {
    setState(() {
      _keywords = _keywords.where((e) => e != k).toList();
      _feed = applySubscriptions(_feed, _keywords);
    });
    await _saveCache();
  }

  List<ResourceItem> get _shown {
    final all = applySubscriptions([..._custom, ..._feed], _keywords);
    var out = _subsOnly
        ? all.where((e) => matchesSubscription(e, _keywords)).toList()
        : all;
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = out
          .where((r) =>
              r.title.toLowerCase().contains(q) ||
              r.source.toLowerCase().contains(q) ||
              r.note.toLowerCase().contains(q))
          .toList();
    }
    return out;
  }

  String _dateLabel(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = _shown;
    return Scaffold(
      appBar: AppBar(
        title: const Text('资源'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: '刷新可达源',
          ),
        ],
      ),
      body: Column(
        children: [
          _localImportCard(cs),
          _customCard(cs),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: TextField(
              decoration: InputDecoration(
                hintText: '在当前素材里搜（标题/来源/说明）',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(8),
              child: LinearProgressIndicator(),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(_error!, style: TextStyle(fontSize: 12, color: cs.error)),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: shown.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(height: 80),
                        Center(child: Text('还没有素材，下拉刷新或用本地导入')),
                      ],
                    )
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: shown.length,
                      itemBuilder: (_, i) => _tile(shown[i], cs),
                    ),
            ),
          ),
          _sourcesTile(cs),
          _sourceNotes(cs),
        ],
      ),
    );
  }

  Widget _localImportCard(ColorScheme cs) => Card(
        margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.folder_open, size: 20, color: cs.primary),
                const SizedBox(width: 8),
                const Text('本地导入（最稳）', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 6),
              Text(kLocalImportHint, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: widget.onGoLibrary,
                    icon: const Icon(Icons.video_library_outlined, size: 16),
                    label: const Text('去资料库导入本地文件'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openFreeImport,
                    icon: const Icon(Icons.link, size: 16),
                    label: const Text('链接导入（单条）'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  Widget _customCard(ColorScheme cs) => Card(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('自定义单条素材', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.primary)),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _customCtrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      hintText: '贴 BV 号 / 单条视频链接 / mp3 直链',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _addCustom(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _addCustom, child: const Text('加入')),
              ]),
              if (_custom.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('已加 ${_custom.length} 条，点条目旁的删除图标可移除',
                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ),
            ],
          ),
        ),
      );

  /// 源与订阅：内置源可停用/恢复、自定义源可增删、关键词订阅做英语定向。
  Widget _sourcesTile(ColorScheme cs) => ExpansionTile(
        title: Text('源与订阅（可编辑，不用发版就能更新）',
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('拉取源（${_sources.where((e) => e.enabled).length}/${_sources.length} 启用）',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant)),
                for (final src in _sources)
                  Row(children: [
                    Switch(
                      value: src.enabled,
                      onChanged: (v) => _toggleSource(src, v),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(src.custom ? '${src.name}（自建）' : src.name,
                              style: const TextStyle(fontSize: 12)),
                          Text(src.url.replaceFirst('https://api.bilibili.com/x/web-interface/', ''),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    if (src.custom)
                      IconButton(
                        onPressed: () => _removeSource(src),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        tooltip: '删除这个源',
                      ),
                  ]),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _sourceCtrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        hintText: '加同类匿名接口（如 popular?ps=50&pn=2）',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _addSource(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _addSource, child: const Text('加源')),
                ]),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: _resetSources, child: const Text('恢复默认源')),
                ),
                const Divider(height: 12),
                Text('关键词订阅（命中的排前面，可只看订阅）',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant)),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _keywordCtrl,
                      decoration: const InputDecoration(
                        hintText: '如 TED / 雅思 / 精听',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _addKeyword(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _addKeyword, child: const Text('订阅')),
                ]),
                if (_keywords.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    children: _keywords
                        .map((k) => InputChip(
                              label: Text(k, style: const TextStyle(fontSize: 11)),
                              onDeleted: () => _removeKeyword(k),
                            ))
                        .toList(),
                  ),
                Row(children: [
                  Switch(
                    value: _subsOnly,
                    onChanged: (v) {
                      setState(() => _subsOnly = v);
                      _saveCache();
                    },
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  Text('只看订阅命中（没订阅时等于全部）',
                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ]),
              ],
            ),
          ),
        ],
      );

  Widget _tile(ResourceItem r, ColorScheme cs) {
    final isCustom = r.source == '自定义';
    final done = _imported.contains(r.url);
    final date = _dateLabel(r.publishedAt);
    final dur = formatDuration(r.durationSec);
    final views = formatViews(r.viewCount);
    final subscribed = matchesSubscription(r, _keywords);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: r.cover.isNotEmpty
              ? Image.network(
                  r.cover.startsWith('http://') ? r.cover.replaceFirst('http://', 'https://') : r.cover,
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(Icons.play_circle_outline, size: 36),
                )
              : const Icon(Icons.play_circle_outline, size: 36),
        ),
        title: Row(children: [
          if (subscribed)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(Icons.bookmark, size: 14, color: cs.primary),
            ),
          Expanded(child: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis)),
        ]),
        subtitle: Text([
          r.source,
          if (dur.isNotEmpty) dur,
          if (views.isNotEmpty) '$views播放',
          if (date.isNotEmpty) date,
        ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isCustom)
              IconButton(
                onPressed: () => _removeCustom(r),
                icon: const Icon(Icons.delete_outline, size: 18),
                tooltip: '移除自定义',
              ),
            done
                ? const Icon(Icons.check_circle, size: 22)
                : FilledButton(onPressed: () => _import(r), child: const Text('导入')),
          ],
        ),
        onTap: done ? null : () => _import(r),
      ),
    );
  }

  Widget _sourceNotes(ColorScheme cs) => ExpansionTile(
        title: Text('可达源与开源学习资源说明', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final s in kReachableSources)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('· ${s.name}：${s.detail}',
                        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  ),
                const SizedBox(height: 4),
                Text('开源资源（电脑上下载好文件再本地导入）：',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant)),
                for (final n in kOpenResourceNotes)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('· $n', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  ),
                const SizedBox(height: 6),
                Text('只放说明与实测可达的单条素材，不托管任何内容。',
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      );
}
