/// 硬字幕 OCR 兜底的纯函数层：只做计算，不碰 IO / ML Kit / UI，便于单测与复用。
///
/// 链路定位：有人声的视频优先走 ASR；本层只处理「无音轨 / 有人声但 ASR 失败」
/// 且用户手动框选字幕区域的场景。OCR 产出的 SubtitleCue 与 ASR 完全同构，
/// 共用 cuesToSrt 落库，播放器无需改动。
library;

import 'auto_subtitle.dart' show SubtitleCue;

/// 折叠 OCR 文本空白并去首尾空格。
String normalizeOcrText(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// 两段文本的相似度（0~1），基于最长公共子序列，忽略大小写与空白差异。
/// 用于容忍 OCR 单字抖动的「同句判定」，不用于任何原文改写。
double textSimilarity(String a, String b) {
  final x = normalizeOcrText(a).toLowerCase();
  final y = normalizeOcrText(b).toLowerCase();
  if (x == y) return 1.0;
  if (x.isEmpty || y.isEmpty) return 0.0;
  // LCS 动态规划，滚动数组省内存。
  final prev = List<int>.filled(y.length + 1, 0);
  final cur = List<int>.filled(y.length + 1, 0);
  for (var i = 1; i <= x.length; i++) {
    cur[0] = 0;
    for (var j = 1; j <= y.length; j++) {
      cur[j] = x.codeUnitAt(i - 1) == y.codeUnitAt(j - 1)
          ? prev[j - 1] + 1
          : (prev[j] > cur[j - 1] ? prev[j] : cur[j - 1]);
    }
    for (var j = 0; j <= y.length; j++) {
      prev[j] = cur[j];
    }
  }
  return (2 * prev[y.length]) / (x.length + y.length);
}

/// 判断相邻两帧采样是否发生明显变化（用于「没变就复用上一帧结果」）。
/// [a]/[b] 是等长的灰度采样点；[threshold] 是平均绝对差阈值。
bool frameChanged(List<int> a, List<int> b, {int threshold = 8}) {
  if (a.length != b.length) return true;
  if (a.isEmpty) return false;
  var sum = 0;
  for (var i = 0; i < a.length; i++) {
    final d = a[i] - b[i];
    sum += d < 0 ? -d : d;
  }
  return sum / a.length > threshold;
}

/// 归一化坐标点（0~1）。用 record 而非 dart:ui.Offset，保持本层无 Flutter 依赖。
typedef OcrPoint = ({double x, double y});

/// 框选把手：四角 / 框内（整体移动）/ 框外（重新画框）。
enum OcrHandle { topLeft, topRight, bottomLeft, bottomRight, inside, outside }

/// 由两个任意对角点生成规范化的框选区域（自动夹到画面内）。
OcrRegion ocrRectFromPoints(OcrPoint a, OcrPoint b) {
  var x = a.x < b.x ? a.x : b.x;
  var y = a.y < b.y ? a.y : b.y;
  var w = (a.x - b.x).abs();
  var h = (a.y - b.y).abs();
  if (w < 0.05) w = 0.05;
  if (h < 0.05) h = 0.05;
  if (x + w > 1) x = 1 - w;
  if (y + h > 1) y = 1 - h;
  if (x < 0) x = 0;
  if (y < 0) y = 0;
  return OcrRegion(x: x, y: y, width: w, height: h);
}

/// 整体平移框选区域（夹在画面内）。
OcrRegion ocrShiftRegion(OcrRegion r, double dx, double dy) {
  final c = r.clamped();
  var x = c.x + dx;
  var y = c.y + dy;
  if (x < 0) x = 0;
  if (y < 0) y = 0;
  if (x > 1 - c.width) x = 1 - c.width;
  if (y > 1 - c.height) y = 1 - c.height;
  return OcrRegion(x: x, y: y, width: c.width, height: c.height);
}

/// 拖动某个角把手到 [p]，对角保持不动，生成新框。
OcrRegion ocrResizeCorner(
  OcrRegion r,
  OcrHandle corner,
  OcrPoint p,
) {
  var x1 = r.x;
  var y1 = r.y;
  var x2 = r.x + r.width;
  var y2 = r.y + r.height;
  switch (corner) {
    case OcrHandle.topLeft:
      x1 = p.x;
      y1 = p.y;
    case OcrHandle.topRight:
      x2 = p.x;
      y1 = p.y;
    case OcrHandle.bottomLeft:
      x1 = p.x;
      y2 = p.y;
    case OcrHandle.bottomRight:
      x2 = p.x;
      y2 = p.y;
    case OcrHandle.inside:
    case OcrHandle.outside:
      return r;
  }
  return ocrRectFromPoints((x: x1, y: y1), (x: x2, y: y2));
}

/// 命中测试：触点 [p] 落在哪个把手 / 框内 / 框外。四角优先于框内。
OcrHandle ocrHitHandle(OcrPoint p, OcrRegion r, {double tol = 0.05}) {
  final corners = <OcrHandle, OcrPoint>{
    OcrHandle.topLeft: (x: r.x, y: r.y),
    OcrHandle.topRight: (x: r.x + r.width, y: r.y),
    OcrHandle.bottomLeft: (x: r.x, y: r.y + r.height),
    OcrHandle.bottomRight: (x: r.x + r.width, y: r.y + r.height),
  };
  for (final e in corners.entries) {
    final c = e.value;
    if ((p.x - c.x).abs() <= tol && (p.y - c.y).abs() <= tol) return e.key;
  }
  if (p.x >= r.x && p.x <= r.x + r.width && p.y >= r.y && p.y <= r.y + r.height) {
    return OcrHandle.inside;
  }
  return OcrHandle.outside;
}

/// 用户框选的字幕区域，坐标为相对画面的归一化比例（0~1）。
class OcrRegion {
  final double x;
  final double y;
  final double width;
  final double height;

  const OcrRegion({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  /// 夹到画面内，防止越界导致 ffmpeg crop 失败。
  OcrRegion clamped() {
    final w = width.clamp(0.05, 1.0);
    final h = height.clamp(0.05, 1.0);
    return OcrRegion(
      x: x.clamp(0.0, 1.0 - w),
      y: y.clamp(0.0, 1.0 - h),
      width: w,
      height: h,
    );
  }
}

/// ffmpeg 按帧间隔抽帧 + 只裁框选区域的命令。
/// 输出 [outPattern] 需含 `%04d`（如 `frames/f_%04d.jpg`）。
/// 用 iw/ih 比例表达式裁剪，无需 ffprobe 取分辨率。
String ocrFrameCommand(
  String inputPath,
  String outPattern,
  OcrRegion region, {
  double intervalSec = 1.0,
}) {
  final r = region.clamped();
  String num(double v) => v.toStringAsFixed(4);
  final fps = intervalSec > 0 ? (1 / intervalSec).toStringAsFixed(3) : '1';
  final vf = 'fps=$fps,crop=iw*${num(r.width)}:ih*${num(r.height)}:iw*${num(r.x)}:ih*${num(r.y)}';
  return '-y -i "$inputPath" -vf "$vf" -q:v 5 "$outPattern"';
}

/// 抽取单帧预览图（用于试识别）的 ffmpeg 命令：-ss 前置快速定位 + 比例裁剪。
String ocrPreviewCommand(
  String inputPath,
  String outPath,
  int timeMs,
  OcrRegion region,
) {
  final r = region.clamped();
  String num(double v) => v.toStringAsFixed(4);
  final sec = (timeMs / 1000).toStringAsFixed(3);
  final vf = 'crop=iw*${num(r.width)}:ih*${num(r.height)}:iw*${num(r.x)}:ih*${num(r.y)}';
  return '-y -ss $sec -i "$inputPath" -vf "$vf" -frames:v 1 -q:v 5 "$outPath"';
}

/// 第 [n] 帧（从 1 起）对应的视频时间点（毫秒）。
int ocrFrameTimeMs(int n, {double intervalSec = 1.0}) =>
    ((n - 1) * intervalSec * 1000).round();

/// 预览帧时间夹取：不许越过视频末尾（留尾部保护，避免 -ss 定位后取不到帧）。
/// [durationMs] <= 0 表示时长探测失败，此时不擅自改请求值，由界面如实提示「时长未知」。
int clampPreviewTimeMs(int requestedMs, int durationMs, {int tailGuardMs = 500}) {
  final req = requestedMs < 0 ? 0 : requestedMs;
  if (durationMs <= 0) return req;
  final max = durationMs - tailGuardMs;
  return req > max ? (max < 0 ? 0 : max) : req;
}

/// 预览时间显示：mm:ss / h:mm:ss（与 SRT 时间串不同，不给毫秒）。
String formatPreviewTime(int ms) {
  final total = ms < 0 ? 0 : ms ~/ 1000;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// 一行 OCR 文本及其在画面中的归一化位置（0~1）。
class OcrLine {
  final String text;
  final double top;
  final double bottom;
  final double confidence;

  const OcrLine({
    required this.text,
    required this.top,
    required this.bottom,
    required this.confidence,
  });
}

/// 一帧 OCR 结果：[timeMs] 为该帧在视频中的时间点。
class OcrFrame {
  final int timeMs;
  final List<OcrLine> lines;

  const OcrFrame(this.timeMs, this.lines);
}

/// 从一帧里挑出英文行：只认置信度达标、中心点落在用户框选纵向区域内的行，
/// 区域内多行时取最靠上的一行（双语硬字幕通常英文在上、中文在下）。
String? pickEnglishLine(
  OcrFrame frame, {
  required double regionTop,
  required double regionBottom,
  double minConfidence = 0.5,
}) {
  final candidates = frame.lines.where((l) {
    if (l.confidence < minConfidence) return false;
    final center = (l.top + l.bottom) / 2;
    return center >= regionTop && center <= regionBottom;
  }).toList();
  if (candidates.isEmpty) return null;
  candidates.sort((a, b) => a.top.compareTo(b.top));
  final t = normalizeOcrText(candidates.first.text);
  return t.isEmpty ? null : t;
}

/// 把逐帧提取的 [timeMs, text] 合并成字幕段落。
///
/// - 相邻文本相似（默认 ≥0.8）视为同一句，首帧时间为 start，末帧时间 + 帧间隔为 end
/// - 组内有效帧数 < [minStableFrames]（默认 2）判为闪烁，丢弃
/// - 文本过短（默认 <3 字符）判为淡入淡出的半句，丢弃
/// - 句内文本取出现次数最多的版本（平局取首帧），不改写原文内容
List<SubtitleCue> mergeTextSamples(
  List<({int timeMs, String text})> samples, {
  double sameThreshold = 0.8,
  int minStableFrames = 2,
  int minTextLength = 3,
  int frameIntervalMs = 1000,
}) {
  if (samples.isEmpty) return const [];

  // 按相邻相似度分组（与组内代表文本比较）。
  final groups = <List<({int timeMs, String text})>>[];
  for (final s in samples) {
    final txt = normalizeOcrText(s.text);
    if (txt.length < minTextLength) continue; // 半句/噪声先丢
    final sample = (timeMs: s.timeMs, text: txt);
    if (groups.isEmpty) {
      groups.add([sample]);
      continue;
    }
    final g = groups.last;
    final rep = g.first.text;
    if (textSimilarity(rep, txt) >= sameThreshold) {
      g.add(sample);
    } else {
      groups.add([sample]);
    }
  }

  final out = <SubtitleCue>[];
  for (final g in groups) {
    if (g.length < minStableFrames) continue;
    // 众数文本，平局取首帧。
    final counts = <String, int>{};
    for (final s in g) {
      counts[s.text] = (counts[s.text] ?? 0) + 1;
    }
    var best = g.first.text;
    var bestN = 0;
    for (final s in g) {
      final n = counts[s.text]!;
      if (n > bestN) {
        bestN = n;
        best = s.text;
      }
    }
    final start = Duration(milliseconds: g.first.timeMs);
    final end = Duration(milliseconds: g.last.timeMs + frameIntervalMs);
    out.add(SubtitleCue(start, end, best));
  }
  return out;
}
