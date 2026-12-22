import 'package:material_ui/material_ui.dart';

import '../dict_sources.dart';

/// 在线词典源清单：免费 / 需付费标注，点击跳转浏览器查词
class DictSourcesScreen extends StatefulWidget {
  final String word; // 打开时带入的单词（可为空，进入后再输入）
  const DictSourcesScreen({super.key, this.word = ''});

  @override
  State<DictSourcesScreen> createState() => _DictSourcesScreenState();
}

class _DictSourcesScreenState extends State<DictSourcesScreen> {
  late final TextEditingController _ctrl;
  String _word = '';

  @override
  void initState() {
    super.initState();
    _word = widget.word;
    _ctrl = TextEditingController(text: _word);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _open(DictSource s) async {
    final w = _ctrl.text.trim();
    if (w.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先输入要查的单词')));
      return;
    }
    final ok = await DictSources.open(s, w);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('无法打开浏览器')));
    }
  }

  Widget _sourceCard(DictSource s, ColorScheme cs, TextTheme dt) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(s.name,
                      style: dt.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
                ),
                if (s.badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(s.badge!,
                        style: TextStyle(fontSize: 11, color: cs.onPrimaryContainer, fontWeight: FontWeight.bold)),
                  ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: s.paid ? Colors.orange.shade100 : Colors.green.shade100,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    s.paid ? '需付费' : '免费',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: s.paid ? Colors.orange.shade900 : Colors.green.shade900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(s.desc, style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.4)),
            if (s.paid && s.priceNote.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('💰 ${s.priceNote}',
                  style: dt.bodySmall?.copyWith(color: Colors.orange.shade800, height: 1.4)),
            ],
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _open(s),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(_word.isEmpty ? '打开查词页' : '查「$_word」'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('在线词典源')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          TextField(
            controller: _ctrl,
            decoration: InputDecoration(
              labelText: '要查的单词',
              hintText: '如 relax',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: const Icon(Icons.search),
                onPressed: () => setState(() => _word = _ctrl.text.trim()),
              ),
            ),
            onSubmitted: (v) => setState(() => _word = v.trim()),
          ),
          const SizedBox(height: 10),
          Text(
            '免费源可直接查；标注「需付费」的词典需要该出版社的账号或订阅。本 App 内置的离线词典始终免费可用。',
            style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5),
          ),
          const SizedBox(height: 16),
          Text('免费可查', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.primary)),
          const SizedBox(height: 8),
          for (final s in DictSources.free) _sourceCard(s, cs, dt),
          const SizedBox(height: 14),
          Text('需付费 / 订阅',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.orange.shade800)),
          const SizedBox(height: 4),
          Text('这类词典权威性更强，但完整词条要买版权或订阅账号。',
              style: dt.bodySmall?.copyWith(color: cs.outline)),
          const SizedBox(height: 8),
          for (final s in DictSources.paid) _sourceCard(s, cs, dt),
        ],
      ),
    );
  }
}
