import 'package:material_ui/material_ui.dart';

import '../dict_sources.dart';

/// 词典源选择弹层（从查词面板调用）
Future<void> showDictSourceSheet(BuildContext context, String word) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DictSourceSheet(word: word),
  );
}

class _DictSourceSheet extends StatelessWidget {
  final String word;
  const _DictSourceSheet({required this.word});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('用其他词典查「$word」',
                  style: dt.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text('在浏览器中打开，会带上你要查的单词',
                  style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 12),
              for (final s in DictSources.free) _row(s, cs, dt, context),
              const SizedBox(height: 10),
              Text('需付费 / 订阅', style: dt.bodySmall?.copyWith(color: Colors.orange.shade800, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              for (final s in DictSources.paid) _row(s, cs, dt, context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(DictSource s, ColorScheme cs, TextTheme dt, BuildContext ctx) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        s.paid ? Icons.lock_outline : Icons.public,
        size: 20,
        color: s.paid ? Colors.orange.shade700 : cs.primary,
      ),
      title: Text(s.name, style: dt.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
      subtitle: Text(
        s.paid ? s.priceNote : s.desc,
        style: dt.bodySmall?.copyWith(color: cs.outline, height: 1.35),
      ),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () async {
        final ok = await DictSources.open(s, word);
        if (ok && ctx.mounted) Navigator.pop(ctx);
      },
    );
  }
}
