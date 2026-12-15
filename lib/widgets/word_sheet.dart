import 'package:material_ui/material_ui.dart';
import '../ai.dart';
import '../db.dart';
import '../dict.dart';
import '../models.dart';
import '../tts_service.dart';

/// 点词弹窗：离线释义 + 发音 + 加入生词本 + （联网）AI 语境释义
Future<void> showWordSheet(
  BuildContext context, {
  required String word,
  required String sentence,
  int? materialId,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _WordSheet(word: word, sentence: sentence, materialId: materialId),
  );
}

class _WordSheet extends StatefulWidget {
  final String word;
  final String sentence;
  final int? materialId;
  const _WordSheet({required this.word, required this.sentence, this.materialId});

  @override
  State<_WordSheet> createState() => _WordSheetState();
}

class _WordSheetState extends State<_WordSheet> {
  DictEntry? _entry;
  bool _loading = true;
  bool _aiLoading = false;
  String? _aiText;
  String? _aiError;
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
    final existing = await AppDb.instance.findWord(w);
    if (!mounted) return;
    setState(() {
      _entry = e;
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
      meaning: (_aiText ?? _entry?.definition ?? '').trim(),
      context: widget.sentence,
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    return SafeArea(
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
                  IconButton.filledTonal(
                    tooltip: '发音',
                    onPressed: () => TtsService.speak(widget.word),
                    icon: const Icon(Icons.volume_up),
                  ),
                ],
              ),
              if (_entry != null && _entry!.phonetic.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('/${_entry!.phonetic}/', style: dt.bodyMedium?.copyWith(color: cs.primary)),
                ),
              const SizedBox(height: 4),
              if (_loading)
                const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
              else if (_entry != null)
                Text(_entry!.definition, style: dt.bodyLarge)
              else
                Text('离线词典未收录该词', style: dt.bodyMedium?.copyWith(color: cs.outline)),
              const SizedBox(height: 12),
              Text('语境：${widget.sentence}',
                  style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 14),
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
            ],
          ),
        ),
      ),
    );
  }
}
