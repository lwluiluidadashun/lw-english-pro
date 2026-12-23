// v2.31.0：词典推导语义图（纯离线、确定性、不臆造）。
//
// ── 为什么有这一层 ────────────────────────────────────────────────
//
// 大哥真机反馈：v2.30.0 语义图搜索框输 "good" 显示「匹配 0 / 12 个收录词」。
// v2.30.0 当时把搜索范围刻意限制在「有精图的 12 个词」，理由是：
// 「搜到一个没有内容包的词、点进去显示『本词暂无内容包』＝又一次『功能不存在』」。
//
// **这个理由成立，但结论错了。** 正确解法不是把范围缩小，而是让没精图的词
// **也有图可看**——于是有了第二通道：
//
//   精图通道：12 个词。人工逐条联网核验，9 关系 + 1 组辨析，review_status=approved。
//   推导通道：其余 58,249 个词。由**离线词典原文**确定性推导：
//     · 词形变化（ECDICT 的 x 字段，如 learn → learned/learning/learns）
//     · 同根词（去后缀同词干，如 good → goodness/goodly）
//     · 常用搭配（887 条短语库，如 good at / good for）
//
// ── 三条不可越过的底线 ────────────────────────────────────────────
//
// ① **只用词典字段，不臆造关系。** 推导只产出 word_family 与 collocation 两类，
//    都是词典里直接写着的事实；synonym/related/contrast/confusable 一律不产出
//    ——离线词库没有可靠的同义/反义/形近字段，v2.24.0 已经查实并否掉了。
// ② **推导图绝不冒充已核验。** 一律 review_status=pending、manual_draft=false
//    （内容来自词典原文，不是自编草稿）、source 写明「词典推导」、
//    reviewedBy/reviewedAt 留空。UI 上用不同的徽章与文案区分。
// ③ **纯离线、无网络、无 AI。** 本文件不 import dart:io / package:http /
//    Flutter；App 运行时不会因为这层去联网，也不接任何模型生成。
//
// ── 为什么放独立文件 ──────────────────────────────────────────────
//
// lib/semantic_graph.dart 是「内容包解析/校验」的单一事实源，CLI 校验器也用它。
// 推导层是另一类东西（运行时按词现算），混进去会让校验器与 App 职责混浊。
// 但**数据模型必须共用**（SemanticGraph / SemanticRelation / SemanticWord），
// 所以这里 import semantic_graph.dart，两个文件互相不 import ⇒ 无环。

import 'semantic_graph.dart';

/// 推导通道的来源标注（写进 source 字段，UI 也据此显示不同徽章）。
const String kDerivedSourceTag = '词典推导';

/// 推导通道的许可标注。
///
/// ⚠ v2.31.0 修正（原先那句「不含第三方词典文本」是**假话**）：
/// 推导图中心节点的 briefMeaning 取的是词库 `t` 字段首行（中文释义原文），
/// 音标取 `p` 字段、考试标签取 `g` 字段——都是 ECDICT(MIT) 的内容。
/// 因此许可口径必须如实写明：**用了 MIT 词库**，并说明用到哪一层。
/// 关系本身仍不搬第三方释义全文与例句（关系标签「复数/比较级/派生词/同词根/
/// 常用搭配」均为本项目自撰的中文类型名）。
const String kDerivedLicense =
    '词典推导（基于 ECDICT(MIT) 离线词库；含词库释义首行，不含第三方释义全文与例句）';

/// 一条推导关系：类型恒为 word_family 或 collocation。
SemanticRelation _derivedRelation({
  required String word,
  required String target,
  required String type,
  required int weight,
  required String gloss,
  required String note,
  required int ordinal,
}) {
  return SemanticRelation(
    relId: 'derived-${word.toLowerCase()}-$type-$ordinal',
    target: target,
    type: type,
    weight: weight,
    targetGloss: gloss,
    senseScope: '',
    // 推导层不冒充已核验：pending + 词典原文来源 + 无核验留痕。
    reviewStatus: 'pending',
    manualDraft: false,
    source: '$kDerivedSourceTag：本地离线词库 ECDICT(MIT) 的词形变化/同根词/短语数据，确定性推导，未人工逐条核验',
    license: kDerivedLicense,
    note: note,
  );
}

/// 解析 ECDICT 的 x 字段（词形变化），转成词族关系。
///
/// x 字段形如 `s:goods/r:better/t:best` 或 `d:learned/i:learning/p:learned/3:learns`，
/// 键的含义：
///   s 复数 / r 比较级 / t 最高级 / 0 原级还原 / i 过去式 / d 过去分词 /
///   p 过去式或过去分词 / 3 第三人称单数 / f 不规则复数
///
/// 键只用于生成中文说明与排序，**关系内容本身是词典原文**。
/// 解析不出合法目标（原级还原可能指向不在词库的词）时跳过，不硬凑。
///
/// ⚠ v2.32.0 修正（大哥 12-21 真机截图发现）：ECDICT 的 x 字段里还有 **`1:`**
/// 这个前缀，它的**值是形态标记符**（p / dp / i / s …），**不是单词**——
/// 例如 best 的 x 结尾是 `1:t`。本方法原先不认识该前缀就兜底成「词形变化」，
/// 而单字母 `t` 又刚好通过词形正则 ⇒ 图里出现一个叫「t」的假节点。
/// 修法两条同时上：①**未知前缀一律跳过**（只认白名单里的 9 个）；
/// ②**目标词必须在词库里存在**（`allowedWords` 传入时校验）。
List<SemanticRelation> deriveWordFamilyRelations({
  required String word,
  required String exchange,
  Set<String>? allowedWords,
  int maxRelations = 12,
}) {
  if (exchange.trim().isEmpty || maxRelations <= 0) return const <SemanticRelation>[];

  const Map<String, String> kindLabels = <String, String>{
    's': '复数形式',
    'r': '比较级',
    't': '最高级',
    '0': '原级',
    'i': '过去式',
    'd': '过去分词',
    'p': '过去式／过去分词',
    '3': '第三人称单数',
    'f': '不规则复数',
  };

  final out = <SemanticRelation>[];
  final seen = <String>{word.toLowerCase()};
  final parts = exchange.split('/');

  for (int i = 0; i < parts.length; i++) {
    final seg = parts[i].trim();
    final colon = seg.indexOf(':');
    if (colon <= 0) continue;
    final kind = seg.substring(0, colon).trim();
    final value = seg.substring(colon + 1).trim();
    if (value.isEmpty) continue;
    // 未知前缀（如 '1:' 形态标记）一律跳过：它的值不是单词，收进来就是假节点。
    if (!kindLabels.containsKey(kind)) continue;
    // 只取单个词（不含空格的形态），复合写法（如 "s:goods" 之外的短语）跳过。
    if (value.contains(' ')) continue;
    if (!RegExp(r"^[a-zA-Z][a-zA-Z'-]*$").hasMatch(value)) continue;
    final key = value.toLowerCase();
    if (!seen.add(key)) continue;
    // 存在性校验：不在词库里的目标一律不收（"t" 就不在词库里）。
    if (allowedWords != null && !allowedWords.contains(key)) continue;
    final label = kindLabels[kind]!;
    out.add(_derivedRelation(
      word: word,
      target: value,
      type: 'word_family',
      weight: 90 - i,
      gloss: label,
      note: '词典标注的$label形式',
      ordinal: out.length,
    ));
    if (out.length >= maxRelations) break;
  }
  return out;
}

/// 派生后缀表（用于**正向枚举**：中心词 + 后缀 → 是否是词库里的真词）。
///
/// 为什么用「正向枚举」而不是「反向切词干」：
/// 现有 DictService.sameRoot 走的是「去后缀取词干」，但后缀表里 'd' 排在
/// 'ness'/'ly' 之前 ⇒ good 被切成 goo、study 被切成 stud ⇒ 找到
/// goodness/goodly/study（实测）。反向切分有歧义，正向枚举没有：
/// 「good + ness = goodness」只要这个词真在词库里，它就是 good 的派生词。
const List<String> kDerivedDerivationalSuffixes = <String>[
  'ness', 'ly', 'ment', 'tion', 'sion', 'ity', 'able', 'ible', 'ful', 'less',
  'ous', 'ive', 'al', 'ic', 'ish', 'y', 'ing', 'er', 'est', 'age', 'ship',
  'hood', 'dom', 'ance', 'ence', 'ant', 'ent', 'ism', 'ist', 'ize', 'ise',
  'ward', 'wise', 'like', 'wise',
];

/// 由同根词列表生成词族关系。
///
/// [allowedWords] 是**词库里真实存在的词集合**（可为空表示不校验）。
/// 不在其中的词一律跳过——**推导图不许出现词库里没有的词**，这是内容真实性的底线：
/// 调用方本来就会过滤，但防线要建在推导层，免得调用方出 bug 时把不存在的词画进图里。
List<SemanticRelation> deriveSameRootRelations({
  required String word,
  required List<String> sameRootWords,
  Set<String>? allowedWords,
  int maxRelations = 12,
}) {
  if (maxRelations <= 0) return const <SemanticRelation>[];
  final out = <SemanticRelation>[];
  final seen = <String>{word.toLowerCase()};
  final allowed = allowedWords?.map((String w) => w.toLowerCase()).toSet();
  for (final raw in sameRootWords) {
    final w = raw.trim();
    if (w.isEmpty) continue;
    if (!RegExp(r"^[a-zA-Z][a-zA-Z'-]*$").hasMatch(w)) continue;
    final key = w.toLowerCase();
    if (!seen.add(key)) continue;
    if (allowed != null && !allowed.contains(key)) continue;
    out.add(_derivedRelation(
      word: word,
      target: w,
      type: 'word_family',
      weight: 80 - out.length,
      gloss: '同词根',
      note: '与中心词共享词根',
      ordinal: out.length,
    ));
    if (out.length >= maxRelations) break;
  }
  return out;
}

/// **正向枚举**派生词：中心词 + 后缀，若该词**确实在词库里**才收。
///
/// 这是同根词推导的主力（替代有缺陷的反向切词干）：
/// 「good + ness = goodness」——goodness 真在词库里，它就是 good 的派生词，
/// 不存在「good 被切成 goo」这种歧义。
///
/// [allowedWords] 必须提供（词库词集）；没有它就不产出任何派生词——
/// **宁可少画，不可画错**。
List<SemanticRelation> deriveDerivationalRelations({
  required String word,
  required Set<String> allowedWords,
  int maxRelations = 12,
}) {
  if (maxRelations <= 0 || allowedWords.isEmpty) return const <SemanticRelation>[];
  final w = word.trim().toLowerCase();
  if (w.isEmpty) return const <SemanticRelation>[];
  final out = <SemanticRelation>[];
  final seen = <String>{w};
  for (final suf in kDerivedDerivationalSuffixes) {
    final cand = '$w$suf';
    if (!seen.add(cand)) continue;
    if (!allowedWords.contains(cand)) continue;
    out.add(_derivedRelation(
      word: word,
      target: cand,
      type: 'word_family',
      weight: 78 - out.length,
      gloss: '派生词（-$suf）',
      note: '中心词加 -$suf 后缀构成，且该词在离线词库中收录',
      ordinal: out.length,
    ));
    if (out.length >= maxRelations) break;
  }
  return out;
}

/// 搭配使用频率查询回调：返回该搭配的使用频率（越大越常用）；无数据返回 null。
///
/// 故意用回调而不是直接 import 词典层：本文件保持「纯 Dart、无 Flutter 依赖」，
/// 便于单测直接注入假频率（见 test/semantic_graph_derived_test.dart）。
typedef PhraseFrequency = int? Function(String phrase);

/// 由短语库生成搭配关系。短语名整体作为一个节点（如 "good at"）。
///
/// v2.39.0：搭配按「词数升序 → 同词数按字母序」再赋权。原先按短语库原始顺序
/// （近似字母序）给 70/69/68…，导致 time 图前 6 个搭配位被
/// `a convenient time / a matter of time / a time bomb / a waste of time…`
/// 这些长搭配占满，真正高频的 `in time / on time`（2 词）排在 i/o 位被截掉。
/// 改短词优先后，常用短搭配先上图；长搭配仍在全量关系里，可从「查看全部」看到。
///
/// ⚠ v2.41.0 修正（大哥 2026-12-23：「词组搭配最好排序为使用频率高的固定搭配在前，
/// 频率低的在后」）：**「短」不等于「高频」**——`a convenient time` 也是 2 词，
/// 但实测频率只有 4.15，而 `in time` 是 6.25、`on time` 是 6.20。
/// 短词优先只是碰巧让 in time/on time 靠前，排序口径仍然是错的。
/// 现在改为按**使用频率降序**（数据源：构建期用 wordfreq 3.1.1 算好的搭配词频表，
/// zipf 值 16498 条 100% 有值），无频率的排到有频率之后（不臆造数值），
/// 同频率再按词数升序、字母序保证结果稳定。
List<SemanticRelation> deriveCollocationRelations({
  required String word,
  required List<String> phrases,
  Map<String, String> glosses = const <String, String>{},
  int maxRelations = 12,
  PhraseFrequency? phraseFrequency,
}) {
  if (maxRelations <= 0) return const <SemanticRelation>[];
  final out = <SemanticRelation>[];
  final seen = <String>{};
  final ordered = List<String>.from(phrases)
    ..sort((String a, String b) {
      // v2.41.0：频率优先（降序）；无频率的排在有频率之后。
      final fa = phraseFrequency?.call(a.trim().toLowerCase());
      final fb = phraseFrequency?.call(b.trim().toLowerCase());
      if (fa != null && fb != null) {
        final c = fb.compareTo(fa);
        if (c != 0) return c;
      } else if (fa != null) {
        return -1;
      } else if (fb != null) {
        return 1;
      }
      // 同频或都无频率：词数升序 → 字母序（保证稳定可预期）。
      final aWords = a.trim().split(RegExp(r'\s+')).length;
      final bWords = b.trim().split(RegExp(r'\s+')).length;
      if (aWords != bWords) return aWords.compareTo(bWords);
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
  for (final raw in ordered) {
    final p = raw.trim();
    if (p.isEmpty) continue;
    final key = p.toLowerCase();
    if (!seen.add(key)) continue;
    // v2.35.0：短语库 DictEntry.translation（如 first person→第一人称）此前被丢，
    // 弹窗只剩抽象 note 看不懂。这里把释义带进 targetGloss，弹窗已有显示逻辑会渲染。
    final gloss = glosses[key]?.trim() ?? '';
    // v2.39.0：全量模式下短语可能上百条，权重不得跌破 kSemanticRelationMinWeight
    // （原先 70 - out.length 在 time 这种 130+ 短语的词上会变成负数）。
    final weight = 70 - out.length;
    out.add(_derivedRelation(
      word: word,
      target: p,
      type: 'collocation',
      weight: weight < kSemanticRelationMinWeight ? kSemanticRelationMinWeight : weight,
      gloss: gloss.isEmpty ? '常用搭配' : gloss,
      note: '词典短语库收录的常用搭配',
      ordinal: out.length,
    ));
    if (out.length >= maxRelations) break;
  }
  return out;
}

/// 一组形近易混词。
///
/// 数据来自 ECDICT 官方 `resemble.txt`（MIT）：第一行 `% a, b, c` 是组内词，
/// 后面跟组说明与每个词自己的辨析句（`- word: ...`）。
///
/// **这是词典原文，不是人工核验内容**——与词族/搭配同属推导层。
class ConfusableGroup {
  /// 组内全部词（按词典原序）。
  final List<String> words;

  /// 组说明（词典原文第一句，如「这组词都有"相当，颇"的意思，其区别是：」）。
  final String summary;

  /// 每个词自己的辨析句（词典原文），键为小写词。
  final Map<String, String> notes;

  const ConfusableGroup({
    required this.words,
    required this.summary,
    required this.notes,
  });

  /// 从资产 JSON 的一格解析（`{g: 组词串, s: 摘要, n: {词: 辨析}}`）。
  ///
  /// 数据缺失或格式不对时返回 null——**宁可没有这组，不可画错**。
  static ConfusableGroup? parse(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final g = raw['g'];
    if (g is! String || g.trim().isEmpty) return null;
    final words = g.split(',').map((String e) => e.trim()).where((String e) => e.isNotEmpty).toList();
    if (words.length < 2) return null;
    final s = raw['s'];
    final n = raw['n'];
    final notes = <String, String>{};
    if (n is Map) {
      n.forEach((dynamic k, dynamic v) {
        if (k is String && v is String && v.trim().isNotEmpty) {
          notes[k.trim().toLowerCase()] = v.trim();
        }
      });
    }
    return ConfusableGroup(
      words: words,
      summary: s is String ? s.trim() : '',
      notes: notes,
    );
  }
}

/// 从形近词表里取某个词的组。
///
/// [words] 是资产解析后的 `词 → 组` 映射（见 [ConfusableGroup.parse]）。
/// 词不在表里、或数据格式不对时返回 null（**没有就什么都不画**）。
ConfusableGroup? confusableGroupFrom(Map<String, dynamic>? words, String word) {
  if (words == null || words.isEmpty) return null;
  final raw = words[word.trim().toLowerCase()];
  if (raw is! Map) return null;
  return ConfusableGroup.parse(raw.cast<String, dynamic>());
}

/// 由形近易混词表生成「易混」关系。
///
/// 每个同组词产一条 confusable 关系，简释用**该词自己的辨析句**；
/// 该词没有单独辨析句时退回组说明。
///
/// [allowedWords] 提供时，不在词库里的同组词一律跳过（图上不留点不开的节点）。
List<SemanticRelation> deriveConfusableRelations({
  required String word,
  required ConfusableGroup? group,
  Set<String>? allowedWords,
  int maxRelations = 6,
}) {
  if (group == null || maxRelations <= 0) return const <SemanticRelation>[];
  final w = word.trim().toLowerCase();
  if (w.isEmpty) return const <SemanticRelation>[];
  final out = <SemanticRelation>[];
  final seen = <String>{w};
  for (final raw in group.words) {
    final t = raw.trim();
    if (t.isEmpty) continue;
    final key = t.toLowerCase();
    if (!seen.add(key)) continue;
    if (allowedWords != null && !allowedWords.contains(key)) continue;
    final gloss = group.notes[key] ?? group.summary;
    out.add(_derivedRelation(
      word: word,
      target: t,
      type: 'confusable',
      weight: 85 - out.length,
      gloss: gloss.isEmpty ? '形近易混' : gloss,
      note: gloss.isEmpty
          ? '词典形近词表收录的同组词'
          : '词典形近词表：${group.words.join(' / ')}',
      ordinal: out.length,
    ));
    if (out.length >= maxRelations) break;
  }
  return out;
}

/// 组装一张推导图。
///
/// [exchange] 是 ECDICT 的 x 字段原文；[sameRootWords] 与 [phrases] 由调用方
/// 从离线词库取得（必须真实存在于词库）。
///
/// 关系条数上限：词形变化 + 同根词 + 搭配 + 形近易混合计不超过
/// [kSemanticGraphMaxNodes]−1（中心词自己占一个节点），超出按权重截断——与精图的节点预算一致。
SemanticGraph? buildDerivedSemanticGraph({
  required String word,
  String phonetic = '',
  String translation = '',
  List<String> tags = const <String>[],
  String exchange = '',
  List<String> sameRootWords = const <String>[],
  List<String> phrases = const <String>[],
  Map<String, String> phraseGlosses = const <String, String>{},
  ConfusableGroup? confusable,
  Set<String>? allowedSameRootWords,
  int maxNodes = kSemanticGraphMaxNodes,

  /// v2.39.0：true＝保留**全量**关系给「查看全部」面板；中心图仍按
  /// [maxNodes] 由展示层 `sliceRelationsForDisplay` 截断。默认 false 保持旧行为
  /// （CLI 校验器/既有测试不受影响）。
  bool keepAllRelations = false,

  /// v2.41.0：搭配使用频率查询回调（越大越常用）。
  /// 传入后搭配按频率降序赋权 ⇒ 高频固定搭配优先进中心图。
  /// 不传则退回 v2.39.0 的「词数升序 → 字母序」口径（向后兼容）。
  PhraseFrequency? phraseFrequency,
}) {
  final w = word.trim();
  if (w.isEmpty) return null;

  final budget = maxNodes > 0 ? maxNodes - 1 : 0;
  if (budget <= 0) return null;

  // 全量模式放宽推导层自身的条数上限；真正的显示上限交给展示层。
  // 用足够大的有限值而非 double 无限，避免任何下游 .take() 语义失灵。
  final int relLimit = keepAllRelations ? 100000 : budget;

  final rels = <SemanticRelation>[
    ...deriveWordFamilyRelations(
      word: w,
      exchange: exchange,
      allowedWords: allowedSameRootWords,
      maxRelations: relLimit,
    ),
    ...deriveDerivationalRelations(
      word: w,
      allowedWords: allowedSameRootWords ?? const <String>{},
      maxRelations: relLimit,
    ),
    ...deriveSameRootRelations(
      word: w,
      sameRootWords: sameRootWords,
      allowedWords: allowedSameRootWords,
      maxRelations: relLimit,
    ),
    ...deriveConfusableRelations(
      word: w,
      group: confusable,
      allowedWords: allowedSameRootWords,
      maxRelations: relLimit,
    ),
    ...deriveCollocationRelations(
      word: w,
      phrases: phrases,
      glosses: phraseGlosses,
      maxRelations: relLimit,
      phraseFrequency: phraseFrequency,
    ),
  ];

  // 按权重排序（同权按加入顺序稳定）。
  // v2.39.0：全量模式下不在这里截断——把第 12 条之后的关系留给「查看全部」面板；
  // 中心图仍由展示层 sliceRelationsForDisplay 按 maxNodes 截，环形布局不变。
  final sorted = List<SemanticRelation>.from(rels)
    ..sort((SemanticRelation a, SemanticRelation b) => b.weight.compareTo(a.weight));
  final visible = keepAllRelations
      ? List<SemanticRelation>.unmodifiable(sorted)
      : sorted.take(budget).toList(growable: false);

  // 中文释义取第一行（词库 t 字段是多行，首行通常是主释义）。
  final brief = translation.trim().split('\n').first.trim();

  return SemanticGraph(
    schemaVersion: kSemanticGraphSchemaVersion,
    generatedAt: '',
    note: '词典推导图：由离线词库原文确定性推导，未人工逐条核验。'
        '关系来自词典直接写着的事实（词形变化／派生词／同根词／常用搭配），'
        '以及词典形近词表收录的形近易混词组；'
        '仍不含近义／相关／对照——离线词库无可靠的同义与反义字段，不臆造。',
    word: SemanticWord(
      word: w,
      phoneticUk: phonetic,
      phoneticUs: '',
      pos: const <String>[],
      briefMeaning: brief,
      tags: tags,
      senseScope: '',
      reviewStatus: 'pending',
      manualDraft: false,
      source: '$kDerivedSourceTag：本地离线词库 ECDICT(MIT)；'
          '词形变化取自 x 字段，同根词由词干推导，搭配取自内置短语库，'
          '形近易混取自 ECDICT 形近词表（resemble.txt）',
      license: kDerivedLicense,
    ),
    relations: visible,
    // 辨析是人工内容，推导通道不产辨析（空列表，不是"暂无"的假占位）。
    distinctions: const <SemanticDistinction>[],
    uiHint: const SemanticGraphUiHint(
      layout: 'ring',
      defaultCenter: 'word',
      maxNodes: kSemanticGraphMaxNodes,
      showPendingBadge: true,
      pendingBadgeText: '词典推导',
    ),
  );
}

/// 一条搜索命中结果。
class GraphWordHit {
  const GraphWordHit({
    required this.word,
    required this.isCurated,
    this.freq = 10000000,
  });

  final String word;

  /// true＝有精图（人工核验过的内容包）；false＝走词典推导通道。
  final bool isCurated;

  /// 词频排名（越小越常用）；仅用于排序，词典没有时用大值兜底。
  final int freq;
}

/// 统一搜索：精图词 + 普通词典词。
///
/// 排序规则：①精图词优先（内容更全）；②同类内按词频升序（越常用越靠前）；
/// ③词频相同时按字母序，保证结果稳定可预期。
///
/// 空查询返回空列表——**不一次铺 5 万个词**（那会毁掉列表性能与可读性）。
/// 无命中返回空列表，**不回落成全量**（否则用户以为搜索没生效）。
List<GraphWordHit> searchGraphWords({
  required String query,
  required List<String> graphWords,
  required List<String> dictWords,
  Set<String> curated = const <String>{},
  int limit = 50,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty || limit <= 0) return const <GraphWordHit>[];

  final curatedSet = curated.map((String w) => w.toLowerCase()).toSet();
  final hits = <GraphWordHit>[];

  // 精图词：命中即收录（内容更全，排前面）。
  for (final w in graphWords) {
    if (w.toLowerCase().contains(q)) {
      hits.add(GraphWordHit(word: w, isCurated: true));
    }
  }

  // 普通词典词：精图里的词不重复出现。
  for (final w in dictWords) {
    final lw = w.toLowerCase();
    if (curatedSet.contains(lw)) continue;
    if (lw.contains(q)) {
      hits.add(GraphWordHit(word: w, isCurated: false));
    }
  }

  // 排序优先级（v2.36.0）：
  // ① 精确匹配（word == query）置顶——搜 time 第一项必须是 time 本身，
  //    否则会被 airtime/bedtime 等字母序靠前的复合词淹没，甚至被 limit 截断；
  // ② 精图词优先（内容更全）；③ 其余按字典序稳定排序。
  // 注意：只置顶精确词，不剔除任何复合词——搜到大量相关词正是搜索能力的体现。
  hits.sort((GraphWordHit a, GraphWordHit b) {
    final String alw = a.word.toLowerCase();
    final String blw = b.word.toLowerCase();
    final bool aExact = alw == q;
    final bool bExact = blw == q;
    if (aExact != bExact) return aExact ? -1 : 1;
    if (a.isCurated != b.isCurated) return a.isCurated ? -1 : 1;
    return alw.compareTo(blw);
  });

  return hits.take(limit).toList(growable: false);
}
