import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:whisper_flutter_new/whisper_flutter_new.dart';

import '../db.dart';
import '../models.dart';
import '../srt.dart';
import '../download_service.dart';
import '../subtitle_service.dart';
import '../thumbnail.dart';
import '../thumbnail_service.dart';
import '../auto_subtitle.dart';
import '../model_download.dart';
import '../widgets/link_import_sheet.dart';
import '../widgets/ocr_region_sheet.dart';
import '../ocr_service.dart';
import '../scroll_fab.dart';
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
  // 悬浮导入按钮：向下滚收起、向上滚或回顶复现，避免压住列表最后一条的 ⋮ 菜单
  bool _showFab = true;
  // 句数在 _reload 时一次性算好，避免列表每帧同步读整份 SRT 导致滚动卡顿
  final Map<String, int> _subCountCache = {};
  // 视频封面缓存：只做一次抽帧，列表滚动时直接读文件
  final Map<int, String> _thumbCache = {};
  // 正在补抽封面的条目：防止 _reload 被反复调用时对同一视频重复起 ffmpeg
  final Set<int> _thumbPending = {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await AppDb.instance.listMaterials();
    if (!mounted) return;
    _subCountCache.clear();
    _thumbCache.clear();
    for (final m in list) {
      final key = m.srtPath ?? '';
      if (key.isNotEmpty && !_subCountCache.containsKey(key)) {
        _subCountCache[key] = _subtitleCount(key);
      }
      if (m.id != null && m.kind == 'video') {
        final thumb = await ThumbnailService.cachedPath(m.id!);
        if (thumb != null) _thumbCache[m.id!] = thumb;
      }
    }
    setState(() {
      _items = list;
      _loading = false;
    });
    // 覆盖安装前已有的老视频从没抽过帧，进资料库时按缺封面清单串行补齐。
    // 不 await：ffmpeg 抽帧是异步的，不阻塞列表刷新。
    _backfillThumbs(list);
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
      if (video) _generateThumb(id, dest);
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
      _generateThumb(id, res.mediaPath);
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

  /// 自动生成字幕：抽音轨 → 端侧 whisper 识别 → SRT 落库。
  /// 列表左侧：有缓存封面就显示视频一帧（圆角方形），否则回退原图标。
  Widget _buildLeading(MaterialItem m, ColorScheme cs) {
    final thumb = m.id == null ? null : _thumbCache[m.id];
    if (thumb != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(thumb),
          width: 52,
          height: 52,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackLeading(m, cs),
        ),
      );
    }
    return _fallbackLeading(m, cs);
  }

  Widget _fallbackLeading(MaterialItem m, ColorScheme cs) => CircleAvatar(
        backgroundColor: cs.primaryContainer,
        child: Icon(m.kind == 'video' ? Icons.movie_outlined : Icons.headphones_outlined,
            color: cs.onPrimaryContainer),
      );

  /// 异步抽一帧生成封面，完成后只刷新对应条目（失败静默回退图标）。
  Future<void> _generateThumb(int materialId, String mediaPath) async {
    final path = await ThumbnailService.ensureThumbnail(materialId, mediaPath);
    if (path != null && mounted) setState(() => _thumbCache[materialId] = path);
  }

  /// 补抽历史条目的封面：串行、去重、只处理本地视频。
  /// 是否该补由纯函数 needsThumbBackfill 判定；网络流/音频/文件不存在
  /// 会由 ensureThumbnail 内部守卫静默跳过，不影响主流程。
  Future<void> _backfillThumbs(List<MaterialItem> list) async {
    for (final m in list) {
      final id = m.id;
      if (!needsThumbBackfill(
        kind: m.kind,
        id: id,
        hasCached: id != null && _thumbCache.containsKey(id),
        pending: id != null && _thumbPending.contains(id),
      )) {
        continue;
      }
      _thumbPending.add(id!);
      try {
        await _generateThumb(id, m.mediaPath);
      } finally {
        _thumbPending.remove(id);
      }
    }
  }

  /// 档位名 → WhisperModel 枚举（large 两版分别映射）。
  WhisperModel _whisperModelFromName(String name) => switch (libModelName(name)) {
        'tiny' => WhisperModel.tiny,
        'base' => WhisperModel.base,
        'small' => WhisperModel.small,
        'medium' => WhisperModel.medium,
        'large-v1' => WhisperModel.largeV1,
        'large-v2' => WhisperModel.largeV2,
        _ => WhisperModel.base,
      };

  Future<void> _autoSubtitle(MaterialItem m) async {
    if (_busy) return;
    if (m.id == null) return;

    // 选模型：7 档从快到准，含 base-q8 量化加速档；体积越大越准但手机端越慢，默认 base。
    final modelName = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('自动生成英文字幕'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('选识别模型：越靠后越准、体积越大、手机端越慢。'
                  '每个模型只在首次使用时下载一次。',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: allWhisperModels().map((n) => ListTile(
                        dense: true,
                        title: Text(whisperModelLabel(n)),
                        onTap: () => Navigator.pop(context, n),
                      )).toList(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, null), child: const Text('取消')),
        ],
      ),
    );
    if (modelName == null || !mounted) return;
    final model = _whisperModelFromName(modelName);

    final progress = ValueNotifier<String>('准备中…');
    // 进度弹窗：不可点背景关闭，避免用户中途走开后 still running。
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ValueListenableBuilder<String>(
        valueListenable: progress,
        builder: (_, text, __) => AlertDialog(
          title: const Text('正在生成字幕'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
              const SizedBox(height: 16),
              Text(text),
              const SizedBox(height: 12),
              const Text('首次使用需联网下载模型，识别过程完全离线。',
                  style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
    );

    setState(() => _busy = true);
    try {
      final result = await SubtitleService.generateFromVideo(
        m.mediaPath,
        title: m.title,
        model: model,
        modelName: modelName,
        onProgress: (t) => progress.value = t,
      );
      final srtPath = await SubtitleService.srtPathFor(m.id!);
      await File(srtPath).writeAsString(result.srt, flush: true);
      await AppDb.instance.updateMaterialSrt(m.id!, srtPath);

      // 标注来源：写进字幕首行的注释不影响解析，供用户核对。
      if (mounted) {
        Navigator.of(context).pop(); // 关进度弹窗
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('字幕生成完成'),
            content: Text('识别到 ${result.cues.length} 句。\n\n来源：${sourceLabel(SubtitleSource.whisperLocal)}\n'
                '已关联到《${m.title}》，点开即可逐句精听、点词查词。\n\n'
                '自动识别可能有错字，建议对照原片抽查。'),
            actions: [
              FilledButton(onPressed: () => Navigator.pop(context), child: const Text('好的')),
            ],
          ),
        );
      }
      await _reload();
    } catch (e) {
      if (mounted) {
        Navigator.of(context).pop(); // 关进度弹窗
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('生成失败'),
            content: Text('$e\n\n常见原因：\n'
                '· 首次下载模型失败：检查网络后重试（走 hf-mirror 镜像）\n'
                '· 视频无音轨或声音太小：换有声视频\n'
                '· 存储空间不足：清理后重试'),
            actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 硬字幕 OCR 兜底：框选字幕区域 → 试识别确认 → 抽帧识别 → SRT 落库。
  /// 与 ASR 生成共用同一条 SRT 落库通道，播放器无需改动。
  Future<void> _ocrSubtitle(MaterialItem m) async {
    if (_busy || m.id == null) return;

    // 1) 双框选区域：英文行 + 中文行（全屏页，单独弹）。
    final picked = await Navigator.push<OcrRegionResult>(
      context,
      MaterialPageRoute(
        builder: (_) => OcrRegionSheet(
          mediaPath: m.mediaPath,
          title: m.title,
          // 起始预览帧；页面内会先探时长再夹取，用户可拖到真有字幕的时间点。
          previewTimeMs: 6000,
        ),
      ),
    );
    if (picked == null || !mounted) return;

    final progress = ValueNotifier<String>('准备中…');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ValueListenableBuilder<String>(
        valueListenable: progress,
        builder: (_, text, _) => AlertDialog(
          title: const Text('正在识别画面字幕'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LinearProgressIndicator(),
              const SizedBox(height: 16),
              Text(text),
              const SizedBox(height: 12),
              const Text('识别全程在手机本地完成，不联网、不上传。', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
    );

    setState(() => _busy = true);
    try {
      final result = await OcrService.generateBilingualFromVideo(
        m.mediaPath,
        tag: '${m.title}_ocr',
        regions: picked.regions,
        cancelled: () => false,
        onProgress: (stage, _) => progress.value = stage,
      );
      final srtPath = await SubtitleService.srtPathFor(m.id!);
      await File(srtPath).writeAsString(result.srt, flush: true);
      await AppDb.instance.updateMaterialSrt(m.id!, srtPath);

      if (mounted) {
        Navigator.of(context).pop();
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('画面字幕识别完成'),
            content: Text('抽帧 ${result.frameCount} 张，识别到 ${result.pairs.length} 句'
                '（中文 ${result.pairs.where((x) => x.zh != null).length} 句）。\n\n'
                '来源：画面双语识别（离线，英文框+中文框）\n'
                '已关联到《${m.title}》，点开即可逐句精听，英文下方显示对应中文。\n\n'
                '画面文字可能有个别错字，建议对照原片抽查；机器结果不改写原文。'),
            actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('好的'))],
          ),
        );
      }
      await _reload();
    } catch (e) {
      if (mounted) {
        Navigator.of(context).pop();
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('识别失败'),
            content: Text('$e\n\n可试：重新框选字幕行、换更清晰的素材，或走「自动生成字幕（听声音）」。'),
            actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
    if (m.id != null) {
      await AppDb.instance.deleteMaterial(m.id!);
      await ThumbnailService.removeThumbnail(m.id!);
    }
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
              : NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification is UserScrollNotification) {
                      final next = fabVisibleOnScroll(
                        scrollingDown: notification.direction == ScrollDirection.reverse,
                        pixels: notification.metrics.pixels,
                      );
                      if (next != _showFab && mounted) setState(() => _showFab = next);
                    }
                    return false; // 不吞通知，下拉刷新照常工作
                  },
                  child: RefreshIndicator(
                    onRefresh: _reload,
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, kLibraryListBottomPadding),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (_, i) {
                      final m = _items[i];
                      final subCount = m.srtPath == null ? 0 : (_subCountCache[m.srtPath] ?? 0);
                      return Card(
                        elevation: 0,
                        color: cs.surfaceContainerLow,
                        child: ListTile(
                          leading: _buildLeading(m, cs),
                          title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(subCount > 0 ? '字幕 $subCount 句 · 点开精听' : '无字幕 · 菜单里可自动生成/导入'),
                          trailing: PopupMenuButton<int>(
                            onSelected: (v) async {
                              if (v == 0) await _pickSrt(m.id!);
                              if (v == 1) await _rename(m);
                              if (v == 2) await _delete(m);
                              if (v == 3) await _autoSubtitle(m);
                              if (v == 4) await _ocrSubtitle(m);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 3, child: Text('✨ 自动生成字幕（听声音）')),
                              PopupMenuItem(value: 4, child: Text('🖼 画面字幕 OCR（框选区域）')),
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
                ),
      floatingActionButton: _showFab
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : () => _import(true),
              icon: const Icon(Icons.add),
              label: const Text('导入视频/音频'),
            )
          : null,    );
  }
}
