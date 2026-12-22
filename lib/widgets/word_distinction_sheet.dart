// 易混词辨析卡片（底部弹窗）：长按易混节点与底部辨析入口共用。
// 内容来自只读样例 JSON 的 distinctions；每条要点带例句；pending 一律明示「待核验」。
import 'package:material_ui/material_ui.dart';

import '../semantic_graph.dart';

const Color _kPendingText = Color(0xFF8A5A00);

Future<void> showWordDistinctionSheet(BuildContext context, SemanticDistinction distinction) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _WordDistinctionSheet(distinction: distinction),
  );
}

class _WordDistinctionSheet extends StatelessWidget {
  const _WordDistinctionSheet({required this.distinction});

  final SemanticDistinction distinction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final maxH = MediaQuery.sizeOf(context).height * 0.82;
    final title = distinction.title.isNotEmpty
        ? distinction.title
        : '${distinction.words.join(' / ')} 辨析';
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: cs.onSurface),
                  ),
                  if (distinction.status == 'pending')
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF1D6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        '待核验',
                        style: TextStyle(fontSize: 11, color: _kPendingText),
                      ),
                    ),
                ],
              ),
              for (final point in distinction.points)
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.8)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        point.title,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onSurface),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        point.detail,
                        style: TextStyle(fontSize: 12.5, height: 1.6, color: cs.onSurface),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '例：${point.example}',
                          style: TextStyle(fontSize: 11.5, height: 1.55, color: cs.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                '状态：${distinction.status} · manual_draft=${distinction.manualDraft}\n'
                '来源：${distinction.source}\n'
                '许可：${distinction.license}\n'
                '后续规划补 reviewed_by / reviewed_at 复核字段，P0 暂保持待核验。',
                style: TextStyle(fontSize: 11, height: 1.6, color: cs.outline),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('关闭'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
