import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../db.dart';
import '../fsrs.dart';
import '../models.dart';
import 'player_screen.dart';

class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  List<WordCard> _due = [];
  List<SavedSentence> _sentences = [];
  bool _tabSentences = false; // false=生词 true=难句
  int _total = 0;
  bool _loading = true;
  bool _showAnswer = false;
  int _doneCount = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final due = await AppDb.instance.dueWords(now);
    final total = await AppDb.instance.countWords();
    final sentences = await AppDb.instance.listSentences();
    if (!mounted) return;
    setState(() {
      _due = due;
      _sentences = sentences;
      _total = total;
      _loading = false;
      _showAnswer = false;
    });
  }

  Future<void> _rate(int rating) async {
    if (_due.isEmpty) return;
    final card = _due.first;
    final r = Fsrs.review(card, rating, DateTime.now());
    card.stability = r.stability;
    card.difficulty = r.difficulty;
    card.dueMs = r.due.millisecondsSinceEpoch;
    card.reps = r.reps;
    card.lapses = r.lapses;
    await AppDb.instance.updateWord(card);
    await AppDb.instance.addReview();
    if (!mounted) return;
    setState(() {
      _due.removeAt(0);
      _showAnswer = false;
      _doneCount++;
    });
    if (_due.isEmpty) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_tabSentences
            ? '难句复习（${_sentences.length} 句）'
            : (_due.isEmpty && !_loading ? '生词复习' : '生词复习（待复习 ${_due.length}）')),
        actions: [
          IconButton(
            tooltip: _tabSentences ? '切到生词' : '切到难句',
            onPressed: () => setState(() => _tabSentences = !_tabSentences),
            icon: Icon(_tabSentences ? Icons.style_outlined : Icons.format_quote),
          ),
          IconButton(tooltip: '刷新', onPressed: _reload, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _tabSentences
              ? _buildSentences(cs)
              : _due.isEmpty
              ? _buildEmpty(cs)
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Expanded(
                        child: Card(
                          elevation: 0,
                          color: cs.surfaceContainerLow,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          child: SizedBox.expand(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const SizedBox(height: 20),
                                  Text(_due.first.word,
                                      style: const TextStyle(fontSize: 34, fontWeight: FontWeight.bold)),
                                  if (_due.first.phonetic.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text('/${_due.first.phonetic}/',
                                          style: TextStyle(fontSize: 16, color: cs.primary)),
                                    ),
                                  if (_due.first.context.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 18),
                                      child: Text(
                                        _showAnswer ? _due.first.context : _maskContext(_due.first.context, _due.first.word),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 16, height: 1.5, color: cs.onSurfaceVariant),
                                      ),
                                    ),
                                  const SizedBox(height: 24),
                                  if (!_showAnswer)
                                    FilledButton.tonal(
                                      onPressed: () => setState(() => _showAnswer = true),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                                        child: Text('显示答案'),
                                      ),
                                    )
                                  else
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: cs.primaryContainer.withValues(alpha: 0.5),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _due.first.meaning.isEmpty ? '（无释义）' : _due.first.meaning,
                            style: const TextStyle(fontSize: 16, height: 1.5),
                          ),
                          if (_due.first.materialId != null && _due.first.timeMs > 0) ...[
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: () => _openAt(
                                  _due.first.materialId!, _due.first.timeMs),
                              icon: const Icon(Icons.play_circle_outline, size: 18),
                              label: const Text('回原片听这一句'),
                            ),
                          ],
                        ],
                      ),
                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_showAnswer) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            _rateBtn('重来', '10分钟后', const Color(0xFFE53935), 1),
                            const SizedBox(width: 8),
                            _rateBtn('困难', '较久', const Color(0xFFFB8C00), 2),
                            const SizedBox(width: 8),
                            _rateBtn('良好', '正常', const Color(0xFF43A047), 3),
                            const SizedBox(width: 8),
                            _rateBtn('简单', '很久', const Color(0xFF1E88E5), 4),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text('生词本共 $_total 词 · 本次已复习 $_doneCount 个',
                            style: TextStyle(fontSize: 12, color: cs.outline)),
                      ],
                    ],
                  ),
                ),
    );
  }

  /// 跳回原资料的指定时间点：借 lastPosMs 传进去，播放器会 seek 过去
  Future<void> _openAt(int materialId, int timeMs) async {
    final mats = await AppDb.instance.listMaterials();
    final target = mats.where((m) => m.id == materialId).toList();
    if (target.isEmpty || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('原资料已删除，无法跳转')));
      }
      return;
    }
    final item = target.first..lastPosMs = timeMs;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PlayerScreen(item: item)),
    );
    if (mounted) _reload();
  }

  Widget _buildSentences(ColorScheme cs) {
    if (_sentences.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.format_quote, size: 56, color: cs.outline),
              const SizedBox(height: 12),
              Text('还没有收藏难句',
                  style: TextStyle(fontSize: 18, color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              Text('播放器底部「收藏难句」把当前句存进来，\n可一键跳回原句反复练。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: cs.outline, height: 1.6)),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _sentences.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final s = _sentences[i];
        return Card(
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.text, style: const TextStyle(fontSize: 16, height: 1.5)),
                if (s.translation.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(s.translation,
                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant, height: 1.4)),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => _openAt(s.materialId, s.timeMs),
                      icon: const Icon(Icons.play_circle_outline, size: 18),
                      label: const Text('回原句练'),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () async {
                        await AppDb.instance.deleteSentence(s.id!);
                        await _reload();
                      },
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('删除'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _rateBtn(String label, String sub, Color color, int rating) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _rate(rating),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: Column(
            children: [
              Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 2),
              Text(sub, style: TextStyle(fontSize: 10, color: color.withValues(alpha: 0.8))),
            ],
          ),
        ),
      ),
    );
  }

  String _maskContext(String context, String word) {
    final re = RegExp(RegExp.escape(word), caseSensitive: false);
    return context.replaceAll(re, '_____');
  }

  Widget _buildEmpty(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_total > 0 ? Icons.check_circle_outline : Icons.style_outlined,
                size: 64, color: _total > 0 ? Colors.green : cs.outline),
            const SizedBox(height: 16),
            Text(
              _total > 0 ? '今天的复习完成了' : '生词本还是空的',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              _total > 0
                  ? '生词本共 $_total 词，下次到期会自动出现在这里。'
                  : '在播放器里点字幕上的单词 →「加入生词本」，\n就会按间隔复习自动安排今天、明天、后天……',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }
}
