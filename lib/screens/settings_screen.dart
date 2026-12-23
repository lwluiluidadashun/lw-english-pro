import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../analysis_level.dart';
import '../db.dart';
import '../dict.dart';
import '../export.dart';
import '../model_download.dart';
import '../semantic_graph.dart';
import '../semantic_graph_derived.dart';
import '../settings.dart';
import '../widgets/semantic_graph_preview.dart';
import 'dict_screen.dart';
import 'dict_sources_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _base;
  late TextEditingController _key;
  late TextEditingController _model;
  late double _rate;
  late String _level;
  bool _showKey = false;
  bool _busy = false;
  // 已下载模型：逻辑名 → (绝对路径, 实际字节)。仅展示真正存在的，不虚构 0 字节条目。
  final Map<String, ({String path, int bytes})> _downloadedModels = {};

  /// v2.29.0：局部语义图收录的词（读 index.json，单一事实源，不在源码里抄一份）。
  /// 空列表＝还没读到或读取失败；chip 区如实提示，不静默。
  List<String> _graphWords = const <String>[];

  /// v2.30.0：收录词搜索框。
  /// 只搜「有图的词」（索引内的），不搜全量词库——搜到没图的词点进去只会显示
  /// 「本词暂无内容包」，那又是一次「功能不存在」。
  final TextEditingController _graphSearchController = TextEditingController();
  String _graphQuery = '';

  @override
  void initState() {
    super.initState();
    _base = TextEditingController(text: AppSettings.aiBaseUrl);
    _key = TextEditingController(text: AppSettings.aiApiKey);
    _model = TextEditingController(text: AppSettings.aiModel);
    _rate = AppSettings.ttsRate;
    _level = AppSettings.analysisLevel;
    _loadDownloadedModels();
    _loadGraphWords();
  }

  /// 读语义图索引里的收录词清单（只读离线；失败不抛、不白屏、不阻断设置页）。
  Future<void> _loadGraphWords() async {
    try {
      final raw = await rootBundle.loadString(kSemanticGraphIndexAsset);
      final parsed = parseSemanticGraphIndex(raw);
      if (!parsed.ok) return;
      final words = parsed.index!.words;
      if (!mounted) return;
      setState(() => _graphWords = words);
    } catch (_) {
      // 索引读不到：保留空列表，由 chip 区如实提示。
    }
  }

  /// v2.29.0：收录词的直达 chip。点哪个词，直接打开那个词的图。
  /// v2.30.0：词扩到 12 个后再全铺开会把设置页撑得很长 ⇒
  ///   ① 加搜索框（就地筛选）；
  ///   ② 芯片最多列 kGraphWordChipLimit 个，超出的给「搜索全部」入口，不静默丢掉。
  /// v2.31.0：搜索范围放开到**全量离线词库**（58,261 词）——
  /// 搜到的词分两类：精图词（12 个人工核验过的）与普通词（词典推导），
  /// 界面上用「·」角标区分，点谁看谁的图。
  Widget _buildGraphWordChips(ColorScheme cs) {
    if (_graphWords.isEmpty) {
      return Text('正在读取收录词清单…（若一直为空，说明本地内容包未安装或已损坏）',
          style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5));
    }
    final q = _graphQuery.trim();
    // 搜索结果：精图词优先，其余来自全量词库（v2.31.0）。
    final curatedSet = _graphWords.toSet();
    final dictWords = q.isEmpty ? const <String>[] : DictService.searchWords(q, limit: 200);
    final hits = searchGraphWords(
      query: q,
      graphWords: _graphWords,
      dictWords: dictWords,
      curated: curatedSet,
      limit: 60,
    );
    final shown = hits.take(kGraphWordChipLimit).toList(growable: false);
    final rest = hits.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _graphSearchController,
          onChanged: (String v) => setState(() => _graphQuery = v),
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search, size: 18),
            hintText: '搜词典里的词（共 ${DictService.searchableWordCount} 个）',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          ),
        ),
        const SizedBox(height: 8),
        if (shown.isEmpty)
          Text(
            q.isEmpty
                ? '正在读取收录词清单…'
                : '词典里没有匹配「$q」的词。换个拼法试试（可只输入前几个字母）。',
            style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: shown.map((GraphWordHit h) {
              return ActionChip(
                // 精图词不加角标；推导词加「·」表示「词典推导，非人工核验」。
                label: Text(h.isCurated ? h.word : '${h.word} ·'),
                onPressed: () => showSemanticGraphPreview(context, initialWord: h.word),
                backgroundColor: cs.surfaceContainerLow,
                labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: cs.onSurfaceVariant),
                side: BorderSide(color: cs.outlineVariant),
              );
            }).toList(),
          ),
        if (rest > 0) ...[
          const SizedBox(height: 8),
          Text('还有 $rest 个词没显示，继续输入可缩小范围。',
              style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5)),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () => showSemanticGraphPreview(context),
            icon: const Icon(Icons.search, size: 16),
            label: const Text('打开语义图浏览器'),
          ),
        ],
      ],
    );
  }

  /// 扫描 supportDir 下各档位模型文件（纯路径来自 modelRelativePath），只列存在的。
  Future<void> _loadDownloadedModels() async {
    _downloadedModels.clear();
    try {
      final dir = await getApplicationSupportDirectory();
      for (final name in kCleanableModelNames) {
        final f = File(p.join(dir.path, modelRelativePath(name)));
        if (f.existsSync()) {
          final len = f.lengthSync();
          if (len > 0) _downloadedModels[name] = (path: f.path, bytes: len);
        }
      }
    } catch (_) {
      // 扫描失败不阻断设置页；列表留空，用户仍可用其他功能。
    }
    if (mounted) setState(() {});
  }

  /// 删除单个模型：二次确认 → 删 → 重扫。失败给明确提示，不静默。
  Future<void> _deleteModel(String name) async {
    final info = _downloadedModels[name];
    if (info == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除模型'),
        content: Text('确定删除 $name（${formatModelSize(info.bytes)}）？\n'
            '只删模型文件，视频/字幕/词库不受影响。下次用该档位会重新下载。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final f = File(info.path);
      if (f.existsSync()) f.deleteSync();
      messenger.showSnackBar(SnackBar(content: Text('已删除 $name，释放 ${formatModelSize(info.bytes)}')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('删除失败：$e')));
    }
    await _loadDownloadedModels();
  }

  @override
  void dispose() {
    _base.dispose();
    _key.dispose();
    _model.dispose();
    _graphSearchController.dispose();
    super.dispose();
  }

  Future<void> _saveAi() async {
    await AppSettings.setAi(_base.text, _key.text, _model.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('AI 设置已保存')));
  }

  void _applyPreset(String base, String model) {
    setState(() {
      _base.text = base;
      _model.text = model;
    });
  }

  Future<void> _exportBackup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await AppDb.instance.exportAll();
      final json = const JsonEncoder.withIndent('  ').convert(data);
      Directory dir;
      try {
        dir = (await getExternalStorageDirectory())!;
      } catch (_) {
        dir = await getApplicationDocumentsDirectory();
      }
      final now = DateTime.now();
      final ts = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
      final f = File(p.join(dir.path, 'engpro_backup_$ts.json'));
      await f.writeAsString(json);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('备份已导出'),
          content: SelectableText(
            '已保存 ${(data['words'] as List).length} 个生词、${(data['daily_stats'] as List).length} 天记录\n\n路径：\n${f.path}',
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 导出 CSV：写到外部存储目录，复刻备份的落盘路径策略
  Future<void> _exportCsv(bool sentences) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final csv = sentences ? await buildSentencesCsv() : await buildWordsCsv();
      Directory dir;
      try {
        dir = (await getExternalStorageDirectory())!;
      } catch (_) {
        dir = await getApplicationDocumentsDirectory();
      }
      final name = exportFileName(sentences ? '难句' : '生词', DateTime.now());
      final f = File(p.join(dir.path, name));
      await writeExport(f.path, csv);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('${sentences ? '难句' : '生词'}已导出'),
          content: SelectableText('CSV（带 BOM，Excel 直接打开不乱码）：\n${f.path}',
              style: const TextStyle(fontSize: 13, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importBackup() async {
    if (_busy) return;
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final src = files.first.path;
    if (src == null) return;
    if (p.extension(src).toLowerCase() != '.json') {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请选择备份 .json 文件')));
      return;
    }
    setState(() => _busy = true);
    try {
      final txt = await File(src).readAsString();
      final data = jsonDecode(txt) as Map<String, dynamic>;
      if (data['app'] != 'engpro') {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('不是本 App 的备份文件')));
        return;
      }
      final r = await AppDb.instance.importAll(data);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('导入完成：新增生词 ${r['words']} 个，合并统计 ${r['stats']} 天')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导入失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _header('外观 · 皮肤', cs),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (var i = 0; i < appSkins.length; i++)
                ChoiceChip(
                  avatar: CircleAvatar(radius: 8, backgroundColor: appSkins[i].seed),
                  label: Text(appSkins[i].name),
                  selected: AppSettings.skinIndex == i,
                  onSelected: (_) async {
                    await AppSettings.setSkin(i);
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (var i = 0; i < 3; i++)
                ChoiceChip(
                  label: Text(['跟随系统', '浅色', '深色'][i]),
                  selected: AppSettings.themeModeIndex == i,
                  onSelected: (_) async {
                    await AppSettings.setThemeMode(i);
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(),
          _header('AI 增强（可选 · 联网用，BYOK）', cs),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(label: const Text('DeepSeek'), onPressed: () => _applyPreset('https://api.deepseek.com/v1', 'deepseek-flash')),
              ActionChip(label: const Text('Groq'), onPressed: () => _applyPreset('https://api.groq.com/openai/v1', 'llama-3.3-70b-versatile')),
              ActionChip(label: const Text('Gemini'), onPressed: () => _applyPreset('https://generativelanguage.googleapis.com/v1beta/openai', 'gemini-2.0-flash')),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _base,
            decoration: const InputDecoration(labelText: 'Base URL', hintText: 'https://api.deepseek.com/v1', border: OutlineInputBorder()),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _key,
            obscureText: !_showKey,
            decoration: InputDecoration(
              labelText: 'API Key',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showKey = !_showKey),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
              '当前密钥：${AppSettings.maskApiKey(AppSettings.aiApiKey)}（本机保存，建议用专属小额度 Key）',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _model,
            decoration: const InputDecoration(labelText: '模型名', hintText: 'deepseek-flash', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(onPressed: _saveAi, icon: const Icon(Icons.save_outlined), label: const Text('保存 AI 设置')),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _level,
            decoration: const InputDecoration(
              labelText: '语法分析目标（按谁的水平讲解）',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final l in kAnalysisLevels)
                DropdownMenuItem(value: l.id, child: Text(l.label)),
            ],
            onChanged: (v) async {
              if (v == null) return;
              final messenger = ScaffoldMessenger.of(context);
              await AppSettings.setAnalysisLevel(v);
              if (!mounted) return;
              setState(() => _level = v);
              messenger.showSnackBar(
                  SnackBar(content: Text('分析目标：${analysisLevelLabel(v)}')));
            },
          ),
          const SizedBox(height: 6),
          Text('影响在线解析、全篇提示词和「复制这段提示词」；端侧小模型与已保存的解析结果不受影响。',
              style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5)),
          Text('不填也能离线使用：播放、字幕、查词、发音、生词本、复习、统计全部离线可用。AI 只用于句解和语境释义。',
              style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5)),

          const SizedBox(height: 20),
          _header('发音语速', cs),
          Row(
            children: [
              const Text('慢'),
              Expanded(
                child: Slider(
                  value: _rate,
                  min: 0.25,
                  max: 0.8,
                  divisions: 11,
                  label: _rate.toStringAsFixed(2),
                  onChanged: (v) => setState(() => _rate = v),
                  onChangeEnd: (v) async {
                    await AppSettings.setTtsRate(v);
                  },
                ),
              ),
              const Text('快'),
            ],
          ),

          const SizedBox(height: 12),
          _header('数据备份', cs),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _exportBackup,
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('导出备份 JSON'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _importBackup,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('导入备份'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('备份包含生词本、难句和学习统计；视频/音频/字幕文件不打包（体积大）。',
              style: TextStyle(fontSize: 12, color: cs.outline)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _exportCsv(false),
                  icon: const Icon(Icons.table_view_outlined),
                  label: const Text('导出生词 CSV'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _exportCsv(true),
                  icon: const Icon(Icons.format_quote),
                  label: const Text('导出难句 CSV'),
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),
          _header('语音识别模型（占手机空间）', cs),
          const SizedBox(height: 6),
          Card(
            margin: EdgeInsets.zero,
            child: _downloadedModels.isEmpty
                ? ListTile(
                    leading: Icon(Icons.storage_outlined, color: cs.primary),
                    title: const Text('未下载识别模型'),
                    subtitle: const Text('生成字幕时按所选档位下载，用不到就不占空间'),
                  )
                : Column(
                    children: [
                      for (final entry in _downloadedModels.entries)
                        ListTile(
                          dense: true,
                          leading: Icon(Icons.memory_outlined, color: cs.primary),
                          title: Text(whisperModelLabel(entry.key)),
                          subtitle: Text('已下载 ${formatModelSize(entry.value.bytes)}'),
                          trailing: TextButton(
                            onPressed: () => _deleteModel(entry.key),
                            child: const Text('删除模型'),
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 6),
          Text('只删模型文件，不影響已生成的字幕。删后下次用该档位会重新下载。',
              style: TextStyle(fontSize: 12, color: cs.outline)),

          const SizedBox(height: 20),
          _header('离线词库', cs),
          const SizedBox(height: 6),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.menu_book_outlined, color: cs.primary),
              title: const Text('词库管理'),
              subtitle: Text(DictService.ready
                  ? '标准词库 ${DictService.baseWordCount} 词条 + 短语 ${DictService.phraseCount} 条 · 已下载 ${DictService.installedPackIds.length} 个扩展词包'
                  : '标准词库（约 5.8 万词条）+ 在线下载计算机/医学/口语词包'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const DictScreen()));
                if (mounted) setState(() {});
              },
            ),
          ),

          const SizedBox(height: 20),
          _header('局部语义图（离线内容包）', cs),
          const SizedBox(height: 6),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.hub_outlined, color: cs.primary),
              title: const Text('打开局部语义图'),
              subtitle: const Text('收录 effect / movement / education / life / focus / study 六个词\n'
                  '近义 / 相关 / 对照 / 词族 / 易混 / 搭配关系图，只读离线，不需要导入任何视频或字幕'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showSemanticGraphPreview(context),
            ),
          ),
          const SizedBox(height: 10),
          // v2.29.0：按词直达。大哥原话「那些词可以查看图片在哪里点击查看」——
          // 以前只有一个总入口，"哪个词在哪里点"没有落点；这里把收录的词逐个列出来，
          // 点哪个词就直接打开那个词的图。词清单读 index.json（单一事实源），不在源码里抄一份。
          Text('按词直达（点哪个词，看哪个词的关系图）',
              style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5)),
          const SizedBox(height: 8),
          _buildGraphWordChips(cs),
          const SizedBox(height: 6),
          Text('上方搜索框可搜词典里的全部词：带「·」的是词典推导图（词族／搭配，'
              '离线词典原文推导、未人工核验），不带的是已人工核验的精图。'
              '在字幕里点中任何一个词，词条弹窗下方也会出现同一张图。',
              style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5)),

          const SizedBox(height: 20),
          _header('在线词典源（浏览器）', cs),
          const SizedBox(height: 6),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.travel_explore, color: cs.primary),
              title: const Text('在线词典源清单'),
              subtitle: const Text('免费源：剑桥 / Merriam-Webster / 有道 / 词典网 / 欧路\n付费源：牛津 / 朗文 / 柯林斯 / 麦克米伦（标注清楚）'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const DictSourcesScreen()));
                if (mounted) setState(() {});
              },
            ),
          ),

          const SizedBox(height: 20),
          _header('关于', cs),
          const SizedBox(height: 6),
          Text(
            '李武英语进阶 v2.42.0\n'
            '离线优先 · 在线增强（BYOK）\n'
            '离线词典：ECDICT 富词库（约 ${DictService.ready ? DictService.baseWordCount : 58261} 主词条 + 887 常用短语，MIT 许可）\n'
            '形近易混：1,293 组 / 3,505 词（ECDICT 形近词表，MIT 许可；只收组内至少两词在词库的组）\n'
            '搭配频率：16,498 条搭配的使用频率（wordfreq 数据 CC BY-SA 4.0；只用于排序，不进释义）\n'
            '在线能力：链接下载视频 / AI 句解（在线+离线导入）/ 在线例句（有道+维基双源接力，带中文翻译）/ 扩展词包下载 / 在线词典源',
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant, height: 1.7),
          ),
        ],
      ),
    );
  }

  Widget _header(String t, ColorScheme cs) => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.primary)),
      );
}
