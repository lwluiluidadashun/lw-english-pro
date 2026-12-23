import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import '../ai.dart';
import '../db.dart';
import '../dict.dart';
import '../learning.dart';
import '../models.dart';
import '../online_dict.dart';
import '../online_tts.dart';
import '../semantic_graph.dart';
import '../semantic_graph_derived.dart';
import '../semantic_graph_online.dart';
import '../tts_service.dart';
import '../word_family.dart';
import 'dict_sources_sheet.dart';
import 'semantic_graph_preview.dart';
import 'semantic_graph_view.dart';
import 'word_distinction_sheet.dart';

/// 点词弹窗：离线丰富释义 + 发音 + 加入生词本 + 在线例句 + （联网）AI 语境释义
Future<void> showWordSheet(
  BuildContext context, {
  required String word,
  required String sentence,
  int? materialId,
  String translation = '',
  int timeMs = 0,
  bool fromGraph = false,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _WordSheet(
        word: word,
        sentence: sentence,
        materialId: materialId,
        translation: translation,
        timeMs: timeMs,
        fromGraph: fromGraph),
  );
}

class _WordSheet extends StatefulWidget {
  final String word;
  final String sentence;
  final int? materialId;
  final String translation;
  final int timeMs;

  /// 是否从局部语义图的节点点进来：是且本词无样例时，展示「暂无样例」提示（不切中心、不联网）。
  final bool fromGraph;
  const _WordSheet({
    required this.word,
    required this.sentence,
    this.materialId,
    this.translation = '',
    this.timeMs = 0,
    this.fromGraph = false,
  });

  @override
  State<_WordSheet> createState() => _WordSheetState();
}

class _WordSheetState extends State<_WordSheet> {
  DictEntry? _entry;
  List<DictEntry> _phrases = const [];
  List<DictEntry> _sameRoot = const [];
  bool _loading = true;
  bool _aiLoading = false;
  String? _aiText;
  String? _aiError;
  bool _onlineLoading = false;
  OnlineDictResult? _online;
  bool _saved = false;
  SemanticGraph? _semanticGraph;
  String? _semanticGraphError;

  /// 索引里已收录内容包的词（v2.28.0 起多词）：用于「暂无样例 / 暂无内容包」时给出落点。
  List<String> _sampleWords = const <String>[];

  /// v2.29.0：当前正在展示的关系图属于哪个词。
  /// 点已收录词 chip 时就地切换（不跳页、不联网、不臆造）。
  String _graphWord = '';

  /// v2.31.0：当前图是**词典推导图**（离线词库原文推导，未人工逐条核验）还是精图。
  /// 用于界面区分徽章与文案——推导图不得冒充已核验。
  bool _semanticGraphDerived = false;

  /// v2.29.0：切换到另一个收录词的关系图。取的是该词自己的资产文件，
  /// 数据缺失就如实报错，不回落成空白、不联网生成。
  Future<void> _switchGraphWord(String word) async {
    final target = word.trim().toLowerCase();
    if (target.isEmpty || target == _graphWord) return;
    setState(() {
      _semanticGraph = null;
      _semanticGraphError = null;
      _graphWord = target;
    });
    try {
      final rawIndex = await rootBundle.loadString(kSemanticGraphIndexAsset);
      final parsedIndex = parseSemanticGraphIndex(rawIndex);
      if (!parsedIndex.ok) {
        if (mounted) setState(() => _semanticGraphError = '本地样例数据损坏：${parsedIndex.issues.first}');
        return;
      }
      final entry = parsedIndex.index!.entryFor(target);
      if (entry == null) {
        // v2.31.0：不在精图索引里 ⇒ 走词典推导通道（离线、确定性）。
        final derived = _buildDerivedGraph(
          target,
          DictService.lookup(target),
          DictService.relatedPhrases(target),
        );
        if (!mounted) return;
        setState(() {
          if (derived != null) {
            _semanticGraph = derived;
            _semanticGraphDerived = true;
            _semanticGraphError = null;
          } else {
            _semanticGraph = null;
            _semanticGraphDerived = false;
            _semanticGraphError = '「$target」暂无内容：既不在精图收录范围，词典里也推不出关系';
          }
        });
        if (derived != null) _attachOnlineAntonyms(target, derived);
        return;
      }
      final raw = await rootBundle.loadString(entry.assetPath);
      final parsed = parseSemanticGraph(raw);
      if (!mounted) return;
      setState(() {
        if (parsed.ok) {
          _semanticGraph = parsed.graph;
          _semanticGraphDerived = false;
          _semanticGraphError = null;
        } else {
          _semanticGraph = null;
          _semanticGraphDerived = false;
          _semanticGraphError = '本地样例数据损坏：${parsed.issues.first}';
        }
      });
      if (parsed.ok) _attachOnlineAntonyms(target, parsed.graph!);
    } catch (_) {
      if (mounted) setState(() => _semanticGraphError = '本地样例数据损坏（无法读取 $kSemanticGraphIndexAsset）');
    }
  }

  /// v2.29.0：已收录词的 chip 行（Wrap 全展示，一眼看全，不用横滑）。
  /// 已收录词芯片（v2.30.0 起收敛到 kGraphWordChipLimit 个）。
  ///
  /// 旧版是**无上限全量铺开**——v2.29.0 时只有 6 个词看不出问题，
  /// 一旦扩到几十个词，这排芯片会把词条弹窗撑爆（大哥问「多了会怎样」时核出来的）。
  /// 超出部分**不静默丢掉**：明确告知还剩多少个，并给一个跳到搜索框的入口。
  Widget _sampleWordChips(ColorScheme cs) {
    if (_sampleWords.isEmpty) {
      return Text('本地内容包暂时没有收录任何词。',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant));
    }
    final shown = _sampleWords.take(kGraphWordChipLimit).toList(growable: false);
    final rest = _sampleWords.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: shown.map((w) {
            final selected = w.toLowerCase() == _graphWord.toLowerCase();
            return ActionChip(
              label: Text(w),
              onPressed: () => _switchGraphWord(w),
              backgroundColor: cs.surfaceContainerLow,
              labelStyle: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
              side: BorderSide(color: selected ? cs.primary : cs.outlineVariant),
            );
          }).toList(),
        ),
        if (rest > 0) ...[
          const SizedBox(height: 8),
          Text('还有 $rest 个收录词，这里只列出前 ${shown.length} 个；'
              '用搜索可以一次找全（本地内容包共收录 ${_sampleWords.length} 个词）。',
              style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurfaceVariant)),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _openGraphBrowser,
            icon: const Icon(Icons.search, size: 16),
            label: const Text('搜索全部收录词'),
          ),
        ],
      ],
    );
  }

  /// v2.30.0：跳到语义图浏览器（那里顶部有搜索框，能搜全部收录词）。
  /// 词条弹窗本身是 bottom sheet ⇒ 先关掉自己再开预览，否则两层弹层叠不住。
  void _openGraphBrowser() {
    Navigator.pop(context);
    showSemanticGraphPreview(context);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final w = widget.word.toLowerCase();
    try {
      await DictService.ensureLoaded();
    } catch (_) {}
    // v2.32.0：形近易混词表（可选增强）。这里必须 await——推导图是**同步**构建的，
    // 表没加载完就构建 ⇒ 静默少一类关系（与"本来就没有"无法区分）。
    try {
      await DictService.ensureConfusableLoaded();
    } catch (_) {}
    final e = DictService.lookup(w);
    final ph = DictService.relatedPhrases(w);
    final sr = DictService.sameRoot(w);
    final existing = await AppDb.instance.findWord(w);
    // 局部语义图（v2.28.0 起多词）：按词查 index.json，命中才显示图谱区；
    // v2.31.0：未收录的词**不再只显示「本词暂无内容包」**，而是走**词典推导通道**
    // （离线词库原文确定性推导），让「搜别的词」点进来有图可看。
    SemanticGraph? graph;
    String? graphError;
    List<String> sampleWords = const <String>[];
    var isDerived = false;
    try {
      final rawIndex = await rootBundle.loadString(kSemanticGraphIndexAsset);
      final parsedIndex = parseSemanticGraphIndex(rawIndex);
      if (parsedIndex.ok) {
        sampleWords = parsedIndex.index!.words;
        final entry = parsedIndex.index!.entryFor(w);
        if (entry != null) {
          final raw = await rootBundle.loadString(entry.assetPath);
          final parsed = parseSemanticGraph(raw);
          if (parsed.ok && parsed.graph!.word.word.toLowerCase() == w) {
            graph = parsed.graph;
          } else if (parsed.ok) {
            graphError = '本地样例数据损坏：中心词与索引登记不一致';
          } else {
            graphError = '本地样例数据损坏：${parsed.issues.first}';
          }
        } else {
          // v2.31.0：词典推导通道（纯离线、不联网、不接 AI）。
          final derived = _buildDerivedGraph(w, e, ph);
          if (derived != null) {
            graph = derived;
            isDerived = true;
          }
        }
      }
    } catch (_) {
      graphError = '本地样例数据损坏（无法读取 $kSemanticGraphIndexAsset）';
    }
    if (!mounted) return;
    setState(() {
      _entry = e;
      _phrases = ph;
      _sameRoot = sr;
      _loading = false;
      _saved = existing != null;
      _semanticGraph = graph;
      _semanticGraphError = graphError;
      _sampleWords = sampleWords;
      _semanticGraphDerived = isDerived;
      // v2.29.0：记录当前展示的是哪个词的图（未收录词初始为空，点 chip 后切换）
      _graphWord = graph != null ? w : '';
    });
    // v2.38.0：联网补入在线反义词（失败静默降级）
    if (graph != null) _attachOnlineAntonyms(w, graph);
  }

  /// v2.31.0：词典推导图（纯离线）。
  /// 数据源全部来自本地离线词库：x 字段（词形变化）、正向枚举派生词、短语库。
  /// 推导不出任何关系时返回 null——此时如实显示「本词暂无内容包」，不硬凑。
  SemanticGraph? _buildDerivedGraph(String w, DictEntry? entry, List<DictEntry> phrases) {
    if (entry == null) return null;
    final wordSet = DictService.wordSet ?? const <String>{};
    return buildDerivedSemanticGraph(
      word: entry.word,
      phonetic: entry.phonetic,
      translation: entry.translation,
      tags: entry.examLabels,
      exchange: entry.exchange,
      sameRootWords: const <String>[],
      phrases: phrases.map((DictEntry e) => e.word).toList(),
      // v2.35.0：带短语中文释义进推导图，搭配弹窗显示「第一人称」这类实义。
      phraseGlosses: <String, String>{
        for (final e in phrases)
          if (e.translation.trim().isNotEmpty) e.word.toLowerCase(): e.translation.trim(),
      },
      confusable: confusableGroupFrom(DictService.confusableWords, entry.word),
      allowedSameRootWords: wordSet,
      // v2.39.0：保留全量关系，「查看全部」面板才能列出被中心图截断的那些搭配。
      keepAllRelations: true,
      // v2.41.0：按搭配使用频率降序赋权 ⇒ 高频固定搭配优先进中心图。
      phraseFrequency: DictService.phraseFrequency,
    );
  }

  /// v2.38.0：联网成功后异步补入在线反义词（紫色对照节点）。
  /// 断网/限流/未收录返回空 ⇒ 静默保留离线图；切词竞态用 _graphWord 校验。
  Future<void> _attachOnlineAntonyms(String word, SemanticGraph base) async {
    final antonyms = await OnlineDictService.antonymsForGraph(word);
    if (antonyms.isEmpty) return;
    if (!mounted || _graphWord != word) return;
    if (identical(_semanticGraph, base)) {
      // v2.40.0：按词频排名取前 N 个，让高频反义词（如 bad→good）优先上图。
      setState(() => _semanticGraph = mergeOnlineAntonyms(
            base,
            antonyms: antonyms,
            frequencyRank: DictService.frequencyRank,
          ));
    }
  }

  Future<void> _addWord() async {
    if (_saved) return;
    final w = widget.word.toLowerCase();
    final newWord = WordCard(
      word: w,
      phonetic: _entry?.phonetic ?? '',
      meaning: (_entry?.primaryMeaning ?? _aiText ?? _entry?.translation ?? '').trim(),
      context: formatWordContext(
        sentence: widget.sentence,
        translation: widget.translation,
        timeMs: widget.timeMs,
      ),
      contextTranslation: widget.translation,
      timeMs: widget.timeMs,
      materialId: widget.materialId,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      dueMs: DateTime.now().millisecondsSinceEpoch,
      reps: 0,
      lapses: 0,
      stability: 0,
      difficulty: 5,
    );
    final id = await AppDb.instance.insertWord(newWord);
    newWord.id = id;
    await AppDb.instance.addNewWord();
    if (mounted) {
      setState(() => _saved = true);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已加入生词本')));
    }
  }

  Future<void> _askAi() async {
    setState(() {
      _aiLoading = true;
      _aiError = null;
    });
    try {
      final r = await AiService.defineInContext(widget.word, widget.sentence);
      if (mounted) setState(() => _aiText = r);
    } catch (e) {
      if (mounted) setState(() => _aiError = e.toString());
    } finally {
      if (mounted) setState(() => _aiLoading = false);
    }
  }

  Future<void> _loadOnline() async {
    setState(() {
      _onlineLoading = true;
    });
    try {
      final r = await OnlineDictService.fetch(widget.word.toLowerCase());
      if (mounted) setState(() => _online = r);
    } catch (e) {
      if (mounted) {
        setState(() => _online = OnlineDictResult(
          status: OnlineDictStatus.networkError,
          message: e.toString().replaceFirst('Exception: ', ''),
        ));
      }
    } finally {
      if (mounted) setState(() => _onlineLoading = false);
    }
  }

  Widget _chip(String text, ColorScheme cs, {bool filled = false, String? tip}) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: filled ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: filled ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return tip == null ? chip : Tooltip(message: tip, child: chip);
  }

  Widget _sectionTitle(String t, ColorScheme cs) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cs.primary)),
      );

  /// 词族分区：把同义词/反义词（在线）/同根词/常用搭配（离线）聚合成一个统一区。
  /// v2.33.0：新增反义词组（来源 Free Dictionary／维基词典，CC BY-SA 4.0）。
  /// 形近词不在这里展示——它在局部语义图里已是红色「易混」节点且带辨析句，
  /// 同一屏给两处相同内容属冗余。
  /// 空则返回空列表（分区不显示）。
  ///
  /// v2.41.0：反义词组按**词频降序**后再限量取前 8（原来直接按数据源字母序取前 8）。
  /// 口径必须与语义图一致——语义图 v2.40.0 起按词频取前 3（good 排第 2），
  /// 这里若仍按字母序取前 8，弹窗里会看不到 good、语义图里却看得到，同一屏两套口径。
  List<Widget> _wordFamilySection(ColorScheme cs) {
    final onlineAntonyms = List<String>.from(_online?.antonyms ?? const <String>[])
      ..sort((String a, String b) {
        final fa = DictService.frequencyRank(a);
        final fb = DictService.frequencyRank(b);
        if (fa != null && fb != null) {
          final c = fa.compareTo(fb);
          if (c != 0) return c;
        } else if (fa != null) {
          return -1;
        } else if (fb != null) {
          return 1;
        }
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    final groups = buildWordFamily(
      synonyms: _online?.synonyms ?? const [],
      antonyms: onlineAntonyms,
      sameRoot: _sameRoot.map((e) => e.word),
      phrases: _phrases.map((e) => e.word),
    );
    if (groups.isEmpty) return const [];
    final out = <Widget>[_sectionTitle('词族', cs)];
    for (final g in groups) {
      final note = g.sourceNote.isEmpty ? '' : '（${g.sourceNote}）';
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text('${g.label}$note：',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      ));
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final w in g.words)
              ActionChip(
                label: Text(w, style: const TextStyle(fontSize: 12)),
                onPressed: () {
                  Navigator.pop(context);
                  showWordSheet(context,
                      word: w, sentence: widget.sentence, materialId: widget.materialId);
                },
              ),
          ],
        ),
      ));
    }
    out.add(Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '在线词条来自维基词典（Wiktionary，CC BY-SA 4.0）；离线词族来自随包词典。',
        style: TextStyle(fontSize: 11, color: cs.outline),
      ),
    ));
    return out;
  }

  /// 英音 / 美音 发音按钮：联网用有道真人录音（英美真的不同），断网降级系统 TTS。
  /// 点完用 snackbar 如实告知这次用的是哪个音源，不把降级冒充真人音。
  Widget _accentButton(TtsAccent accent) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: '${accent.label}发音：联网时用有道真人录音（英美口音不同）；断网时自动用手机系统语音。',
      child: TextButton.icon(
        onPressed: () async {
          final source = await OnlineTts.pronounce(widget.word, accent);
          if (!mounted) return;
          final msg = source == PronounceSource.youdao
              ? '${accent.label} · 有道真人发音'
              : '${accent.label} · 系统语音（未联网，英美可能同音）';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
          );
        },
        icon: const Icon(Icons.volume_up, size: 18),
        label: Text(accent.label, style: TextStyle(fontSize: 12, color: cs.primary)),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      ),
    );
  }

  /// 中文释义行：词性前缀（n. / vt. / a.）加粗着色，后接释义
  Widget _meaningLine(String line, ColorScheme cs, TextTheme dt) {
    final m = RegExp(r'^([a-z]{1,6}\.\s*)(.*)$').firstMatch(line);
    if (m != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
              text: m.group(1),
              style: TextStyle(fontWeight: FontWeight.bold, color: cs.primary),
            ),
            TextSpan(text: m.group(2)),
          ]),
          style: dt.bodyLarge?.copyWith(height: 1.45),
        ),
      );
    }
    final isTag = line.startsWith('[');
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        line,
        style: dt.bodyMedium?.copyWith(
          height: 1.45,
          color: isTag ? cs.onSurfaceVariant : cs.onSurface,
        ),
      ),
    );
  }

  // ---- 局部语义图（v2.28.0 起多词：按索引查表，仅一层；不联网、不自动展开）----

  void _graphToast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  void _onTapSemanticRelation(SemanticRelation r) {
    if (r.type == 'collocation') {
      showSemanticCollocationSheet(context, r);
      return;
    }
    // 单词节点：复用现有词条弹窗，不另造词条页；无样例的词只提示不切中心。
    // v2.34.0：不再先 pop——保留当前词卡在栈里，新词卡的「← 返回」能回到上一级语义图。
    showWordSheet(
      context,
      word: r.target,
      sentence: widget.sentence,
      materialId: widget.materialId,
      translation: widget.translation,
      timeMs: widget.timeMs,
      fromGraph: true,
    );
  }

  void _onLongPressSemanticRelation(SemanticRelation r) {
    final graph = _semanticGraph;
    final d = graph == null ? null : findSemanticDistinctionForWord(graph, r.target);
    if (d != null) {
      showWordDistinctionSheet(context, d);
      return;
    }
    _graphToast('该节点暂无辨析（当前词只提供一组辨析）');
  }

  void _onTapSemanticCenter() {
    final graph = _semanticGraph;
    if (graph == null) return;
    _graphToast('中心词 ${graph.word.word}：本图收录的关系都围绕它');
  }

  void _onTapSemanticBlank() {
    final graph = _semanticGraph;
    if (graph == null) return;
    final isDefault = graph.word.word.toLowerCase() == graph.uiHint.defaultCenter.toLowerCase();
    if (!isDefault) {
      // 预留给多中心：回到该图登记的默认中心词。
      Navigator.pop(context);
      showWordSheet(
        context,
        word: graph.uiHint.defaultCenter,
        sentence: widget.sentence,
        materialId: widget.materialId,
        translation: widget.translation,
        timeMs: widget.timeMs,
      );
      return;
    }
    _graphToast('当前中心已是 ${graph.word.word}（点空白回中心：仅在切换到其他有样例中心时触发）');
  }

  void _returnToSample(String word) {
    Navigator.pop(context);
    showWordSheet(
      context,
      word: word,
      sentence: widget.sentence,
      materialId: widget.materialId,
      translation: widget.translation,
      timeMs: widget.timeMs,
    );
  }

  Widget _pendingDot() => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      color: const Color(0xFFF2A900),
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 1.2),
    ),
  );

  /// 局部语义图分区（v2.28.0 起多词）：本词在索引里有内容包才显示图；
  /// 其它词从图谱点进来时只提示「暂无样例」并给出返回有样例词的入口。
  /// 超过节点上限时由 sliceRelationsForDisplay 截断，并把 hiddenCount 显式展示，不静默丢弃。
  ///
  /// v2.29.0：本词未收录时**不再整块消失**（旧行为 return const []，用户判定"功能不存在"），
  /// 改为显式说明「本词暂无内容包」，并把已收录词逐个列出、点一下就能当场切到那个词的图。
  List<Widget> _semanticGraphSection(ColorScheme cs) {
    final graph = _semanticGraph;
    if (graph == null && _semanticGraphError == null && !widget.fromGraph) {
      // v2.31.0：走到这里说明**词典推导也推不出关系**（既不在精图收录范围，
      // 词库里也没有它的词形变化/派生词/搭配）。如实说明，不静默消失。
      return <Widget>[
        _sectionTitle('局部语义图', cs),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('本词暂无内容包',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cs.onSurface)),
              const SizedBox(height: 4),
              Text(
                '「${widget.word}」既不在已核验的精图范围（当前 ${_sampleWords.length} 个词）里，'
                '词典里也推不出它的词族与搭配关系。'
                '不联网生成关系、不臆造词条；下面是已收录的词，点一下直接看它的关系图。',
                style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              _sampleWordChips(cs),
            ],
          ),
        ),
      ];
    }
    final out = <Widget>[_sectionTitle('局部语义图', cs)];
    if (graph == null) {
      if (_semanticGraphError != null) {
        out.add(Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.errorContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.error.withValues(alpha: 0.4)),
          ),
          child: Text(
            _semanticGraphError!,
            style: TextStyle(fontSize: 13, height: 1.5, color: cs.onSurface),
          ),
        ));
        return out;
      }
      out.add(Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          children: [
            Text('暂无样例', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cs.onSurface)),
            const SizedBox(height: 4),
            Text(
              '本地内容包只收录了部分词，本词还没有内容包；不切换中心、不联网生成关系。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.5, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            if (_sampleWords.isNotEmpty)
              TextButton(
                onPressed: () => _returnToSample(_sampleWords.first),
                child: Text('返回 ${_sampleWords.first} 样例'),
              ),
          ],
        ),
      ));
      return out;
    }

    final slice = sliceRelationsForDisplay(graph.relations, maxNodes: graph.uiHint.maxNodes);
    final layout = layoutSemanticGraphRing(slice.visible);
    final total = graph.relations.length;
    final pending = graph.relations.where((SemanticRelation r) => r.reviewStatus == 'pending').length;
    // 辨析按「图的中心词」找：v2.29.0 起可切到别的词，widget.word 未必还是这张图的中心词。
    final distinct = findSemanticDistinctionForWord(graph, graph.word.word) ??
        findSemanticDistinctionForWord(graph, widget.word);

    out.add(Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.8)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // v2.29.0：收录词切换行（Wrap 全展示，一眼看全；点一下就地换图，不跳页）
          if (_sampleWords.length > 1) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _sampleWordChips(cs),
            ),
            const SizedBox(height: 8),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '中心词 ${graph.word.word} · $total 条关系',
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ),
                if (graph.uiHint.showPendingBadge)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _pendingDot(),
                      const SizedBox(width: 4),
                      Text(
                        // v2.31.0：推导图明确写「词典推导」，不与精图的核验徽章混淆。
                        _semanticGraphDerived
                            ? '词典推导 · 未人工核验'
                            : '${graph.uiHint.pendingBadgeText} $pending/$total',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF8A5A00)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          SemanticGraphView(
            graph: graph,
            layout: layout,
            onTapRelation: _onTapSemanticRelation,
            onLongPressRelation: _onLongPressSemanticRelation,
            onTapCenter: _onTapSemanticCenter,
            onTapBlank: _onTapSemanticBlank,
          ),
          const SemanticGraphLegend(),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              (_semanticGraphDerived
                  ? '词典推导图：关系由本地离线词库原文确定性推导（词形变化／派生词／常用搭配／形近易混），'
                      '只含词典直接写着的关系，离线部分不含近义·相关·对照（离线词库无可靠字段，不臆造）；'
                      '未经人工逐条核验。单击节点看词条或搭配说明。'
                  : '单击节点看词条或搭配说明；长按节点弹出辨析；点空白回中心。'
                      '内容为自编并已人工核验，不代表权威词典结论。')
                  + (hasOnlineRelations(graph)
                      ? '\n紫色对照（反义）节点来自在线维基词典（CC BY-SA 4.0），联网获取、未经人工核验。'
                      : ''),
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
                  onTapRelation: _onTapSemanticRelation,
                ),
              ),
            ),
        ],
      ),
    ));

    if (distinct != null) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 10),
        child: OutlinedButton(
          onPressed: () => showWordDistinctionSheet(context, distinct),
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
                      text: distinct.words.join(' / '),
                      style: TextStyle(fontWeight: FontWeight.w600, color: cs.primary),
                    ),
                    const TextSpan(text: ' 辨析'),
                  ]),
                  style: TextStyle(fontSize: 13, color: cs.onSurface),
                ),
              ),
              Text(
                distinct.status == 'pending' ? '待核验 ›' : '查看 ›',
                style: const TextStyle(fontSize: 11, color: Color(0xFF8A5A00)),
              ),
            ],
          ),
        ),
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    final e = _entry;
    final maxH = MediaQuery.sizeOf(context).height * 0.86;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // v2.34.0：从语义图节点点进来的词卡给「← 返回」——上一级图留在栈里，pop 即回。
                if (widget.fromGraph)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back, size: 18),
                        label: const Text('返回语义图'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(widget.word, style: dt.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
                    ),
                    // 英美双发音
                    _accentButton(TtsAccent.us),
                    const SizedBox(width: 4),
                    _accentButton(TtsAccent.uk),
                  ],
                ),
                if (e != null && e.phonetic.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('/${e.phonetic}/', style: dt.bodyMedium?.copyWith(color: cs.primary)),
                  ),
                FutureBuilder<bool>(
                  future: OnlineTts.available(),
                  initialData: true,
                  builder: (context, snap) {
                    if (snap.data != false) return const SizedBox.shrink();
                    // 探测到有道不可用：真人音用不了，按钮只能用系统音；如实说明并给系统 TTS 入口
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '当前未联网，英美按钮走手机系统语音——本机若没装英音包，两个口音可能听起来一样。联网后会自动改用有道真人发音，英美差别明显。',
                            style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
                          ),
                          const SizedBox(height: 4),
                          OutlinedButton.icon(
                            onPressed: () async {
                              final ok = await TtsService.openTtsSettings();
                              if (!ok && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('没找到语音设置页，请到手机「设置 → 系统/更多设置 → 语言和输入 → 文字转语音(TTS)」里下载英语（英国）'),
                                    duration: Duration(seconds: 5),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.settings_voice, size: 16),
                            label: const Text('打开系统语音设置', style: TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                // 标签行：柯林斯 / 牛津3000 / 考试标签
                if (e != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (e.collins > 0)
                          _chip('柯林斯 ${'★' * e.collins}', cs,
                              filled: true,
                              tip: '柯林斯词典星级（1–5）：来自 ECDICT 标注，星越多代表该词在柯林斯语料里越常用。'),
                        if (e.oxford)
                          _chip('牛津 3000 核心词', cs,
                              filled: true,
                              tip: '牛津 3000：英语最高频的 3000 个核心词，属于词典词频/核心词标记。'),
                        for (final t in e.examLabels)
                          _chip(t, cs,
                              tip: '国内考试词表标记：这个词属于「$t」考试范围。灰底＝考试范围，不是频率高低。'),
                      ],
                    ),
                  ),
                if (e != null && (e.collins > 0 || e.oxford || e.examLabels.isNotEmpty))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('蓝底＝词典/词频评级，灰底＝中考高考等考试词表',
                        style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                const SizedBox(height: 4),
                if (_loading)
                  const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
                else if (e != null) ...[
                  ...e.translationLines.map((l) => _meaningLine(l, cs, dt)),
                  if (e.posDist.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '词性频率：${e.posDist.map((x) => '${x.key} ${x.value}%').join(' · ')}',
                        style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  if (e.forms.isNotEmpty) ...[
                    _sectionTitle('词形变化', cs),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final f in e.forms) _chip('${f.key} ${f.value}', cs),
                      ],
                    ),
                  ],
                  if (e.definitionLines.isNotEmpty)
                    Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 4),
                        dense: true,
                        title: Text('英文释义（英英）', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cs.primary)),
                        children: [
                          for (final l in e.definitionLines)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text('• $l', style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.4)),
                            ),
                        ],
                      ),
                    ),
                ] else
                  Text('离线词典未收录该词', style: dt.bodyMedium?.copyWith(color: cs.outline)),
                // 词族分区：同义词/同根词/常用搭配聚合成一个统一区，三块可点跳转查词。
                // 同义词、同根词原独立块已并入此处；常用短语保留带释义块（含额外信息）。
                ..._wordFamilySection(cs),
                if (_phrases.isNotEmpty) ...[
                  _sectionTitle('常用短语', cs),
                  for (final ph in _phrases.take(6))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                            text: '${ph.word}  ',
                            style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurface),
                          ),
                          TextSpan(
                            text: ph.primaryMeaning,
                            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                          ),
                        ]),
                        style: dt.bodyMedium,
                      ),
                    ),
                ],
                // 局部语义图分区：与原型一致，放在 词族/常用短语 之后、「语境：」之前（含底部辨析入口）。
                ..._semanticGraphSection(cs),
                const SizedBox(height: 12),
                Text('语境：${widget.sentence}', style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saved ? null : _addWord,
                        icon: Icon(_saved ? Icons.check : Icons.star_border),
                        label: Text(_saved ? '已在生词本' : '加入生词本'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _aiLoading ? null : _askAi,
                        icon: _aiLoading
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.auto_awesome),
                        label: const Text('AI 语境释义'),
                      ),
                    ),
                  ],
                ),
                if (_aiText != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text('AI：$_aiText', style: dt.bodyMedium),
                  ),
                ],
                if (_aiError != null) ...[
                  const SizedBox(height: 10),
                  Text(_aiError!, style: dt.bodySmall?.copyWith(color: cs.error)),
                ],
                const SizedBox(height: 10),
                // 在线例句（免费词典，联网时可用；自动在有道/维基两个源间接力）
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: _onlineLoading ? null : _loadOnline,
                      icon: _onlineLoading
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.travel_explore, size: 18),
                      label: Text(_online == null ? '在线例句（联网补充）' : '重新获取在线例句'),
                    ),
                    if (_online != null && _online!.sourceName.isNotEmpty)
                      Text('来源：${_online!.sourceName}',
                          style: dt.bodySmall?.copyWith(color: cs.outline)),
                  ],
                ),
                if (_online != null && _online!.chineseMeanings.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('在线中文释义', style: dt.bodySmall?.copyWith(color: cs.primary, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  for (final m in _online!.chineseMeanings)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text('· $m', style: dt.bodyMedium),
                    ),
                ],
                if (_online != null) ...[
                  if (_online!.examples.isEmpty)
                    Text(_online!.userMessage,
                        style: dt.bodySmall?.copyWith(color: cs.outline, height: 1.4))
                  else
                    for (final s in _online!.examples)
                      InkWell(
                        onTap: () => TtsService.speak(s.en),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.volume_up_outlined, size: 15, color: cs.primary),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(s.en, style: dt.bodyMedium?.copyWith(height: 1.4)),
                                    if (s.zh != null && s.zh!.isNotEmpty)
                                      Text(s.zh!,
                                          style: dt.bodySmall
                                              ?.copyWith(color: cs.onSurfaceVariant, height: 1.35)),
                                    if (s.source != null && s.source!.isNotEmpty)
                                      Text(s.source!,
                                          style: dt.bodySmall
                                              ?.copyWith(color: cs.outline, fontSize: 10)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                ],
                const SizedBox(height: 6),
                // 换其他词典查（免费源 + 付费源）
                TextButton.icon(
                  onPressed: () => showDictSourceSheet(context, widget.word),
                  icon: const Icon(Icons.travel_explore, size: 18),
                  label: const Text('换其他词典查'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
