// 整篇解析结果一览：把 `AppDb.listAnalyses` 真正用起来，
// 解决「导入完只有一句提示、不知道去哪看、只能一句句点 ✦AI」的问题。
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../analysis.dart';
import '../db.dart';

/// [onJumpToLine] 点条目跳回该句并打开句解弹窗，口径与全篇词汇表一致。
Future<void> showWholeAnalysisOverviewSheet(
  BuildContext context, {
  required int materialId,
  required int lineCount,
  required List<String> lines,
  required void Function(int lineIndex) onJumpToLine,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _OverviewSheet(
      materialId: materialId,
      lineCount: lineCount,
      lines: lines,
      onJumpToLine: onJumpToLine,
    ),
  );
}

class _OverviewSheet extends StatefulWidget {
  final int materialId;
  final int lineCount;
  final List<String> lines;
  final void Function(int lineIndex) onJumpToLine;
  const _OverviewSheet({
    required this.materialId,
    required this.lineCount,
    required this.lines,
    required this.onJumpToLine,
  });

  @override
  State<_OverviewSheet> createState() => _OverviewSheetState();
}

class _OverviewSheetState extends State<_OverviewSheet> {
  late final Future<Map<int, String>> _future =
      AppDb.instance.listAnalyses(widget.materialId, texts: widget.lines);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.72,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('整篇解析一览', style: Theme.of(context).textTheme.titleLarge),
          ),
          FutureBuilder<Map<int, String>>(
            future: _future,
            builder: (_, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Expanded(child: Center(child: CircularProgressIndicator()));
              }
              if (snap.hasError) {
                return Expanded(
                  child: Center(child: Text('读取解析结果失败：${snap.error}')),
                );
              }
              final rows = snap.data ?? {};
              final indexes = rows.keys.where((i) => i >= 0 && i < widget.lineCount).toList()
                ..sort();
              return Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text('已解析 ${indexes.length}/${widget.lineCount} 句',
                          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                    ),
                    Expanded(
                      child: indexes.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text('还没有解析结果\n用「全篇解析」在线/导入/端侧跑一次',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: cs.outline, height: 1.6)),
                              ),
                            )
                          : ListView.builder(
                              itemCount: indexes.length,
                              itemBuilder: (_, k) {
                                final idx = indexes[k];
                                final a = _summarize(rows[idx] ?? '');
                                return ListTile(
                                  leading: CircleAvatar(
                                    radius: 14,
                                    child: Text('${idx + 1}', style: const TextStyle(fontSize: 11)),
                                  ),
                                  title: Text(
                                    idx < widget.lines.length ? widget.lines[idx] : '第 ${idx + 1} 句',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  subtitle: a.isEmpty
                                      ? null
                                      : Text(a, maxLines: 2, overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12)),
                                  onTap: () {
                                    Navigator.pop(context);
                                    widget.onJumpToLine(idx);
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// 列表摘要优先中文译文，其次语法要点首条；坏 payload 不炸，留空即可。
  String _summarize(String payload) {
    try {
      final a = AnalysisResult.fromJson(jsonDecode(payload) as Map<String, dynamic>);
      if (a.translation.trim().isNotEmpty) return a.translation.trim();
      if (a.grammar.isNotEmpty) return a.grammar.first;
    } catch (_) {}
    return '';
  }
}
