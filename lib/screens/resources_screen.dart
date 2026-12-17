/// 资源导航页：合法英语学习入口（TED/YouTube/B站/新闻），只放链接不托管内容。
/// 点条目可打开网页、复制网址，或把链接预填到下载导入页。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db.dart';
import '../download_service.dart';
import '../models.dart';
import '../resources.dart';
import '../widgets/link_import_sheet.dart';

class ResourcesScreen extends StatefulWidget {
  const ResourcesScreen({super.key});

  @override
  State<ResourcesScreen> createState() => _ResourcesScreenState();
}

class _ResourcesScreenState extends State<ResourcesScreen> {
  ResourceCategory? _filter;
  String _query = '';

  List<LearningResource> get _shown {
    var list = _filter == null ? allResources() : resourcesByCategory(_filter!);
    if (_query.trim().isNotEmpty) {
      final k = _query.trim().toLowerCase();
      list = list.where((r) =>
          r.name.toLowerCase().contains(k) || r.note.toLowerCase().contains(k)).toList();
    }
    return list;
  }

  Future<void> _openWeb(String url) async {
    try {
      final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('打不开浏览器，请用「复制网址」手动打开')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('打不开浏览器：$e')),
        );
      }
    }
  }

  Future<void> _copy(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('网址已复制')),
    );
  }

  Future<void> _import(String url, String name) async {
    final res = await showModalBottomSheet<DownloadResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => LinkImportSheet(initialUrl: url),
    );
    if (res == null || !mounted) return;
    await AppDb.instance.insertMaterial(MaterialItem(
      title: res.title.isNotEmpty ? res.title : name,
      kind: 'video',
      mediaPath: res.mediaPath,
      srtPath: res.subtitlePath,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('《${res.title.isNotEmpty ? res.title : name}》已加入资料库')),
    );
  }

  void _showActions(LearningResource r) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_browser),
              title: const Text('在浏览器打开'),
              subtitle: Text(r.url, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.pop(context);
                _openWeb(r.url);
              },
            ),
            ListTile(
              leading: const Icon(Icons.content_copy),
              title: const Text('复制网址'),
              onTap: () {
                Navigator.pop(context);
                _copy(r.url);
              },
            ),
            ListTile(
              leading: const Icon(Icons.download),
              title: const Text('用链接导入到资料库'),
              subtitle: const Text('YouTube/B站/直链可下载，字幕一并取'),
              onTap: () {
                Navigator.pop(context);
                _import(r.url, r.name);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = _shown;
    return Scaffold(
      appBar: AppBar(title: const Text('资源')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              decoration: InputDecoration(
                hintText: '搜索资源（名称/说明）',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FilterChip(
                    label: const Text('全部'),
                    selected: _filter == null,
                    onSelected: (_) => setState(() => _filter = null),
                  ),
                ),
                ...ResourceCategory.values.map((c) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        label: Text(categoryLabel(c)),
                        selected: _filter == c,
                        onSelected: (_) => setState(() => _filter = c),
                      ),
                    )),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text('仅提供合法公开入口，不托管内容；资源版权归原作者所有。',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ),
          Expanded(
            child: shown.isEmpty
                ? const Center(child: Text('没有匹配的资源'))
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final r = shown[i];
                      return ListTile(
                        leading: CircleAvatar(child: Icon(_iconFor(r.category), size: 18)),
                        title: Text(r.name),
                        subtitle: Text('${categoryLabel(r.category)} · ${r.note}'),
                        onTap: () => _showActions(r),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  IconData _iconFor(ResourceCategory c) => switch (c) {
        ResourceCategory.ted => Icons.mic,
        ResourceCategory.youtube => Icons.video_library,
        ResourceCategory.bilibili => Icons.play_circle_outline,
        ResourceCategory.news => Icons.newspaper,
      };
}
