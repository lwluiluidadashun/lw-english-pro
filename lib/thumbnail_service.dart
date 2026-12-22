import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'thumbnail.dart';

/// 资料库视频封面：用已有的 ffmpeg min 包抽一帧，缓存到 App 文档目录。
/// 全程静默失败（音频、网络流、无解码器、抽帧失败都不影响主流程）。
class ThumbnailService {
  static Future<String> _cacheDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'thumbs'));
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir.path;
  }

  /// 已缓存的封面路径；没有或过小返回 null。
  static Future<String?> cachedPath(int materialId) async {
    final docs = await getApplicationDocumentsDirectory();
    final f = File(thumbnailPathFor(docs.path, materialId));
    if (!f.existsSync()) return null;
    try {
      return f.lengthSync() > 1000 ? f.path : null;
    } catch (_) {
      return null;
    }
  }

  /// 抽一帧并缓存；返回封面路径，失败返回 null。
  /// 只对本地存在的文件处理，m3u8 / 网络地址直接跳过。
  static Future<String?> ensureThumbnail(int materialId, String mediaPath) async {
    final existing = await cachedPath(materialId);
    if (existing != null) return existing;
    if (!File(mediaPath).existsSync()) return null;

    final cacheDir = await _cacheDir();
    final out = p.join(cacheDir, '$materialId.jpg');
    final tmp = '$out.part.jpg';
    try {
      final cmd = thumbnailCommand(mediaPath, tmp, thumbTimeMs(0));
      final session = await FFmpegKit.execute(cmd);
      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc)) return null;
      final f = File(tmp);
      if (!f.existsSync() || f.lengthSync() < 1000) return null;
      f.renameSync(out);
      return out;
    } catch (_) {
      try {
        File(tmp).deleteSync();
      } catch (_) {}
      return null;
    }
  }

  /// 删除材料时顺带清掉封面，避免留下垃圾文件。
  static Future<void> removeThumbnail(int materialId) async {
    final docs = await getApplicationDocumentsDirectory();
    try {
      File(thumbnailPathFor(docs.path, materialId)).deleteSync();
    } catch (_) {}
  }
}
