import 'dart:math' as math;
import 'models.dart';

/// FSRS-4.5 简化实现：稳定性 / 难度 / 到期时间
/// rating: 1=重来 2=困难 3=良好 4=简单
class FsrsResult {
  final double stability;
  final double difficulty;
  final DateTime due;
  final int reps;
  final int lapses;
  FsrsResult(this.stability, this.difficulty, this.due, this.reps, this.lapses);
}

class Fsrs {
  static const List<double> w = [
    0.4072, 1.1829, 3.1262, 15.4722, 7.2102, 0.5316, 1.0651, 0.0234,
    1.616, 0.1544, 1.0824, 1.9813, 0.0953, 0.2975, 2.2042, 0.2407,
    2.9466, 0.5034, 0.6567,
  ];

  static double _clampD(double d) => d < 1 ? 1 : (d > 10 ? 10 : d);

  static FsrsResult review(WordCard card, int rating, DateTime now) {
    final reps = card.reps + 1;
    final lapses = card.lapses + (rating == 1 ? 1 : 0);

    if (card.reps == 0) {
      final s = w[rating - 1];
      final d = _clampD(w[4] - (rating - 3) * w[5]);
      final due = now.add(Duration(minutes: (s * 24 * 60).round()));
      return FsrsResult(s, d, due, reps, lapses);
    }

    final elapsedDays = math.max(0.0, (now.millisecondsSinceEpoch - card.dueMs) / 86400000.0);
    // 距上次复习的时间近似用 stability 区间内的流逝；这里以 due 为基准做简化
    final sPrev = card.stability <= 0 ? 1.0 : card.stability;
    final r = math.pow(1 + elapsedDays / (9 * sPrev), -1).toDouble();

    double dNew = card.difficulty - w[6] * (rating - 3);
    dNew = _clampD(w[7] * (w[4] - 3) + (1 - w[7]) * dNew);

    double sNew;
    if (rating == 1) {
      sNew = w[11] *
          math.pow(card.difficulty, -w[12]) *
          (math.pow(sPrev + 1, w[13]) - 1) *
          math.exp((1 - r) * w[14]);
      if (sNew < 0.1) sNew = 0.1;
      // 重来：10 分钟后再出现
      return FsrsResult(sNew, dNew, now.add(const Duration(minutes: 10)), reps, lapses);
    }
    final hardPenalty = rating == 2 ? w[15] : 1.0;
    final easyBonus = rating == 4 ? w[16] : 1.0;
    sNew = sPrev *
        (1 +
            math.exp(w[8]) *
                (11 - dNew) *
                math.pow(sPrev, -w[9]) *
                (math.exp((1 - r) * w[10]) - 1) *
                hardPenalty *
                easyBonus);
    if (sNew < sPrev) sNew = sPrev;
    if (sNew > 3650) sNew = 3650;
    final due = now.add(Duration(minutes: (sNew * 24 * 60).round()));
    return FsrsResult(sNew, dNew, due, reps, lapses);
  }
}
