/// 在线整篇解析的请求参数与回填口径（纯函数，不碰 IO/UI）。
/// 起因：整篇要生成长 JSON 数组，固定 45 秒超时 + 无输出上限会把结果截成半截，
/// 而 `parseWholeAnalysis` 只会静默少回填。这里把「放宽多少」「提示什么」收口到一处。
library;

/// 超时随句数放宽：单句仍 45 秒，30 句约 135 秒，上限 180 秒。
int wholeTimeoutSeconds(int lineCount) =>
    (45 + lineCount * 3).clamp(45, 180);

/// 输出上限随句数增长：每句按约 260 token 估，下限 2048、上限 16384。
int wholeMaxTokens(int lineCount) =>
    (lineCount * 260).clamp(2048, 16384);

/// 回填完整性提示：不足全篇时如实说，不静默；全篇回填返回 null。
String? completionHint(int filled, int total) {
  if (total <= 0 || filled >= total) return null;
  return '只解析到 $filled/$total 句，未覆盖的句子可再跑一次';
}

/// 一条已落库的译文：带保存时的英文原句，防止换字幕后按行号静默错配。
class SavedTranslation {
  final String sourceText;
  final String translation;
  const SavedTranslation(this.sourceText, this.translation);
}

/// 把已落库的 AI 译文叠加回内存字幕。
/// 口径：**只补 SRT 原本没有中文的行**，双语 SRT 自带译文是原始素材，不被 AI 译文覆盖；
/// 保存时的英文原句与当前句不一致（换过字幕）则跳过，绝不张冠李戴；
/// 越界行号、空译文、existing/texts 长度之外的行一律跳过。
Map<int, String> planTranslationOverlay({
  required int lineCount,
  required List<String?> existing,
  required List<String> texts,
  required Map<int, SavedTranslation> saved,
}) {
  final out = <int, String>{};
  for (final e in saved.entries) {
    final i = e.key;
    final t = e.value.translation.trim();
    if (t.isEmpty || i < 0 || i >= lineCount) continue;
    if (i >= existing.length || i >= texts.length) continue;
    final cur = existing[i];
    if (cur != null && cur.trim().isNotEmpty) continue;
    final srcText = e.value.sourceText;
    if (srcText.isNotEmpty && srcText != texts[i]) continue;
    out[i] = t;
  }
  return out;
}

/// 句解指纹判定（口径 A，大哥 2026-12-18 拍板）：**空指纹＝信任旧行为**。
/// 升级前已存的行、旧备份恢复的行都没有 `source_text`，一律放行不丢已有句解；
/// 只有「保存时的英文原句」与「当前字幕该行英文」都非空且不相等时才判为串句。
/// 与 `planTranslationOverlay` 的 `srcText.isNotEmpty && srcText != texts[i]` 同源，
/// 三个读入口（getAnalysis / listAnalyses / listAnalysisSources）共用这一处判定，
/// 不许在 UI 层另写一套，否则端侧覆盖护栏会放行过期来源。
bool analysisSourceMatches(String stored, String current) {
  if (stored.isEmpty || current.isEmpty) return true;
  return stored == current;
}

/// 端侧译文覆盖保护：端侧翻译只作备用兜底，已有译文的行一律不覆盖。
/// [existing] 是内存字幕当前的中文（含双语 SRT 自带中文、已落库叠加的在线/导入译文），
/// 端侧结果只补空白行；空输出与越界行不进计划。
Map<int, String> planOnDeviceTranslations({
  required List<String> translated,
  required List<String?> existing,
}) {
  final out = <int, String>{};
  final n = translated.length < existing.length ? translated.length : existing.length;
  for (var i = 0; i < n; i++) {
    final t = translated[i].trim();
    if (t.isEmpty) continue;
    final cur = existing[i];
    if (cur != null && cur.trim().isNotEmpty) continue;
    out[i] = t;
  }
  return out;
}
