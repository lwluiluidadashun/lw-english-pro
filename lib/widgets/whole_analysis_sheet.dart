/// 全篇语法解析面板：整篇字幕一次交给 AI（在线 BYOK 或离线导入豆包结果）。
/// 面板只负责「拿到 AI 返回的原文」，解析与按句回填由调用方完成。
library;

import 'dart:io';

import 'package:engpro/whole_import.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 全篇解析入口结果。
typedef WholeAnalysisResult = ({String rawText, String source});

/// 弹出全篇解析面板。返回用户提供的 AI 原文 + 来源标记；取消返回 null。
Future<WholeAnalysisResult?> showWholeAnalysisSheet(
  BuildContext context, {
  required String prompt,
  String? doubaoPrompt,
  required int lineCount,
}) {
  return showModalBottomSheet<WholeAnalysisResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _WholeAnalysisSheet(
      prompt: prompt,
      doubaoPrompt: doubaoPrompt,
      lineCount: lineCount,
    ),
  );
}

class _WholeAnalysisSheet extends StatefulWidget {
  final String prompt;
  /// 复制给豆包用的提示词（带文件生成指令）；为空时回退到 [prompt]。
  /// 在线 tab 展示/发送仍用 [prompt]，两者互不污染。
  final String? doubaoPrompt;
  final int lineCount;
  const _WholeAnalysisSheet(
      {required this.prompt, this.doubaoPrompt, required this.lineCount});

  @override
  State<_WholeAnalysisSheet> createState() => _WholeAnalysisSheetState();
}

class _WholeAnalysisSheetState extends State<_WholeAnalysisSheet> {
  int _tab = 0; // 0=在线 1=离线 2=端侧
  String? _error;
  bool _importing = false;
  final TextEditingController _pasteCtrl = TextEditingController();

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  /// 豆包回复直接粘贴导入：不必先存 txt/json 再选文件。
  /// 返回结构与「导入结果文件」完全一致，调用方解析链路一行不改。
  Future<void> _submitPasted() async {
    final text = normalizePastedWhole(_pasteCtrl.text);
    if (text == null) {
      setState(() => _error = '请先粘贴内容，或用「导入结果文件」选文件');
      return;
    }
    if (!mounted) return;
    Navigator.pop(context, (rawText: text, source: 'import'));
  }

  Future<void> _copyPrompt() async {
    await Clipboard.setData(ClipboardData(text: widget.doubaoPrompt ?? widget.prompt));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('提示词已复制，粘贴给豆包可生成 .json 文件，下载后导入回来')),
    );
  }

  /// 在线路径把提示词拆成 system（格式要求）+ user（句子列表），
  /// 这里把发出去的原文摊开给用户看，不再只藏在代码里。
  Future<void> _viewPrompt() async {
    final cut = widget.prompt.indexOf('句子如下：');
    final systemPart = cut > 0 ? widget.prompt.substring(0, cut) : widget.prompt;
    await showDialog<void>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('在线解析发出的提示词'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('system（格式要求）：', style: TextStyle(fontWeight: FontWeight.bold)),
              Text(systemPart),
              const SizedBox(height: 10),
              Text('user：句子如下：+ 带行号的 ${widget.lineCount} 句字幕原文',
                  style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.prompt));
              if (dctx.mounted) Navigator.pop(dctx);
            },
            child: const Text('复制全文'),
          ),
          FilledButton(onPressed: () => Navigator.pop(dctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _pickResultFile() async {
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final files = await FilePicker.pickFiles(type: FileType.any);
      if (files.isEmpty) {
        if (mounted) setState(() => _importing = false);
        return;
      }
      final path = files.single.path;
      if (path == null) {
        if (mounted) setState(() => _importing = false);
        return;
      }
      final content = await File(path).readAsString();
      if (!mounted) return;
      Navigator.pop(context, (rawText: content, source: 'import'));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '读取失败：$e';
        _importing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        left: 16, right: 16, bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('全篇语法解析', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('共 ${widget.lineCount} 句，一次解析后自动分配到每句后面。',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: const Text('在线 AI'),
                  selected: _tab == 0,
                  onSelected: (_) => setState(() => _tab = 0),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ChoiceChip(
                  label: const Text('端侧模型'),
                  selected: _tab == 2,
                  onSelected: (_) => setState(() => _tab = 2),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ChoiceChip(
                  label: const Text('导入结果'),
                  selected: _tab == 1,
                  onSelected: (_) => setState(() => _tab = 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_tab == 0) ...[
            Text('点发送后，会用你配置好的 AI 一次性解析全篇并返回。',
                style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.send),
              label: const Text('发送到 AI 解析全篇'),
              onPressed: () => Navigator.pop(
                context,
                (rawText: '__ONLINE__', source: 'online'),
              ),
            ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              icon: const Icon(Icons.visibility_outlined, size: 16),
              label: const Text('查看提示词'),
              onPressed: _viewPrompt,
            ),
          ] else if (_tab == 2) ...[
            const Text('用手机本地的 Qwen2.5-0.5B 逐句解析、完全离线，'
                '但质量不如豆包/在线大模型，只作没网时的兜底。'
                '首次需下载约 469MB 模型，之后不用再下；'
                '已有的在线/导入解析结果不会被覆盖。',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.smartphone),
              label: const Text('开始端侧解析'),
              onPressed: () => Navigator.pop(
                context,
                (rawText: '__ONDEVICE__', source: 'ondevice'),
              ),
            ),
          ] else ...[
            const Text('1）复制提示词 → 粘贴给豆包；2）把回复粘到下面，或选文件导入。',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.copy),
                label: const Text('复制提示词'),
                onPressed: _copyPrompt,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pasteCtrl,
              maxLines: 6,
              minLines: 4,
              decoration: const InputDecoration(
                hintText: '把豆包的回答粘贴到这里\n（JSON 数组或【句N】分段都要带行号）',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.input),
                    label: const Text('导入粘贴内容'),
                    onPressed: _submitPasted,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.file_open),
                    label: Text(_importing ? '读取中…' : '导入结果文件'),
                    onPressed: _importing ? null : _pickResultFile,
                  ),
                ),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
          ],
        ],
        ),
      ),
    );
  }
}
