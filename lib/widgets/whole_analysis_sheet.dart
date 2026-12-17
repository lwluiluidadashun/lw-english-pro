/// 全篇语法解析面板：整篇字幕一次交给 AI（在线 BYOK 或离线导入豆包结果）。
/// 面板只负责「拿到 AI 返回的原文」，解析与按句回填由调用方完成。
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 全篇解析入口结果。
typedef WholeAnalysisResult = ({String rawText, String source});

/// 弹出全篇解析面板。返回用户提供的 AI 原文 + 来源标记；取消返回 null。
Future<WholeAnalysisResult?> showWholeAnalysisSheet(
  BuildContext context, {
  required String prompt,
  required int lineCount,
}) {
  return showModalBottomSheet<WholeAnalysisResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _WholeAnalysisSheet(prompt: prompt, lineCount: lineCount),
  );
}

class _WholeAnalysisSheet extends StatefulWidget {
  final String prompt;
  final int lineCount;
  const _WholeAnalysisSheet({required this.prompt, required this.lineCount});

  @override
  State<_WholeAnalysisSheet> createState() => _WholeAnalysisSheetState();
}

class _WholeAnalysisSheetState extends State<_WholeAnalysisSheet> {
  int _tab = 0; // 0=在线 1=离线
  String? _error;
  bool _importing = false;

  Future<void> _copyPrompt() async {
    await Clipboard.setData(ClipboardData(text: widget.prompt));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('提示词已复制，粘贴给豆包后把结果导入回来')),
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
          ] else if (_tab == 2) ...[
            const Text('用手机本地的 Qwen2.5 模型逐句解析语法，完全离线。'
                '首次需下载约 469MB 模型，之后不用再下。',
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
            const Text('1）复制提示词 → 粘贴给豆包；2）把豆包回复存成 txt/json → 导入。',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('复制提示词'),
                  onPressed: _copyPrompt,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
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
    );
  }
}
