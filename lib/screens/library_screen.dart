import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db.dart';
import '../models.dart';
import '../srt.dart';
import '../download_service.dart';
import '../widgets/link_import_sheet.dart';
import 'player_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<MaterialItem> _items = [];
  bool _loading = true;
  bool _busy = false;
  // 句数在 _reload 时一次性算好，避免列表每帧同步读整份 SRT 导致滚动卡顿
  final Map<String, int> _subCountCache = {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await AppDb.instance.listMaterials();
    if (!mounted) return;
    _subCountCache.clear();
    for (final m in list) {
      final key = m.srtPath ?? '';
      if (key.isNotEmpty && !_subCountCache.containsKey(key)) {
        _subCountCache[key] = _subtitleCount(key);
      }
    }
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _import(bool video) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final files = await FilePicker.pickFiles(type: video ? FileType.video : FileType.audio);
      if (files.isEmpty) return;
      final f = files.first;
      final src = f.path;
      if (src == null) return;
      if (!mounted) return;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'materials'));
      await dir.create(recursive: true);
      final dest = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}_${f.name}');
      await File(src).copy(dest);
      final title = p.basenameWithoutExtension(f.name);
      final id = await AppDb.instance.insertMaterial(MaterialItem(
        title: title,
        kind: video ? 'video' : 'audio',
        mediaPath: dest,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
      await _reload();
      if (!mounted) return;
      final wantSub = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('已导入《$title》'),
          content: const Text('有对应的字幕文件吗？（SRT / VTT）'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('稍后')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('选择字幕')),
          ],
        ),
      );
      if (wantSub == true) {
        await _pickSrt(id);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导入失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importByLink() async {
    if (_busy) return;
    final res = await showModalBottomSheet<DownloadResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const LinkImportSheet(),
    );
    if (res == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final id = await AppDb.instance.insertMaterial(MaterialItem(
        title: res.title,
        kind: res.mediaPath.endsWith('.m3u8') ? 'video' : 'video',
        mediaPath: res.mediaPath,
        srtPath: res.subtitlePath,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
      await _reload();
      if (!mounted) return;
      final openNow = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('下载完成'),
          content: Text(
            '《${res.title}》已存入资料库${res.subtitlePath != null ? '，字幕也一并下载了' : '（没有找到字幕）'}。\n\n'
            '接下来可以：点开精听、导入本地字幕、点词查词。',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('稍后')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('立即打开')),
          ],
        ),
      );
      if (openNow == true) {
        final items = await AppDb.instance.listMaterials();
        final it = items.firstWhere((x) => x.id == id);
        await _open(it);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导入失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSrt(int materialId) async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final src = files.first.path;
    if (src == null) return;
    final ext = p.extension(src).toLowerCase();
    if (ext != '.srt' && ext != '.vtt') {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请选择 .srt 或 .vtt 文件')));
      return;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'subtitles'));
    await dir.create(recursive: true);
    final dest = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(src).copy(dest);
    await AppDb.instance.updateMaterialSrt(materialId, dest);
    await _reload();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('字幕已添加')));
  }

  Future<void> _rename(MaterialItem m) async {
    final ctrl = TextEditingController(text: m.title);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('重命名'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(hintText: '改成你自己知道的名称', border: OutlineInputBorder()),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final t = ctrl.text.trim();
              Navigator.pop(context, t.isEmpty ? null : t);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || name == m.title) return;
    await AppDb.instance.renameMaterial(m.id!, name);
    await _reload();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已重命名为「$name」')));
  }

  Future<void> _delete(MaterialItem m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('删除《${m.title}》？'),
        content: const Text('会同时删除已导入 App 的视频/音频和字幕文件。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (m.id != null) await AppDb.instance.deleteMaterial(m.id!);
    for (final path in [m.mediaPath, if (m.srtPath != null) m.srtPath!]) {
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await _reload();
  }

  Future<void> _open(MaterialItem m) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerScreen(item: m)));
    _reload();
  }

  int _subtitleCount(String? path) {
    if (path == null || path.isEmpty) return 0;
    try {
      final f = File(path);
      if (!f.existsSync()) return 0;
      return parseSubtitles(f.readAsStringSync()).length;
    } catch (_) {
      return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的资料库'),
        actions: [
          PopupMenuButton<int>(
            tooltip: '导入',
            icon: const Icon(Icons.add_circle_outline),
            onSelected: (v) {
              if (v == 0) _import(true);
              if (v == 1) _import(false);
              if (v == 2) _importByLink();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 0, child: ListTile(leading: Icon(Icons.video_library_outlined), title: Text('导入本地视频'))),
              PopupMenuItem(value: 1, child: ListTile(leading: Icon(Icons.audiotrack), title: Text('导入本地音频'))),
              PopupMenuItem(value: 2, child: ListTile(leading: Icon(Icons.link), title: Text('链接导入（下载）'))),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.library_music_outlined, size: 64, color: cs.outline),
                        const SizedBox(height: 16),
                        Text('资料库还是空的', style: TextStyle(fontSize: 18, color: cs.onSurfaceVariant)),
                        const SizedBox(height: 8),
                        Text(
                          '点右上角 ＋ 导入本地视频/音频\n再导入 SRT / VTT 字幕，就能逐句精听、点词查词',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.outline, height: 1.6),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (_, i) {
                      final m = _items[i];
                      final subCount = m.srtPath == null ? 0 : (_subCountCache[m.srtPath] ?? 0);
                      return Card(
                        elevation: 0,
                        color: cs.surfaceContainerLow,
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: cs.primaryContainer,
                            child: Icon(m.kind == 'video' ? Icons.movie_outlined : Icons.headphones_outlined,
                                color: cs.onPrimaryContainer),
                          ),
                          title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(subCount > 0 ? '字幕 $subCount 句 · 点开精听' : '无字幕 · 点开可导入'),
                          trailing: PopupMenuButton<int>(
                            onSelected: (v) async {
                              if (v == 0) await _pickSrt(m.id!);
                              if (v == 1) await _rename(m);
                              if (v == 2) await _delete(m);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 0, child: Text('导入/更换字幕')),
                              PopupMenuItem(value: 1, child: Text('重命名')),
                              PopupMenuItem(value: 2, child: Text('删除')),
                            ],
                          ),
                          onTap: () => _open(m),
                        ),
                      );
                    },
                  ),
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : () => _import(true),
        icon: const Icon(Icons.add),
        label: const Text('导入视频/音频'),
      ),    );
  }
}
