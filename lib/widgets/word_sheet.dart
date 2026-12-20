import 'package:material_ui/material_ui.dart';
import '../ai.dart';
import '../db.dart';
import '../dict.dart';
import '../learning.dart';
import '../models.dart';
import '../online_dict.dart';
import '../online_tts.dart';
import '../tts_service.dart';
import '../word_family.dart';
import 'dict_sources_sheet.dart';

/// 点词弹窗：离线丰富释义 + 发音 + 加入生词本 + 在线例句 + （联网）AI 语境释义
Future<void> showWordSheet(
  BuildContext context, {
  required String word,
  required String sentence,
  int? materialId,
  String translation = '',
  int timeMs = 0,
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
        timeMs: timeMs),
  );
}

class _WordSheet extends StatefulWidget {
  final String word;
  final String sentence;
  final int? materialId;
  final String translation;
  final int timeMs;
  const _WordSheet({
    required this.word,
    required this.sentence,
    this.materialId,
    this.translation = '',
    this.timeMs = 0,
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
    final e = DictService.lookup(w);
    final ph = DictService.relatedPhrases(w);
    final sr = DictService.sameRoot(w);
    final existing = await AppDb.instance.findWord(w);
    if (!mounted) return;
    setState(() {
      _entry = e;
      _phrases = ph;
      _sameRoot = sr;
      _loading = false;
      _saved = existing != null;
    });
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

  /// 词族分区：把同义词（在线）/同根词（离线）/常用搭配（离线）聚合成一个统一区。
  /// 低风险版——不画思维导图、不臆造反义词/形近词（本地词典无可靠数据源）；
  /// 只把已有的三类数据聚到一起、去重、限幅。空则返回空列表（分区不显示）。
  List<Widget> _wordFamilySection(ColorScheme cs) {
    final groups = buildWordFamily(
      synonyms: _online?.synonyms ?? const [],
      sameRoot: _sameRoot.map((e) => e.word),
      phrases: _phrases.map((e) => e.word),
    );
    if (groups.isEmpty) return const [];
    final out = <Widget>[_sectionTitle('词族', cs)];
    for (final g in groups) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text('${g.label}：',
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
