// v2.38.0：在线反义词接入语义图（B 方案一次到位）。
//
// 设计边界（与 v2.24.0「离线推导图不臆造近义/反义」口径并存，不冲突）：
// - 离线推导图仍不臆造反义词；本模块只在**联网拿到真实反义词**时追加 contrast 关系。
// - 每条追加关系都带 source/license/note 与 pending 留痕，界面明确告诉用户
//   「这条紫色对照来自在线维基词典、未经人工核验」——与离线关系可区分。
// - 纯函数、无 Flutter 依赖：合并规则可单测；拉取失败返回原图，静默降级。
//
// 数据来源：Free Dictionary / dictionaryapi.dev（维基词典语料，CC BY-SA 4.0），
// 由 OnlineDictService.fetch 取回 antonyms；本文件只负责「清洗 + 合并」，不联网。

import 'semantic_graph.dart';

/// 在线反义词最多进图几个。
/// bad 的在线反义词实测 26 个，全塞会把 11 个节点挤光；3 个够显眼且不破坏离线结构。
const int kOnlineAntonymMax = 3;

/// 在线反义词权重起点（递减）。离线关系最高 90（词形变化），
/// 95 起保证在线反义词稳定排在最前、不被 11 节点上限截掉。
const int kOnlineAntonymBaseWeight = 95;

const String _kOnlineSource = '在线·维基词典 (Free Dictionary)';
const String _kOnlineLicense = 'CC BY-SA 4.0';
const String _kOnlineNote = '在线反义词，未经人工核验';

/// 词频查询回调：返回该词的词频排名（越小越常用）；无词条/无词频返回 null。
///
/// 故意用回调而不是直接 import 词典层：本文件保持「纯 Dart、无 Flutter 依赖」，
/// 便于单测直接注入假词频（见 test/semantic_graph_online_test.dart）。
typedef WordFrequencyRank = int? Function(String word);

/// 收集阶段的硬上限：防止异常数据源返回海量反义词把内存/排序拖垮。
/// 实测 Free Dictionary 单词最多 26 个，此上限只作兜底。
const int _kCollectHardCap = 512;

/// 清洗在线反义词：去空、去首尾、大小写不敏感去重、
/// 剔除中心词自身、剔除图中已有的 target（如 bad 图里已有 poor/evil 就不再重复加）。
///
/// v2.40.0：排序口径由「数据源原序（字母序）」改为「**按词频排名升序**」——
/// 数据源返回的是字母序（bad 的 26 个反义词里 good 排第 11），限量取前 3 就会
/// 只剩 adequate/advantageous/beneficial，最典型的 good 反而进不了图。
/// 传入 [frequencyRank] 时按常用度优先；不传则保持数据源原序（向后兼容）。
///
/// [existingTargets] 传入图中已有节点的 target；[max] 限制最终条数。
List<String> cleanOnlineAntonyms(
  Iterable<String> raw, {
  required String centerWord,
  Iterable<String> existingTargets = const <String>[],
  int max = kOnlineAntonymMax,
  WordFrequencyRank? frequencyRank,
}) {
  final center = centerWord.trim().toLowerCase();
  final seen = <String>{
    for (final t in existingTargets) t.trim().toLowerCase(),
  };
  if (center.isNotEmpty) seen.add(center);
  final out = <String>[];
  for (final item in raw) {
    final w = item.trim();
    if (w.isEmpty) continue;
    final key = w.toLowerCase();
    if (seen.contains(key)) continue;
    seen.add(key);
    out.add(w);
    if (out.length >= _kCollectHardCap) break;
  }
  if (frequencyRank != null && out.length > 1) {
    out.sort((String a, String b) {
      final ra = frequencyRank(a);
      final rb = frequencyRank(b);
      // 无词频的排在有词频的后面（不臆造数值），同组按字母序保证结果稳定。
      if (ra == null && rb == null) {
        return a.toLowerCase().compareTo(b.toLowerCase());
      }
      if (ra == null) return 1;
      if (rb == null) return -1;
      final c = ra.compareTo(rb);
      return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
    });
  }
  if (out.length <= max) return List<String>.unmodifiable(out);
  return List<String>.unmodifiable(out.take(max));
}

/// 把清洗后的在线反义词合并进图，返回**新图**（不改原图）。
///
/// - antonyms 为空 ⇒ 原样返回 graph（失败/无词/断网静默降级）。
/// - 每条反义词生成一条 contrast 关系，权重 95/94/93，
///   source/license/note 标注在线来源，reviewStatus=pending。
/// - v2.40.0：传入 [frequencyRank] 时，按词频排名升序取前 [max] 个，
///   让高频反义词（如 bad→good）优先进图；不传则保持数据源原序。
/// - note 追加一句在线来源说明，界面说明区随之如实标注。
SemanticGraph mergeOnlineAntonyms(
  SemanticGraph graph, {
  required Iterable<String> antonyms,
  int max = kOnlineAntonymMax,
  WordFrequencyRank? frequencyRank,
}) {
  final cleaned = cleanOnlineAntonyms(
    antonyms,
    centerWord: graph.word.word,
    existingTargets: graph.relations.map((SemanticRelation r) => r.target),
    max: max,
    frequencyRank: frequencyRank,
  );
  if (cleaned.isEmpty) return graph;

  final added = <SemanticRelation>[];
  for (var i = 0; i < cleaned.length; i++) {
    final target = cleaned[i];
    added.add(SemanticRelation(
      relId: 'online-antonym-${target.toLowerCase()}',
      target: target,
      type: 'contrast',
      weight: kOnlineAntonymBaseWeight - i,
      targetGloss: '',
      senseScope: '',
      reviewStatus: 'pending',
      manualDraft: true,
      source: _kOnlineSource,
      license: _kOnlineLicense,
      note: _kOnlineNote,
    ));
  }

  final note = graph.note.trim().isEmpty
      ? '在线反义词：来自 Free Dictionary／维基词典（CC BY-SA 4.0），未经人工核验。'
      : '${graph.note.trim()} '
          '另：紫色对照（反义）节点由在线维基词典提供（CC BY-SA 4.0），未经人工核验。';

  return SemanticGraph(
    schemaVersion: graph.schemaVersion,
    generatedAt: graph.generatedAt,
    note: note,
    word: graph.word,
    relations: List<SemanticRelation>.unmodifiable(<SemanticRelation>[
      ...graph.relations,
      ...added,
    ]),
    distinctions: graph.distinctions,
    uiHint: graph.uiHint,
  );
}

/// 图里是否含在线来源的关系（界面说明区据此切换文案）。
bool hasOnlineRelations(SemanticGraph graph) => graph.relations.any(
      (SemanticRelation r) => r.source.startsWith('在线·'),
    );
