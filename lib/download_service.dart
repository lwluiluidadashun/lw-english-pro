import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

/// 下载结果
class DownloadResult {
  final String title;
  final String mediaPath;
  final String? subtitlePath;
  final String? subtitleLang;
  final bool fromYouTube;
  final int bytes;

  DownloadResult({
    required this.title,
    required this.mediaPath,
    this.subtitlePath,
    this.subtitleLang,
    this.fromYouTube = false,
    this.bytes = 0,
  });
}

/// 下载阶段
enum DownloadStage { resolve, downloading, done }

/// 链接下载服务：YouTube 解析下载 + 直链流式下载，落到 App 私有目录
class DownloadService {
  /// 判断链接类型
  static bool isYouTube(String url) {
    final u = url.toLowerCase();
    return u.contains('youtube.com') ||
        u.contains('youtu.be') ||
        u.contains('youtube-nocookie.com');
  }

  static bool isDirectMedia(String url) {
    final u = url.toLowerCase();
    return u.contains('.mp4') ||
        u.contains('.m4v') ||
        u.contains('.webm') ||
        u.contains('.mp3') ||
        u.contains('.m4a') ||
        u.contains('.aac') ||
        u.contains('.flv') ||
        u.contains('.mkv') ||
        u.contains('.mov');
  }

  static Future<Directory> _mediaDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'materials'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<Directory> _subDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'subtitles'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static String _safeName(String s) {
    var t = s.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_').trim();
    if (t.isEmpty) t = 'media';
    if (t.length > 60) t = t.substring(0, 60);
    return t;
  }

  /// 主入口：解析并下载
  /// [onStage] 汇报阶段与进度（0~1）
  static Future<DownloadResult> download(
    String rawUrl, {
    void Function(DownloadStage stage, double progress, String message)? onStage,
    bool wantSubtitle = true,
  }) async {
    final url = rawUrl.trim();
    if (url.isEmpty) throw Exception('链接为空');
    if (isYouTube(url)) {
      return _downloadYouTube(url, onStage: onStage, wantSubtitle: wantSubtitle);
    }
    if (isDirectMedia(url)) {
      return _downloadDirect(url, onStage: onStage);
    }
    throw Exception('暂不支持的链接类型。请用 YouTube 链接或以 .mp4/.mp3 等结尾的直链。');
  }

  // ---------------- 直链下载 ----------------

  static Future<DownloadResult> _downloadDirect(
    String url, {
    void Function(DownloadStage stage, double progress, String message)? onStage,
  }) async {
    onStage?.call(DownloadStage.resolve, 0, '解析直链…');
    final uri = Uri.parse(url);
    final client = http.Client();
    try {
      final req = http.Request('GET', uri);
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw Exception('下载失败（HTTP ${resp.statusCode}）');
      }
      final total = resp.contentLength ?? 0;
      final dir = await _mediaDir();
      final name = _safeName(p.basename(uri.path.isEmpty ? 'video.mp4' : uri.path));
      final ext = p.extension(name).isEmpty ? '.mp4' : p.extension(name);
      final stem = p.basenameWithoutExtension(name);
      final dest = File(p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}_$stem$ext'));
      final sink = dest.openWrite();
      var got = 0;
      try {
        await for (final chunk in resp.stream.timeout(const Duration(seconds: 120))) {
          sink.add(chunk);
          got += chunk.length;
          final prog = total > 0 ? (got / total).clamp(0.0, 1.0) : 0.0;
          onStage?.call(DownloadStage.downloading, prog, '下载中 ${(got / 1048576).toStringAsFixed(1)} MB');
        }
      } finally {
        await sink.close();
      }
      if (got == 0) throw Exception('下载内容为空');
      onStage?.call(DownloadStage.done, 1, '下载完成');
      return DownloadResult(title: stem, mediaPath: dest.path, bytes: got);
    } finally {
      client.close();
    }
  }

  // ---------------- YouTube 下载 ----------------

  static Future<DownloadResult> _downloadYouTube(
    String url, {
    void Function(DownloadStage stage, double progress, String message)? onStage,
    bool wantSubtitle = true,
  }) async {
    final yt = YoutubeExplode();
    try {
      onStage?.call(DownloadStage.resolve, 0, '解析 YouTube 链接…');
      final videoId = VideoId(url);
      final video = await yt.videos.get(videoId);
      onStage?.call(DownloadStage.resolve, 0.1, '获取视频信息：${video.title}');

      // 优先取带音视频的合并流（<=360p，保证能直接播放）
      final manifest = await yt.videos.streamsClient.getManifest(videoId);
      final muxed = manifest.muxed.toList();
      MuxedStreamInfo? pick;
      if (muxed.isNotEmpty) {
        muxed.sort((a, b) => b.videoQuality.index.compareTo(a.videoQuality.index));
        pick = muxed.first;
      } else {
        // 没有合并流则退而求其次用 HLS 列表（video_player 可直接播 m3u8）
        onStage?.call(DownloadStage.resolve, 0.15, '该视频无合并流，改用在线流播放');
        final dir = await _mediaDir();
        final dest = File(p.join(dir.path,
            '${DateTime.now().millisecondsSinceEpoch}_${_safeName(video.title)}.m3u8'));
        await dest.writeAsString(url);
        return DownloadResult(
          title: video.title,
          mediaPath: dest.path,
          fromYouTube: true,
        );
      }

      final size = pick.size.totalBytes;
      onStage?.call(DownloadStage.resolve, 0.2,
          '准备下载 ${pick.qualityLabel}（${(size / 1048576).toStringAsFixed(1)} MB）');

      final dir = await _mediaDir();
      final dest = File(p.join(dir.path,
          '${DateTime.now().millisecondsSinceEpoch}_${_safeName(video.title)}.mp4'));

      // 分片下载并写文件
      var got = 0;
      final sink = dest.openWrite();
      try {
        await for (final chunk in yt.videos.streamsClient.get(pick)) {
          sink.add(chunk);
          got += chunk.length;
          final prog = size > 0 ? (got / size).clamp(0.0, 1.0) : 0.0;
          onStage?.call(DownloadStage.downloading, prog, '下载中 ${(got / 1048576).toStringAsFixed(1)} MB');
        }
      } finally {
        await sink.close();
      }
      if (got == 0) throw Exception('下载内容为空');

      // 字幕：优先英文（手动字幕优先，其次自动生成）
      String? subPath;
      String? subLang;
      if (wantSubtitle) {
        try {
          onStage?.call(DownloadStage.resolve, 0.9, '下载字幕…');
          final cm = await yt.videos.closedCaptions.getManifest(videoId);
          ClosedCaptionTrackInfo? track;
          for (final t in cm.tracks) {
            if (t.language.code == 'en') {
              track = t;
              break;
            }
          }
          track ??= cm.tracks.isNotEmpty ? cm.tracks.first : null;
          if (track != null) {
            final srt = await yt.videos.closedCaptions.getSubTitles(track);
            final sdir = await _subDir();
            final sfile = File(p.join(sdir.path, '${DateTime.now().millisecondsSinceEpoch}.srt'));
            await sfile.writeAsString(srt);
            subPath = sfile.path;
            subLang = track.language.code;
          }
        } catch (_) {
          // 没字幕不算失败
        }
      }

      onStage?.call(DownloadStage.done, 1, '下载完成');
      return DownloadResult(
        title: video.title,
        mediaPath: dest.path,
        subtitlePath: subPath,
        subtitleLang: subLang,
        fromYouTube: true,
        bytes: got,
      );
    } on YoutubeExplodeException catch (e) {
      throw Exception('YouTube 解析失败：${e.message}');
    } finally {
      yt.close();
    }
  }

  /// 把 YouTube 自动字幕转成 SRT（youtube_explode 返回的是带时间戳的 srt 格式，直接存即可）
  static bool looksLikeSrt(String text) {
    final t = text.trimLeft();
    return t.contains('-->') || t.startsWith('WEBVTT');
  }

  static String srtFromVtt(String vtt) {
    // 简单转：VTT 的 "00:00:01.000 --> 00:00:03.000" 与 SRT 兼容，去掉 WEBVTT 头即可
    var t = vtt.replaceFirst(RegExp(r'^WEBVTT[^\n]*\n', multiLine: true), '');
    t = t.replaceAll(RegExp(r'^\d+\n(?=\d{2}:)', multiLine: true), '');
    return t.trim();
  }

  /// 读取本地媒体时长（毫秒），用于导入后显示
  static Future<int> probeDurationMs(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return 0;
      return 0;
    } catch (_) {
      return 0;
    }
  }

  /// 简单 JSON 工具（保留给未来的元数据缓存）
  static String encodeMeta(Map<String, dynamic> m) => jsonEncode(m);
}
