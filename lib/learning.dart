/// 精听学习的纯逻辑：断点、A-B 区间、语境与 CSV 导出。
/// 全部无副作用、无 Flutter 依赖，便于单测内容断言。

/// 断点续学：只恢复「合理区间」的进度。
/// 开头 0 与结尾 2 秒内都不恢复——结尾恢复会让人一打开就跳到片尾，
/// 开头恢复没有意义；两者都会制造「续学坏了」的错觉。
int resumePositionMs(int lastPosMs, int durationMs) {
  if (lastPosMs <= 0 || durationMs <= 0) return 0;
  if (lastPosMs >= durationMs - 2000) return 0;
  return lastPosMs;
}

/// A-B 区间：校正后的起止毫秒（含字幕偏移补偿由调用方处理）。
class AbRange {
  final int aMs;
  final int bMs;
  const AbRange(this.aMs, this.bMs);

  bool contains(int posMs) => posMs >= aMs && posMs <= bMs;
  int get lengthMs => bMs - aMs;
}

/// 规范化 A-B：A 不能为负；B 必须大于 A 且不超过时长；区间至少 200ms。
/// 用户拖端点常出现 A>B、B 越界，直接拿去循环会瞬间回跳或死循环。
AbRange normalizeAbRange(int aMs, int bMs, int durationMs) {
  final a = aMs < 0 ? 0 : aMs;
  final max = durationMs > 0 ? durationMs : a + 200;
  var b = bMs;
  if (b <= a + 200) b = a + 200;
  if (b > max) b = max;
  return AbRange(a, b);
}

/// 播到 B 后是否回跳到 A。
/// [posMs] 是实际播放位置，[subOffsetMs] 是字幕偏移：正=字幕提前，
/// 所以字幕时间 = 播放时间 - 偏移，判断时要把 B 的字幕时间换回播放时间。
bool shouldLoopBackAb({
  required int posMs,
  required AbRange range,
  required int subOffsetMs,
}) {
  final bPlayMs = range.bMs + subOffsetMs;
  return posMs >= bPlayMs && posMs < bPlayMs + 3000;
}

/// 单句循环是否该回跳（沿用现有语义：句尾后 3 秒内回跳）。
bool shouldLoopBackLine({
  required int posMs,
  required int lineEndMs,
  required int subOffsetMs,
}) {
  final endPlayMs = lineEndMs + subOffsetMs;
  return posMs >= endPlayMs && posMs < endPlayMs + 3000;
}

/// CSV 单元格：逗号、双引号、换行必须转义；空值写空串；中文原样保留。
String csvCell(Object? value) {
  final s = value?.toString() ?? '';
  final needQuote = s.contains(',') ||
      s.contains('"') ||
      s.contains('\n') ||
      s.contains('\r');
  if (!needQuote) return s;
  return '"${s.replaceAll('"', '""')}"';
}

/// CSV 一行。带 BOM 的 UTF-8 由导出处统一加，不在单元格里加。
String csvLine(List<Object?> cells) => cells.map(csvCell).join(',');

/// 生词语境：原句 + 中文翻译 + 可回跳的时间点。
/// 复习卡展示时用「原句\n译：xxx」；没有翻译就不留空行。
String formatWordContext({
  required String sentence,
  String translation = '',
  int timeMs = 0,
}) {
  final buf = StringBuffer(sentence.trim());
  final tr = translation.trim();
  if (tr.isNotEmpty) buf.write('\n译：$tr');
  if (timeMs > 0) buf.write('\n@${_fmtStamp(timeMs)}');
  return buf.toString();
}

String _fmtStamp(int ms) {
  final total = ms ~/ 1000;
  final m = total ~/ 60;
  final s = total % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// 难句唯一键：同一资料同一句只收藏一次。
String sentenceKey(int materialId, int lineIndex) => '$materialId:$lineIndex';

/// 秒数格式化（播放器时间栏与断点提示共用）。
String formatSeconds(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

/// 让第 [index] 行落在列表视口正中的滚动偏移。
/// 列表行高可能不均，这里用估算行高，够用且不会因测量抖动反复跳。
/// 首尾和短列表都夹在合法范围内，避免 animateTo 抛 RangeError。
double centerScrollOffset({
  required int index,
  required double itemHeight,
  required double viewportHeight,
  required double maxScrollExtent,
}) {
  if (index < 0 || itemHeight <= 0 || viewportHeight <= 0) return 0;
  final max = maxScrollExtent > 0 ? maxScrollExtent : 0.0;
  final raw = index * itemHeight + itemHeight / 2 - viewportHeight / 2;
  return raw.clamp(0.0, max).toDouble();
}
