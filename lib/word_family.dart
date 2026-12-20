// 词族分区（低风险版）：把点词弹窗已有的三类词族数据聚合成一个统一展示区。
//
// 数据源边界（如实说明）：
// - 同义词：来自在线词典（有道/维基），联网可用；
// - 同根词：本地词典 DictService.sameRoot，离线可用；
// - 常用搭配：本地词典 DictService.relatedPhrases，离线可用。
// 反义词、形近词本地词典无可靠字段，欧路那种思维导图不实现——
// 不臆造数据，只把已有的三类数据聚到一起、去重、限幅。
//
// 纯函数，无 Flutter 依赖，便于单测；UI 层只负责把结果渲染成 chip。

class WordFamilyGroup {
  final String label;
  final List<String> words;

  const WordFamilyGroup({required this.label, required this.words});
}

/// 聚合三类词族数据。固定顺序：同义词 → 同根词 → 常用搭配。
/// 空组剔除；大小写不敏感跨组去重（同义词优先，先到先得）；组内保留原顺序；
/// 每组最多 [maxPerGroup] 个，避免 chip 刷屏。
List<WordFamilyGroup> buildWordFamily({
  Iterable<String> synonyms = const [],
  Iterable<String> sameRoot = const [],
  Iterable<String> phrases = const [],
  int maxPerGroup = 8,
}) {
  final seen = <String>{};
  final out = <WordFamilyGroup>[];

  void add(String label, Iterable<String> src) {
    final picked = <String>[];
    for (final raw in src) {
      final w = raw.trim();
      if (w.isEmpty) continue;
      final key = w.toLowerCase();
      if (seen.contains(key)) continue;
      seen.add(key);
      picked.add(w);
      if (picked.length >= maxPerGroup) break;
    }
    if (picked.isNotEmpty) out.add(WordFamilyGroup(label: label, words: picked));
  }

  add('同义词', synonyms);
  add('同根词', sameRoot);
  add('常用搭配', phrases);
  return out;
}
