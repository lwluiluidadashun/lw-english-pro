import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../analysis_level.dart';
import '../db.dart';
import '../dict.dart';
import '../export.dart';
import '../settings.dart';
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

  @override
  void initState() {
    super.initState();
    _base = TextEditingController(text: AppSettings.aiBaseUrl);
    _key = TextEditingController(text: AppSettings.aiApiKey);
    _model = TextEditingController(text: AppSettings.aiModel);
    _rate = AppSettings.ttsRate;
    _level = AppSettings.analysisLevel;
  }

  @override
  void dispose() {
    _base.dispose();
    _key.dispose();
    _model.dispose();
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
            '李武英语进阶 v2.13.0\n'
            '离线优先 · 在线增强（BYOK）\n'
            '离线词典：ECDICT 富词库，约 ${DictService.ready ? DictService.baseWordCount : 58261} 主词条 + 887 常用短语\n'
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
