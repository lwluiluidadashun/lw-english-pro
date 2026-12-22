/// 资料库视频封面：抽帧命令与缓存路径的纯函数层。
library;

/// ffmpeg 抽一帧为 jpg。-ss 放在 -i 前做快速定位，避免从头解码。
String thumbnailCommand(String inputPath, String outputPath, int timeMs) {
  final sec = (timeMs / 1000).toStringAsFixed(3);
  return '-y -ss $sec -i "$inputPath" -frames:v 1 -q:v 5 "$outputPath"';
}

/// 取帧时间点：时长取 10% 处避开片头黑屏；未知/极短时取第 1 秒。
int thumbTimeMs(int durationMs) {
  if (durationMs <= 0) return 1000;
  var t = durationMs ~/ 10;
  if (t < 1000) t = 1000;
  if (t >= durationMs) t = durationMs ~/ 2;
  return t < 0 ? 0 : t;
}

/// 缩略图缓存路径：约定为文档目录下 `thumbs/id.jpg`，不新增数据库列。
String thumbnailPathFor(String docsPath, int materialId) =>
    '$docsPath/thumbs/$materialId.jpg';

/// 是否需要在「进资料库」时补抽封面。
///
/// 封面原本只在新增入口（导入 / 链接下载）生成，覆盖安装前已存在的
/// 老视频永远拿不到封面。这里把「哪类条目该补」收成一处判定：
/// 只补有 id 的本地视频，已有缓存或正在抽取中的一律跳过，避免重复起 ffmpeg。
bool needsThumbBackfill({
  required String kind,
  required int? id,
  required bool hasCached,
  required bool pending,
}) {
  if (kind != 'video') return false;
  if (id == null) return false;
  if (hasCached) return false;
  return !pending;
}
