/// 全篇解析「粘贴导入」的入口归一化。
/// 只判断「用户有没有真的粘了东西」并去首尾空白，不碰内容本体：
/// 行号分配仍由 `parseWholeAnalysis` 一处负责，避免两处口径分家。
library;

/// 返回可交给解析器的原文；空白内容返回 null（面板不关闭并提示）。
String? normalizePastedWhole(String text) {
  final t = text.trim();
  return t.isEmpty ? null : t;
}
