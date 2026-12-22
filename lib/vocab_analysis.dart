// 全篇字幕词汇分析纯函数层：遍历字幕 → 分词 → 查本地词库 → 聚合 → 排序。
// 零新依赖、零 schema 变更；查词通过回调注入，本层不碰 IO / DB / UI。
library;

import 'dict.dart' show DictEntry;
import 'srt.dart' show tokenizeLine, isWordToken;

/// 排序口径。
enum VocabSort { frequency, difficulty }

/// 过滤口径。
enum VocabFilter { none, savedOnly, examOnly }

/// 一个词条在全篇字幕中的聚合结果。
class VocabRow {
  /// 归并后的词头（取词库 entry.word；查不到则用小写原文）。
  final String word;
  final int count;

  /// 出现的句子序号（0 基），去重升序。
  final List<int> lineIndexes;

  /// 词库元数据；查不到时为 null / 空，绝不编造。
  final int? freq;
  final int collins;
  final bool oxford;
  final List<String> examLabels;

  /// 是否已在生词本。
  final bool isSaved;

  const VocabRow({
    required this.word,
    required this.count,
    required this.lineIndexes,
    required this.freq,
    required this.collins,
    required this.oxford,
    required this.examLabels,
    required this.isSaved,
  });

  /// 难度分：按考试阶段权重取最高档（GRE/雅思 > 考研/六级 > 四级 > 高考 > 中考），
  /// 再叠加柯林斯星级。未知词（freq 为 null）视为最难，排前。
  /// 只数标签个数会把「中考+四级」错判成比「GRE+雅思」更难，故用阶段权重。
  static const _stage = {
    'GRE': 7,
    '雅思': 6,
    '托福': 6,
    '考研': 5,
    '六级': 4,
    '四级': 3,
    '高考': 2,
    '中考': 1,
  };

  int get difficultyScore {
    if (freq == null) return 1000000;
    var stage = 0;
    for (final label in examLabels) {
      final w = _stage[label] ?? 0;
      if (w > stage) stage = w;
    }
    return stage * 100 + collins * 10 + (oxford ? 5 : 0);
  }
}

/// 分析全篇字幕。
/// - [lines]：字幕正文（已去掉中文译文行）。
/// - [lookup]：查词回调，调用方注入本地词库（可自行做大小写/词形归一）。
/// - [savedWords]：生词本词头集合（小写）。
/// - [sort] / [filter]：排序与过滤口径。
List<VocabRow> analyzeVocabulary(
  List<String> lines, {
  required DictEntry? Function(String raw) lookup,
  Set<String> savedWords = const {},
  VocabSort sort = VocabSort.frequency,
  VocabFilter filter = VocabFilter.none,
}) {
  final acc = <String, _Acc>{};
  for (var li = 0; li < lines.length; li++) {
    final toks = tokenizeLine(lines[li]);
    for (final t in toks) {
      if (!isWordToken(t)) continue;
      final entry = lookup(t);
      final key = (entry?.word ?? t.toLowerCase()).toLowerCase();
      if (key.isEmpty) continue;
      final a = acc.putIfAbsent(key, () => _Acc(entry));
      a.count++;
      if (!a.lines.contains(li)) a.lines.add(li);
    }
  }

  final rows = acc.entries.map((e) {
    final a = e.value;
    final entry = a.entry;
    return VocabRow(
      word: e.key,
      count: a.count,
      lineIndexes: [...a.lines]..sort(),
      freq: entry?.freq,
      collins: entry?.collins ?? 0,
      oxford: entry?.oxford ?? false,
      examLabels: entry?.examLabels ?? const [],
      isSaved: savedWords.contains(e.key),
    );
  }).toList();

  final filtered = switch (filter) {
    VocabFilter.none => rows,
    VocabFilter.savedOnly => rows.where((r) => r.isSaved).toList(),
    VocabFilter.examOnly => rows.where((r) => r.examLabels.isNotEmpty).toList(),
  };

  switch (sort) {
    case VocabSort.frequency:
      // 常用词（freq 小）在前；未知词（null）排最后；同频按出现次数多者在前。
      filtered.sort((a, b) {
        final fa = a.freq ?? 1 << 62;
        final fb = b.freq ?? 1 << 62;
        final c = fa.compareTo(fb);
        return c != 0 ? c : b.count.compareTo(a.count);
      });
      break;
    case VocabSort.difficulty:
      // 难/值得学的在前；同难度按出现次数多者在前。
      filtered.sort((a, b) {
        final c = b.difficultyScore.compareTo(a.difficultyScore);
        return c != 0 ? c : b.count.compareTo(a.count);
      });
      break;
  }
  return filtered;
}

class _Acc {
  final DictEntry? entry;
  int count = 0;
  final List<int> lines = <int>[];
  _Acc(this.entry);
}
