import 'package:material_ui/material_ui.dart';

import '../dict.dart';

/// 词库管理：内置标准词库 + 在线下载扩展词包
class DictScreen extends StatefulWidget {
  const DictScreen({super.key});

  @override
  State<DictScreen> createState() => _DictScreenState();
}

class _DictScreenState extends State<DictScreen> {
  bool _loading = true;
  final Map<String, double> _progress = {};

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      await DictService.ensureLoaded();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _download(DictPack pack) async {
    if (_progress.containsKey(pack.id)) return;
    setState(() => _progress[pack.id] = 0);
    try {
      await DictService.downloadPack(pack.id, onProgress: (v) {
        if (mounted) setState(() => _progress[pack.id] = v);
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${pack.name} 已下载，离线可用')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('下载失败：${e.toString().replaceFirst('Exception: ', '')}')));
    } finally {
      if (mounted) setState(() => _progress.remove(pack.id));
    }
  }

  Future<void> _remove(DictPack pack) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('删除 ${pack.name}？'),
        content: const Text('删除后该词包的词条将查不到，可随时重新下载。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await DictService.removePack(pack.id);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    final installed = DictService.installedPackIds;
    return Scaffold(
      appBar: AppBar(title: const Text('词库管理')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Card(
                  color: cs.primaryContainer.withValues(alpha: 0.45),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('当前词库', style: dt.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        Text('内置标准词库：${DictService.baseWordCount} 词条 + ${DictService.phraseCount} 常用短语',
                            style: dt.bodyMedium),
                        Text('已下载扩展：${installed.length} 个词包，${DictService.packWordCount} 词条', style: dt.bodyMedium),
                        const SizedBox(height: 4),
                        Text('合计 ${DictService.totalWords} 词条，全部离线可用', style: dt.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: cs.primary)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text('每个词条包含：音标、中文多义项（按词性分行）、英文释义、词形变化、柯林斯星级、牛津 3000 标志、考试标签（中考/高考/四六级/考研/雅思/托福/GRE）、词性频率。',
                    style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5)),
                const SizedBox(height: 18),
                Text('在线词库（下载后离线可用）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.primary)),
                const SizedBox(height: 8),
                for (final pack in DictService.packs) ...[
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(pack.name, style: dt.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
                                    const SizedBox(height: 2),
                                    Text(pack.desc, style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                                    const SizedBox(height: 2),
                                    Text('${pack.count} 词条 · ${pack.sizeMb} MB',
                                        style: dt.bodySmall?.copyWith(color: cs.outline)),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (_progress.containsKey(pack.id))
                                SizedBox(
                                  width: 72,
                                  child: Column(
                                    children: [
                                      LinearProgressIndicator(value: _progress[pack.id] == 0 ? null : _progress[pack.id]),
                                      const SizedBox(height: 4),
                                      Text('${((_progress[pack.id] ?? 0) * 100).toStringAsFixed(0)}%',
                                          style: dt.bodySmall),
                                    ],
                                  ),
                                )
                              else if (installed.contains(pack.id))
                                OutlinedButton(
                                  onPressed: () => _remove(pack),
                                  child: const Text('已下载 · 删除'),
                                )
                              else
                                FilledButton.tonal(
                                  onPressed: () => _download(pack),
                                  child: const Text('下载'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  '词包托管在 GitHub（github.com/lwluiluidadashun/lw-english-pro 的 Releases），下载后保存在本机，不联网也能查；卸载或清除 App 数据后需重新下载。',
                  style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5),
                ),
              ],
            ),
    );
  }
}
