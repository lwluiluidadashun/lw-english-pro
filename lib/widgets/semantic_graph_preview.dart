// 局部语义图直达预览页（v2.27.0 新增；v2.28.0 改为多词 + 可切换中心词）。
//
// 为什么要有这个页面：语义图挂在词条弹窗里，要求用户先在字幕里点中目标词——
// 现有素材（TED/朗读演示/55 句/open feed）没有独立单词 effect，那条路径在真机上走不到。
// 本页提供与素材无关的一步直达入口：不导入任何视频/字幕也能看到这些图。
//
// v2.28.0 起内容扩到 6 个词（effect / movement / education / life / focus / study），
// 入口不再是「点一个硬编码文件」，而是读 index.json 按词查表；本页顶部可切换中心词。
//
// 口径与边界：
// - 只读离线，不联网、不生成关系、不自动展开第二层（与词条弹窗里的图谱区完全一致）。
// - 画法复用 SemanticGraphView + layoutSemanticGraphRing + sliceRelationsForDisplay，
//   不另造第二套排版逻辑；图例复用共享组件 SemanticGraphLegend。
// - v2.28.0 起内容已联网核验（review_status=approved），界面据实显示核验状态。
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../dict.dart' show DictEntry, DictService;
import '../online_dict.dart' show OnlineDictService;
import '../semantic_graph.dart';
import '../semantic_graph_derived.dart';
import '../semantic_graph_online.dart';
import 'semantic_graph_view.dart';
import 'word_distinction_sheet.dart';
import 'word_sheet.dart';

/// 打开局部语义图直达预览（bottom sheet，不依赖任何素材）。
/// [initialWord] 可指定初始中心词；为空则用索引里的第一个词。
Future<void> showSemanticGraphPreview(BuildContext context, {String? initialWord}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _SemanticGraphPreview(initialWord: initialWord),
  );
}

class _SemanticGraphPreview extends StatefulWidget {
  const _SemanticGraphPreview({this.initialWord});

  final String? initialWord;

  @override
  State<_SemanticGraphPreview> createState() => _SemanticGraphPreviewState();
}

class _SemanticGraphPreviewState extends State<_SemanticGraphPreview> {
  SemanticGraphIndex? _index;
  SemanticGraph? _graph;
  String? _error;
  String? _currentWord;
  bool _loading = true;

  /// v2.30.0：搜索框。
  /// v2.31.0 起搜索范围放开到**全量离线词库**（58,261 词）——
  /// 大哥真机反馈「搜 good 搜不到」，而"搜别的词"是最自然的用法。
  /// 搜到的词分两类：精图词（12 个人工核验过的）走内容包，其余走**词典推导**。
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  /// 搜索结果（精图 + 普通词统一结构）。
  List<GraphWordHit> _hits = const <GraphWordHit>[];

  /// v2.31.0：当前图是精图还是词典推导图（用于区分徽章与文案）。
  bool _isDerived = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? word}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    SemanticGraphIndex? index;
    SemanticGraph? graph;
    String? error;
    String? current;
    var isDerived = false;
    try {
      final rawIndex = await rootBundle.loadString(kSemanticGraphIndexAsset);
      final parsedIndex = parseSemanticGraphIndex(rawIndex);
      if (!parsedIndex.ok) {
        error = '本地样例数据损坏：${parsedIndex.issues.first}';
      } else {
        final idx = parsedIndex.index!;
        index = idx;
        final wanted = word ?? widget.initialWord ?? idx.words.first;
        final entry = idx.entryFor(wanted);
        if (entry == null) {
          // v2.31.0：不在精图索引里 ⇒ 走**词典推导通道**（离线、确定性）。
          // 这解决了 v2.30.0 的死结：搜到的词不再「点进去是空的」。
          final derived = await _buildDerived(wanted);
          if (derived == null) {
            error = '词典里没有「$wanted」这个词';
          } else {
            graph = derived;
            current = wanted;
            isDerived = true;
          }
        } else {
          final raw = await rootBundle.loadString(entry.assetPath);
          final parsed = parseSemanticGraph(raw);
          if (parsed.ok && parsed.graph!.word.word.toLowerCase() == entry.word.toLowerCase()) {
            graph = parsed.graph;
            current = entry.word;
          } else if (parsed.ok) {
            error = '本地样例数据损坏：中心词与索引登记不一致';
          } else {
            error = '本地样例数据损坏：${parsed.issues.first}';
          }
        }
      }
    } catch (_) {
      error = '本地样例数据损坏（无法读取 $kSemanticGraphIndexAsset）';
    }
    if (!mounted) return;
    setState(() {
      _index = index;
      _graph = graph;
      _error = error;
      _currentWord = current;
      _isDerived = isDerived;
      _loading = false;
    });
    // v2.38.0：联网成功后异步补入在线反义词（紫色对照节点）。
    // 断网/限流/未收录返回空 ⇒ 静默保留离线图；切词竞态用 _currentWord 校验。
    if (graph != null && current != null) _attachOnlineAntonyms(current, graph);
  }

  /// 拉在线反义词并合并进当前图。失败与切词竞态一律不改动已展示的图。
  Future<void> _attachOnlineAntonyms(String word, SemanticGraph base) async {
    final antonyms = await OnlineDictService.antonymsForGraph(word);
    if (antonyms.isEmpty) return;
    if (!mounted || _currentWord != word) return;
    if (identical(_graph, base)) {
      // v2.40.0：按词频排名取前 N 个，让高频反义词（如 bad→good）优先上图。
      setState(() => _graph = mergeOnlineAntonyms(
            base,
            antonyms: antonyms,
            frequencyRank: DictService.frequencyRank,
          ));
    }
  }

  /// v2.31.0：词典推导图（纯离线，不联网、不接 AI）。
  /// 数据源全部来自本地离线词库：x 字段（词形变化）、正向枚举派生词、短语库。
  Future<SemanticGraph?> _buildDerived(String word) async {
    try {
      await DictService.ensureLoaded();
    } catch (_) {
      return null;
    }
    // v2.32.0：形近易混词表是可选增强，加载失败只是少一类关系，不能因此不出图。
    try {
      await DictService.ensureConfusableLoaded();
    } catch (_) {
      // 忽略
    }
    final entry = DictService.lookup(word);
    if (entry == null) return null;
    final wordSet = DictService.wordSet ?? const <String>{};
    final phraseEntries = DictService.relatedPhrases(word);
    final phrases = phraseEntries.map((DictEntry e) => e.word).toList(growable: false);
    // v2.35.0：短语库自带中文释义，带进推导图让搭配弹窗显示「第一人称」这类实义，
    // 不再只有「词典短语库收录的常用搭配」这句抽象说明。
    final phraseGlosses = <String, String>{
      for (final e in phraseEntries)
        if (e.translation.trim().isNotEmpty) e.word.toLowerCase(): e.translation.trim(),
    };
    return buildDerivedSemanticGraph(
      word: entry.word,
      phonetic: entry.phonetic,
      translation: entry.translation,
      tags: entry.examLabels,
      exchange: entry.exchange,
      sameRootWords: const <String>[],
      phrases: phrases,
      phraseGlosses: phraseGlosses,
      confusable: confusableGroupFrom(DictService.confusableWords, entry.word),
      allowedSameRootWords: wordSet,
      // v2.39.0：保留全量关系，「查看全部」面板才能列出被中心图截断的那些搭配。
      keepAllRelations: true,
      // v2.41.0：按搭配使用频率降序赋权 ⇒ 高频固定搭配优先进中心图。
      phraseFrequency: DictService.phraseFrequency,
    );
  }

  /// v2.31.0：搜索全量离线词库（精图词 + 普通词）。
  Future<void> _runSearch(String q) async {
    final idx = _index;
    if (idx == null) return;
    if (q.trim().isEmpty) {
      setState(() {
        _query = q;
        _hits = const <GraphWordHit>[];
      });
      return;
    }
    try {
      await DictService.ensureLoaded();
    } catch (_) {}
    final dictWords = DictService.searchWords(q, limit: 200);
    final curated = idx.words.toSet();
    final hits = searchGraphWords(
      query: q,
      graphWords: idx.words,
      dictWords: dictWords,
      curated: curated,
      limit: 60,
    );
    if (!mounted) return;
    setState(() {
      _query = q;
      _hits = hits;
    });
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  void _onTapRelation(SemanticRelation r) {
    if (r.type == 'collocation') {
      showSemanticCollocationSheet(context, r);
      return;
    }
    // 单词节点：跳到该词词条（无样例的词只提示「暂无样例」，不切中心、不联网）。
    // v2.34.0：不再先 pop——保留预览页在栈里，词卡上的「← 返回」能回到语义图。
    showWordSheet(
      context,
      word: r.target,
      sentence: '',
      fromGraph: true,
    );
  }

  void _onLongPressRelation(SemanticRelation r) {
    final graph = _graph;
    final d = graph == null ? null : findSemanticDistinctionForWord(graph, r.target);
    if (d != null) {
      showWordDistinctionSheet(context, d);
      return;
    }
    _toast('该节点暂无辨析（当前词只提供一组辨析）');
  }

  void _onTapCenter() {
    final graph = _graph;
    if (graph == null) return;
    _toast('中心词 ${graph.word.word}：本图收录的关系都围绕它');
  }

  void _onTapBlank() {
    final graph = _graph;
    if (graph == null) return;
    _toast('当前中心已是 ${graph.word.word}（点空白回中心：仅在切换到其他中心词时触发）');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final graph = _graph;
    final maxH = MediaQuery.sizeOf(context).height * 0.9;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      '局部语义图 · ${_currentWord ?? ''}',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (graph != null) _buildStatusBadge(graph),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '只读离线内容：不联网、不接 AI 自动生成。'
                '点节点看词条或搭配说明，长按节点看辨析。',
                style: TextStyle(fontSize: 11.5, height: 1.5, color: cs.onSurfaceVariant),
              ),
              if (_index != null && _index!.entries.length > 1) ...[
                const SizedBox(height: 10),
                _buildSearchBox(cs),
                const SizedBox(height: 8),
                _buildWordSwitcher(cs),
              ],
              const SizedBox(height: 10),
              if (_loading)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
              else if (graph == null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cs.error.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    _error ?? '本地样例数据损坏',
                    style: TextStyle(fontSize: 13, height: 1.5, color: cs.onSurface),
                  ),
                )
              else ...[
                _buildGraphCard(graph, cs),
                const SizedBox(height: 10),
                _buildDistinctionEntry(graph, cs),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 核验状态徽章：精图显示「已核验 N/N」；推导图显示「词典推导 · 未人工核验」。
  /// v2.31.0：两类图必须一眼可分——推导图**不能冒充已核验**。
  Widget _buildStatusBadge(SemanticGraph graph) {
    if (_isDerived) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF1D6),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Text(
          '词典推导 · 未人工核验',
          style: TextStyle(fontSize: 11, color: Color(0xFF8A5A00)),
        ),
      );
    }
    final pending = graph.relations.where((SemanticRelation r) => r.reviewStatus == 'pending').length;
    final total = graph.relations.length;
    final approved = total - pending;
    final isPending = pending > 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isPending ? const Color(0xFFFFF1D6) : const Color(0xFFE6F4EA),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        isPending ? '${graph.uiHint.pendingBadgeText} $pending/$total' : '已核验 $approved/$total',
        style: TextStyle(fontSize: 11, color: isPending ? const Color(0xFF8A5A00) : const Color(0xFF1E6B33)),
      ),
    );
  }

  /// v2.30.0：搜索框。词一多，芯片行就没法一眼看全 ⇒ 加搜索。
  /// v2.31.0：范围从「12 个精图词」放开到**全量离线词库**（58,261 词）。
  /// 搜到的词分两类：精图词（人工核验，有完整 9 关系 + 辨析）与普通词
  /// （词典推导，只有词族与搭配）—— 两类在界面上用不同徽章区分。
  Widget _buildSearchBox(ColorScheme cs) {
    final total = _index?.words.length ?? 0;
    final dictTotal = DictService.searchableWordCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _searchController,
          onChanged: (String v) => _runSearch(v),
          style: const TextStyle(fontSize: 14),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search, size: 18),
            hintText: '搜词典里的词（共 $dictTotal 个）',
            // v2.34.0：搜索键——点一下收键盘并报匹配数，给「按下去了」的确定感。
            suffixIcon: IconButton(
              icon: const Icon(Icons.search, size: 20),
              tooltip: '搜索',
              onPressed: () {
                FocusScope.of(context).unfocus();
                _runSearch(_searchController.text);
                _toast(_query.trim().isEmpty
                    ? '输入字母后点搜索'
                    : '匹配 ${_hits.length} 个词，点词看关系图');
              },
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _query.isEmpty
              ? '输入字母即可搜词；点词看它的关系图。$total 个精图词有完整关系与辨析，其余为词典推导。'
              : '匹配 ${_hits.length} 个词'
                  '${_hits.isEmpty ? '（词典里没有这个词）' : '，点词看它的关系图'}',
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
      ],
    );
  }

  /// 词切换器：v2.31.0 起既是「精图词列表」（未搜索时）也是「搜索结果列表」。
  /// 精图词与推导词用不同角标区分。
  Widget _buildWordSwitcher(ColorScheme cs) {
    final idx = _index;
    // 未搜索时展示全部精图词（12 个，Wrap 一次看全）。
    final items = _query.trim().isEmpty
        ? (idx?.words ?? const <String>[])
            .map((String w) => GraphWordHit(word: w, isCurated: true))
            .toList()
        : _hits;

    if (items.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Text(
          _query.trim().isEmpty
              ? '本地内容包暂时没有收录任何词。'
              : '词典里没有匹配「$_query」的词。\n'
                  '换个拼法试试（可只输入前几个字母）。',
          style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurfaceVariant),
        ),
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: items.map((GraphWordHit h) {
        final selected = h.word.toLowerCase() == (_currentWord ?? '').toLowerCase();
        return ChoiceChip(
          label: Text(h.isCurated ? h.word : '${h.word} ·'),
          selected: selected,
          onSelected: (_) => _load(word: h.word),
          labelStyle: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
          backgroundColor: cs.surfaceContainerLow,
          selectedColor: cs.primaryContainer,
          side: BorderSide(color: selected ? cs.primary : cs.outlineVariant),
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
        );
      }).toList(),
    );
  }

  Widget _buildGraphCard(SemanticGraph graph, ColorScheme cs) {
    final slice = sliceRelationsForDisplay(graph.relations, maxNodes: graph.uiHint.maxNodes);
    final layout = layoutSemanticGraphRing(slice.visible);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.8)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '中心词 ${graph.word.word} · ${graph.relations.length} 条关系',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 2),
          SemanticGraphView(
            graph: graph,
            layout: layout,
            onTapRelation: _onTapRelation,
            onLongPressRelation: _onLongPressRelation,
            onTapCenter: _onTapCenter,
            onTapBlank: _onTapBlank,
          ),
          const SemanticGraphLegend(),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              '${_isDerived
                  ? '词典推导图：关系由本地离线词库原文确定性推导（词形变化／派生词／常用搭配／形近易混），'
                      '只含词典直接写着的关系，离线部分不含近义·相关·对照（离线词库无可靠字段，不臆造）；'
                      '未经人工逐条核验，不代表权威词典结论。'
                  : '本图与词条弹窗里的「局部语义图」区是同一份数据、同一套画法；'
                      '内容为自编并已人工核验，不代表权威词典结论。'}'
              '${hasOnlineRelations(graph)
                  ? '\n紫色对照（反义）节点来自在线维基词典（CC BY-SA 4.0），联网获取、未经人工核验。'
                  : ''}',
              style: TextStyle(fontSize: 10.5, height: 1.5, color: cs.onSurfaceVariant),
            ),
          ),
          // v2.39.0：死提示升级为可点按钮；v2.42.0 改共享立体按钮（一处样式两处用）。
          if (slice.hiddenCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SemanticRelationsButton(
                total: graph.relations.length,
                hidden: slice.hiddenCount,
                onPressed: () => showSemanticRelationsSheet(
                  context,
                  graph: graph,
                  onTapRelation: _onTapRelation,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDistinctionEntry(SemanticGraph graph, ColorScheme cs) {
    final d = findSemanticDistinctionForWord(graph, graph.word.word);
    if (d == null) return const SizedBox.shrink();
    return OutlinedButton(
      onPressed: () => showWordDistinctionSheet(context, d),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(44),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        side: BorderSide(color: cs.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                  text: d.words.join(' / '),
                  style: TextStyle(fontWeight: FontWeight.w600, color: cs.primary),
                ),
                const TextSpan(text: ' 辨析'),
              ]),
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Text(
            d.status == 'pending' ? '待核验 ›' : '查看 ›',
            style: TextStyle(fontSize: 11, color: d.status == 'pending' ? const Color(0xFF8A5A00) : cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
