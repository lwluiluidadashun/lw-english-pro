import 'package:material_ui/material_ui.dart';

import '../db.dart';
import '../models.dart';

class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  Map<String, DailyStat> _stats = {};
  int _words = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final s = await AppDb.instance.allStats();
    final w = await AppDb.instance.countWords();
    if (!mounted) return;
    setState(() {
      _stats = s;
      _words = w;
      _loading = false;
    });
  }

  bool _active(DailyStat? s) => s != null && (s.seconds > 0 || s.reviews > 0 || s.newWords > 0);

  int _streak() {
    var count = 0;
    var d = DateTime.now();
    // 今天没学不断签（从昨天算起）
    if (!_active(_stats[todayStr(d)])) {
      d = d.subtract(const Duration(days: 1));
    }
    while (_active(_stats[todayStr(d)])) {
      count++;
      d = d.subtract(const Duration(days: 1));
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading) return const Center(child: CircularProgressIndicator());
    final today = _stats[todayStr()] ?? DailyStat(date: todayStr());
    final mins = (today.seconds / 60).round();
    return Scaffold(
      appBar: AppBar(title: const Text('学习统计')),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                _statCard('今日时长', '$mins 分钟', Icons.timer_outlined, cs),
                const SizedBox(width: 8),
                _statCard('今日复习', '${today.reviews} 次', Icons.refresh, cs),
                const SizedBox(width: 8),
                _statCard('今日新词', '${today.newWords} 个', Icons.star_outline, cs),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _statCard('连续打卡', '${_streak()} 天', Icons.local_fire_department_outlined, cs),
                const SizedBox(width: 8),
                _statCard('生词本', '$_words 词', Icons.menu_book_outlined, cs),
                const SizedBox(width: 8),
                _statCard('学习天数', '${_stats.values.where((s) => _active(s)).length} 天', Icons.calendar_month_outlined, cs),
              ],
            ),
            const SizedBox(height: 20),
            Text('最近 12 周学习热力图', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: cs.onSurface)),
            const SizedBox(height: 4),
            Text('颜色越深，当天学习时间越长', style: TextStyle(fontSize: 12, color: cs.outline)),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: cs.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _buildHeatmap(cs),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('少', style: TextStyle(fontSize: 11, color: cs.outline)),
                const SizedBox(width: 4),
                for (final lv in [0, 1, 2, 3, 4]) ...[
                  Container(width: 11, height: 11, decoration: BoxDecoration(color: _cellColor(lv, cs), borderRadius: BorderRadius.circular(2))),
                  const SizedBox(width: 3),
                ],
                const SizedBox(width: 7),
                Text('多', style: TextStyle(fontSize: 11, color: cs.outline)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildHeatmap(ColorScheme cs) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // 从 11 周前的周一开始，共 12 周
    final start = today.subtract(Duration(days: today.weekday - 1 + 7 * 11));
    final cols = <Widget>[];
    for (var w = 0; w < 12; w++) {
      final cells = <Widget>[];
      for (var d = 0; d < 7; d++) {
        final date = start.add(Duration(days: w * 7 + d));
        if (date.isAfter(today)) {
          cells.add(const SizedBox(width: 13, height: 13, child: SizedBox()));
          continue;
        }
        final s = _stats[todayStr(date)];
        final level = _level(s);
        cells.add(Tooltip(
          message: '${todayStr(date)}  ${((s?.seconds ?? 0) / 60).round()}分钟 · 复习${s?.reviews ?? 0} · 新词${s?.newWords ?? 0}',
          child: Container(
            width: 13,
            height: 13,
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: _cellColor(level, cs), borderRadius: BorderRadius.circular(3)),
          ),
        ));
      }
      cols.add(Column(mainAxisSize: MainAxisSize.min, children: cells));
    }
    return cols;
  }

  int _level(DailyStat? s) {
    if (s == null) return 0;
    final m = s.seconds / 60;
    if (m <= 0 && s.reviews == 0 && s.newWords == 0) return 0;
    if (m < 5) return 1;
    if (m < 15) return 2;
    if (m < 30) return 3;
    return 4;
  }

  Color _cellColor(int level, ColorScheme cs) {
    if (level == 0) return cs.surfaceContainerHighest;
    return cs.primary.withValues(alpha: [0.0, 0.3, 0.55, 0.78, 0.95][level]);
  }

  Widget _statCard(String label, String value, IconData icon, ColorScheme cs) {
    return Expanded(
      child: Card(
        elevation: 0,
        color: cs.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, size: 20, color: cs.primary),
              const SizedBox(height: 6),
              Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(label, style: TextStyle(fontSize: 11, color: cs.outline)),
            ],
          ),
        ),
      ),
    );
  }
}
