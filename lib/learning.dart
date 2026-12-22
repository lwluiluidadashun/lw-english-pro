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

/// A-B 满遍数 tick 的判定：返回是否回跳、是否刚播满、回跳目标。
/// 满遍数时刻意把 seekToMs 置 null——调用方据此不再执行 _seek，
/// 根治「先 _ab=null 再 _ab!.aMs」的必现空断言。
typedef AbTickDecision = ({bool shouldLoop, bool finished, int? seekToMs});

AbTickDecision abTickDecision({
  required int posMs,
  required int aMs,
  required int bMs,
  required int subOffsetMs,
  required int repeat,
  required int done,
}) {
  final shouldLoop = shouldLoopBackAb(
    posMs: posMs,
    range: AbRange(aMs, bMs),
    subOffsetMs: subOffsetMs,
  );
  if (!shouldLoop) return (shouldLoop: false, finished: false, seekToMs: null);
  final finished = repeat > 0 && done + 1 >= repeat;
  return (
    shouldLoop: true,
    finished: finished,
    seekToMs: finished ? null : aMs + subOffsetMs,
  );
}

/// 收藏切换决策：找不到对应行时保持原状态，绝不「静默说谎」。
enum SavedToggleAction { save, delete, noop }

typedef SavedToggleDecision = ({
  SavedToggleAction action,
  bool newFlag,
  String message,
});

SavedToggleDecision toggleSavedDecision({
  required bool saved,
  required Iterable<int> lineIndexes,
  required int curIndex,
}) {
  if (!saved) {
    return (
      action: SavedToggleAction.save,
      newFlag: true,
      message: '已收藏难句，可到复习页练习',
    );
  }
  if (lineIndexes.contains(curIndex)) {
    return (
      action: SavedToggleAction.delete,
      newFlag: false,
      message: '已取消收藏',
    );
  }
  return (
    action: SavedToggleAction.noop,
    newFlag: true,
    message: '未找到对应的已收藏句子，状态保持不变',
  );
}

/// 自动对齐用绝对偏移，重复点击不会累加。
int absoluteAlignOffset({required int posMs, required int lineStartMs}) =>
    posMs - lineStartMs;

/// 弹窗期间播放继续，译文必须写回打开弹窗时快照的那一句。
int stableExplainIndex({
  required int openIndex,
  required int currentIndex,
  required int length,
}) {
  if (length <= 0) return 0;
  final i = openIndex >= 0 && openIndex < length ? openIndex : currentIndex;
  return i >= 0 && i < length ? i : 0;
}

/// 断点节流：用绝对差，往回拖之后仍能继续写盘。
bool shouldSavePosition(int ms, int lastMs) => (ms - lastMs).abs() >= 5000;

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

/// 小窗口底部细进度条：把条上的水平位置换算成目标播放毫秒。
/// [dx] 是相对进度条左端的偏移，[width] 是进度条宽度。
/// 一律夹在 0..[durationMs]，宽度/时长非法时返回 0（不除零、不越界 seek）。
int seekMsFromDx({
  required double dx,
  required double width,
  required int durationMs,
}) {
  if (width <= 0 || durationMs <= 0) return 0;
  final ratio = (dx / width).clamp(0.0, 1.0);
  return (ratio * durationMs).round();
}

/// 小窗口底部细进度条：已播比例，用于画轨道；时长未知时为 0。
double progressFraction({required int posMs, required int durationMs}) {
  if (durationMs <= 0) return 0;
  return (posMs / durationMs).clamp(0.0, 1.0);
}

/// 竖屏播放器视频舞台的最大高度：给下方字幕列表与控制区留出可操作空间。
///
/// 竖屏短视频（宽高比 < 1）在竖屏页按屏宽撑满时，高度 = 屏宽 / aspectRatio
/// 会超过整屏，把字幕列表和底部解析按钮挤出屏幕（大哥 12-19 竖屏视频反馈）。
/// 本函数给出高度上限：
/// - 横屏视频（aspectRatio >= 1）自然高度本就小，返回自然高度，零回归；
/// - 竖屏视频按 [maxFraction] 截断，画面按原比例缩宽、两侧留黑。
/// 非法入参返回 0，调用方据此退化为不设上限。
double videoStageMaxHeight({
  required double aspectRatio,
  required double screenWidth,
  required double availableHeight,
  double maxFraction = 0.45,
}) {
  if (aspectRatio <= 0 || screenWidth <= 0 || availableHeight <= 0) return 0;
  final natural = screenWidth / aspectRatio;
  final cap = availableHeight * maxFraction.clamp(0.0, 1.0);
  return natural > cap ? cap : natural;
}

/// 字幕列表真实几何居中：把 getOffsetToReveal 给出的目标偏移夹进可滚动范围。
/// 列表不可滚动或上界非法时一律返回 0，不产生越界 animateTo。
double clampScrollTarget({required double target, required double maxScrollExtent}) {
  final max = maxScrollExtent > 0 ? maxScrollExtent : 0.0;
  return target.clamp(0.0, max).toDouble();
}

/// 当前句离得太远、ListView.builder 还没构建它时，需先用估算行高粗定位一次，
/// 把该句带进可视范围，随后仍由真实几何精调（估算误差不再累积到最终位置）。
/// 连续切句（gap 小）不需要，避免每句都 jump 造成闪烁。
bool needRoughJump({
  required int indexGap,
  required double estimatedItemHeight,
  required double viewportHeight,
}) {
  if (indexGap == 0 || estimatedItemHeight <= 0 || viewportHeight <= 0) return false;
  return indexGap.abs() * estimatedItemHeight > viewportHeight * 1.5;
}

/// 耗时显示：让真机能直接量出「在线 vs 端侧」快慢，不靠猜。
/// 在线整篇一次请求、端侧逐句推理，秒/句是可比的口径。
String formatElapsed(int ms, int lines) {
  final sec = (ms / 1000).toStringAsFixed(1);
  if (lines <= 0) return '用时 $sec 秒';
  final per = (ms / 1000 / lines).toStringAsFixed(1);
  return '用时 $sec 秒（$per 秒/句，共 $lines 句）';
}
