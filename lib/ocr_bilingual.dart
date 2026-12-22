/// 双语硬字幕 OCR 的纯函数层：双框默认位置、命中判定、双语时间配对、双行 SRT。
/// 只做计算，不碰 IO / ML Kit / UI，便于单测。
///
/// 产物是「英文行 + 中文行」的双行 SRT；srt.dart 的 parseSubtitles 会把
/// CJK 行自动拆成 translation，播放器零改动即可显示中文译文。
library;

import 'auto_subtitle.dart' show SubtitleCue, srtTime;
import 'ocr_logic.dart' show OcrHandle, OcrPoint, OcrRegion, ocrHitHandle;

/// 字幕语种：英文框 / 中文框。
enum OcrLang {
  english,
  chinese;

  /// ML Kit 识别脚本名（供服务层映射 TextRecognitionScript）。
  String get scriptName => switch (this) {
        OcrLang.english => 'latin',
        OcrLang.chinese => 'chinese',
      };
}

/// 双框区域。
class BilingualRegions {
  final OcrRegion english;
  final OcrRegion chinese;

  const BilingualRegions({required this.english, required this.chinese});
}

/// 默认双框：英文在上、中文在下，略留出画面边距。
BilingualRegions defaultBilingualRegions() {
  return const BilingualRegions(
    english: OcrRegion(x: 0.05, y: 0.70, width: 0.90, height: 0.13),
    chinese: OcrRegion(x: 0.05, y: 0.84, width: 0.90, height: 0.13),
  );
}

/// 命中测试：返回触点所在的框；框外返回 null。
/// 两框重叠时优先返回 [active] 指定的框。
OcrLang? hitBilingualRegion(
  OcrPoint p,
  BilingualRegions r, {
  OcrLang? active,
}) {
  final inEn = ocrHitHandle(p, r.english) != OcrHandle.outside;
  final inZh = ocrHitHandle(p, r.chinese) != OcrHandle.outside;
  if (inEn && inZh && active != null) return active;
  if (inEn) return OcrLang.english;
  if (inZh) return OcrLang.chinese;
  return null;
}

/// 一对双语字幕：英文句 + 可选中文句。
typedef BilingualPair = ({SubtitleCue en, SubtitleCue? zh});

int _midMs(SubtitleCue c) =>
    (c.start.inMilliseconds + c.end.inMilliseconds) ~/ 2;

/// 按时间就近把英文句与中文句配对。中文句不重复使用；超出容差的英文句
/// zh 为 null（保留英文，不丢句）。
List<BilingualPair> pairBilingualCues(
  List<SubtitleCue> en,
  List<SubtitleCue> zh, {
  int toleranceMs = 1500,
}) {
  final used = <int>{};
  final out = <BilingualPair>[];
  for (final e in en) {
    final em = _midMs(e);
    var bestIdx = -1;
    var bestDist = 1 << 62;
    for (var i = 0; i < zh.length; i++) {
      if (used.contains(i)) continue;
      final d = (_midMs(zh[i]) - em).abs();
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    if (bestIdx >= 0 && bestDist <= toleranceMs) {
      used.add(bestIdx);
      out.add((en: e, zh: zh[bestIdx]));
    } else {
      out.add((en: e, zh: null));
    }
  }
  return out;
}

/// 双语配对 → 双行 SRT。有中文则写两行（英文在上、中文在下），否则单行。
/// 时间与序号均取英文句。
String bilingualCuesToSrt(List<BilingualPair> pairs) {
  if (pairs.isEmpty) return '';
  final buf = StringBuffer();
  for (var i = 0; i < pairs.length; i++) {
    final p = pairs[i];
    buf.writeln(i + 1);
    buf.writeln('${srtTime(p.en.start)} --> ${srtTime(p.en.end)}');
    buf.writeln(p.en.text);
    if (p.zh != null) buf.writeln(p.zh!.text);
    if (i != pairs.length - 1) buf.writeln();
  }
  return buf.toString().trimRight();
}
