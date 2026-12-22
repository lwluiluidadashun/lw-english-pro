import 'models.dart';

/// 解析 SRT / VTT 文本为字幕列表。容错：BOM、CRLF、无序号、VTT 设置、HTML 标签。
List<SubtitleLine> parseSubtitles(String raw) {
  var s = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (s.startsWith('\uFEFF')) s = s.substring(1);
  final blocks = s.split(RegExp(r'\n{2,}'));
  final out = <SubtitleLine>[];
  final timeRe = RegExp(
      r'(\d{1,2}:)?(\d{1,2}):(\d{1,2})[.,](\d{1,3})\s*-->\s*(\d{1,2}:)?(\d{1,2}):(\d{1,2})[.,](\d{1,3})');
  for (final b in blocks) {
    final lines = b.split('\n').where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) continue;
    int ti = -1;
    RegExpMatch? m;
    for (var i = 0; i < lines.length && i < 4; i++) {
      m = timeRe.firstMatch(lines[i]);
      if (m != null) {
        ti = i;
        break;
      }
    }
    if (m == null || ti < 0) continue;
    Duration parse(int hIdx, int mIdx, int sIdx, int msIdx) {
      final h = m!.group(hIdx) == null ? 0 : int.parse(m.group(hIdx)!.replaceAll(':', ''));
      final mi = int.parse(m.group(mIdx)!);
      final se = int.parse(m.group(sIdx)!);
      var frac = m.group(msIdx)!;
      if (frac.length == 1) frac = '${frac}00';
      if (frac.length == 2) frac = '${frac}0';
      return Duration(hours: h, minutes: mi, seconds: se, milliseconds: int.parse(frac));
    }

    final start = parse(1, 2, 3, 4);
    final end = parse(5, 6, 7, 8);
    var rawLines = lines.sublist(ti + 1)
        .map((l) => l.replaceAll(RegExp(r'<[^>]+>'), '')
                      .replaceAll(RegExp(r'\{\\[^}]+\}'), '')
                      .replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (rawLines.isEmpty) continue;

    // 双语字幕：块内 ≥2 行，且从第二行起出现 CJK 时拆成原文 + 译文。
    // 只在「前一行非 CJK、后一行含 CJK」时拆，避免把两行英文误当双语。
    String? translation;
    var textLines = <String>[];
    var transLines = <String>[];
    final cjk = RegExp(r'[\u4e00-\u9fff]');
    var splitAt = -1;
    for (var i = 1; i < rawLines.length; i++) {
      if (!cjk.hasMatch(rawLines[i - 1]) && cjk.hasMatch(rawLines[i])) {
        splitAt = i;
        break;
      }
    }
    if (splitAt > 0) {
      textLines = rawLines.sublist(0, splitAt);
      transLines = rawLines.sublist(splitAt);
      translation = transLines.join(' ');
    } else {
      textLines = rawLines;
    }
    final text = textLines.join(' ').trim();
    if (text.isEmpty) continue;
    out.add(SubtitleLine(
      index: out.length,
      start: start,
      end: end,
      text: text,
      translation: translation,
    ));
  }
  return out;
}

/// 把一行英文字幕切成可点击的 token（单词 / 空格 / 标点）
List<String> tokenizeLine(String line) {
  final re = RegExp(r"[A-Za-z][A-Za-z'\-]*|[^A-Za-z]+");
  return re.allMatches(line).map((m) => m.group(0)!).toList();
}

/// 是否是可查词的 token
bool isWordToken(String t) => RegExp(r"^[A-Za-z][A-Za-z'\-]*$").hasMatch(t);
