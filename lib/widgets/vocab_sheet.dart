// 全篇字幕词汇表面板：复用本地词库，按频次/难度排序，点词跳回原句。
// 分析本身是纯函数（vocab_analysis.dart），本文件只负责展示与交互。
import 'package:material_ui/material_ui.dart';

import '../dict.dart' show DictService;
import '../vocab_analysis.dart';

/// 打开全篇词汇表。
/// [lines] 字幕正文；[savedWords] 生词本词头集合；[onJumpToLine] 点词跳回原句的回调。
Future<void> showVocabSheet(
  BuildContext context, {
  required List<String> lines,
  required Set<String> savedWords,
  required void Function(int lineIndex) onJumpToLine,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => VocabSheet(
      lines: lines,
      savedWords: savedWords,
      onJumpToLine: onJumpToLine,
    ),
  );
}

class VocabSheet extends StatefulWidget {
  final List<String> lines;
  final Set<String> savedWords;
  final void Function(int lineIndex) onJumpToLine;

  const VocabSheet({
    super.key,
    required this.lines,
    required this.savedWords,
    required this.onJumpToLine,
  });

  @override
  State<VocabSheet> createState() => _VocabSheetState();
}

class _VocabSheetState extends State<VocabSheet> {
  VocabSort _sort = VocabSort.frequency;
  VocabFilter _filter = VocabFilter.none;
  late final List<VocabRow> _rows;

  @override
  void initState() {
    super.initState();
    _rows = analyzeVocabulary(
      widget.lines,
      lookup: DictService.lookup,
      savedWords: widget.savedWords,
    );
  }

  List<VocabRow> get _visible {
    final rows = switch (_filter) {
      VocabFilter.none => _rows,
      VocabFilter.savedOnly => _rows.where((r) => r.isSaved).toList(),
      VocabFilter.examOnly => _rows.where((r) => r.examLabels.isNotEmpty).toList(),
    };
    // 排序键与纯函数一致，这里按当前口径重排已算好的行。
    final out = List<VocabRow>.from(rows);
    if (_sort == VocabSort.frequency) {
      out.sort((a, b) {
        final fa = a.freq ?? 1 << 62;
        final fb = b.freq ?? 1 << 62;
        final c = fa.compareTo(fb);
        return c != 0 ? c : b.count.compareTo(a.count);
      });
    } else {
      out.sort((a, b) {
        final c = b.difficultyScore.compareTo(a.difficultyScore);
        return c != 0 ? c : b.count.compareTo(a.count);
      });
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = _visible;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.82,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Text('全篇词汇 · ${rows.length} 词',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                const Spacer(),
                ActionChip(
                  label: Text(_sort == VocabSort.frequency ? '按词频' : '按难度'),
                  onPressed: () => setState(() => _sort = _sort == VocabSort.frequency
                      ? VocabSort.difficulty
                      : VocabSort.frequency),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                FilterChip(
                  label: const Text('全部'),
                  selected: _filter == VocabFilter.none,
                  onSelected: (_) => setState(() => _filter = VocabFilter.none),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('生词本'),
                  selected: _filter == VocabFilter.savedOnly,
                  onSelected: (_) => setState(() => _filter = VocabFilter.savedOnly),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('考试词'),
                  selected: _filter == VocabFilter.examOnly,
                  onSelected: (_) => setState(() => _filter = VocabFilter.examOnly),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: rows.isEmpty
                ? const Center(child: Text('暂无符合条件的词'))
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final r = rows[i];
                      final labels = r.examLabels.join('/');
                      return ListTile(
                        title: Row(
                          children: [
                            Text(r.word,
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: cs.primary)),
                            if (r.isSaved)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Icon(Icons.bookmark, size: 13, color: cs.primary),
                              ),
                          ],
                        ),
                        subtitle: Text(
                          '出现 ${r.count} 次 · 第 ${r.lineIndexes.map((x) => x + 1).join(',')} 句'
                          '${labels.isEmpty ? '' : ' · $labels'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: r.freq == null
                            ? null
                            : Text('词频 ${r.freq}',
                                style: const TextStyle(fontSize: 11)),
                        onTap: r.lineIndexes.isEmpty
                            ? null
                            : () {
                                Navigator.of(context).pop();
                                widget.onJumpToLine(r.lineIndexes.first);
                              },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
