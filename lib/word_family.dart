// 词族分区（低风险版）：把点词弹窗已有的几类词族数据聚合成一个统一展示区。
//
// 数据源边界（如实说明）：
// - 同义词：来自在线词典（有道/维基），联网可用；
// - 反义词：来自在线词典 Free Dictionary（维基词典语料，CC BY-SA 4.0），
//   v2.33.0 新增。**有道不提供反义词**（实测其响应里 antonym/反义 出现 0 次），
//   故反义词只在联网且 Free Dictionary 命中时才有；
// - 同根词：本地词典 DictService.sameRoot，离线可用；
// - 常用搭配：本地词典 DictService.relatedPhrases，离线可用。
// 形近词走**局部语义图**的 confusable 关系（离线，ECDICT resemble.txt），
// 不在本区重复展示——同一屏给两处相同内容就是冗余。
//
// 纯函数，无 Flutter 依赖，便于单测；UI 层只负责把结果渲染成 chip。

class WordFamilyGroup {
  final String label;
  final List<String> words;
  /// 数据来源标注（v2.33.0）：界面上如实告诉用户这一组词从哪来。
  /// 空串表示未标注（保持向后兼容）。
  final String sourceNote;

  const WordFamilyGroup({
    required this.label,
    required this.words,
    this.sourceNote = '',
  });
}

/// 聚合词族数据。固定顺序：同义词 → 反义词 → 同根词 → 常用搭配。
/// 空组剔除；大小写不敏感跨组去重（同义词优先，先到先得）；组内保留原顺序；
/// 每组最多 [maxPerGroup] 个，避免 chip 刷屏。
List<WordFamilyGroup> buildWordFamily({
  Iterable<String> synonyms = const [],
  Iterable<String> antonyms = const [],
  Iterable<String> sameRoot = const [],
  Iterable<String> phrases = const [],
  int maxPerGroup = 8,
}) {
  final seen = <String>{};
  final out = <WordFamilyGroup>[];

  void add(String label, Iterable<String> src, {String sourceNote = ''}) {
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
    if (picked.isNotEmpty) {
      out.add(WordFamilyGroup(label: label, words: picked, sourceNote: sourceNote));
    }
  }

  add('同义词', synonyms, sourceNote: '在线');
  add('反义词', antonyms, sourceNote: '在线·维基词典');
  add('同根词', sameRoot, sourceNote: '离线');
  add('常用搭配', phrases, sourceNote: '离线');
  return out;
}
