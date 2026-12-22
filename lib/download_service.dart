import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:http/http.dart' as http;
import 'package:engpro/ted_link.dart';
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

/// 链接下载服务
///
/// 支持：
/// 1. YouTube（含 youtu.be / Shorts）——视频 + 自动字幕
/// 2. 哔哩哔哩（bilibili.com / b23.tv 短链 / 直接粘贴 BV 号）——合并 mp4 + 字幕
/// 3. HLS 分片流（.m3u8，未加密）
/// 4. 直链（.mp4/.mp3/.webm/.m4a...，也支持无扩展名但返回音视频类型）
/// 5. 通用网页：自动从 og:video / twitter:player:stream / <video> / JSON-LD 中找视频
/// 6. TED 演讲页：官方 transcript 出 SRT + HLS 双路（视频/音轨）本地合并出有声 mp4
class DownloadService {
  static const String ua =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  static const Map<String, String> biliHeaders = {
    'User-Agent': ua,
    'Referer': 'https://www.bilibili.com/',
  };

  // ---------------- 链接识别 ----------------

  static bool isYouTube(String url) {
    final u = url.toLowerCase();
    return u.contains('youtube.com') ||
        u.contains('youtu.be') ||
        u.contains('youtube-nocookie.com');
  }

  static bool isBilibili(String url) {
    final u = url.toLowerCase();
    return u.contains('bilibili.com') ||
        u.contains('b23.tv') ||
        u.contains('bili2233.cn');
  }

  static bool isDouyin(String url) {
    final u = url.toLowerCase();
    return u.contains('douyin.com') || u.contains('iesdouyin.com');
  }

  /// 从「复制打开抖音，看看【...】 https://v.douyin.com/xxx/ g@o.Du ...」这类
  /// 分享整段文字里抠出第一个 http(s) 链接；纯网址原样返回。
  static String extractUrlFromText(String raw) {
    final text = raw.trim();
    final m = RegExp(r'https?://[^\s<>"\}\)\]]+').firstMatch(text);
    if (m == null) return text;
    var u = m.group(0)!;
    u = u.replaceFirst(RegExp(r'[，。！？；：、,;!?。\)】\}\]]+$'), '');
    return u;
  }

  static bool isHlsUrl(String url) {
    final u = url.toLowerCase();
    return u.contains('.m3u8');
  }

  static bool isDirectMedia(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    const exts = ['.mp4', '.m4v', '.webm', '.mp3', '.m4a', '.aac', '.flv', '.mkv', '.mov', '.ts', '.wav', '.ogg', '.opus'];
    return exts.any(path.endsWith);
  }

  /// 从 B 站链接中提取视频编号（BVxxxx 或 av123），纯函数
  static String? bilibiliIdFromUrl(String url) {
    final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(url);
    if (bv != null) return bv.group(0);
    final av = RegExp(r'bilibili\.com/video/av(\d+)', caseSensitive: false).firstMatch(url);
    if (av != null) return 'av${av.group(1)}';
    return null;
  }

  /// B站多 P：从 ?p=N 取分 P 序号，越界回退第一集。
  static int biliPageNumber(String url) {
    final m = RegExp(r'[?&]p=(\d+)').firstMatch(url);
    if (m == null) return 1;
    final n = int.tryParse(m.group(1)!) ?? 1;
    return n < 1 ? 1 : n;
  }

  /// 依据页面 pages 列表与链接 ?p= 选出真实 cid（纯函数）。
  static int? biliPageCid(List<dynamic> pages, String url) {
    if (pages.isEmpty) return null;
    final wanted = biliPageNumber(url);
    for (final raw in pages) {
      final page = (raw as Map).cast<String, dynamic>();
      final pageNum = (page['page'] as num?)?.toInt() ?? 0;
      if (pageNum == wanted) return (page['cid'] as num?)?.toInt();
    }
    final first = (pages.first as Map).cast<String, dynamic>();
    return (first['cid'] as num?)?.toInt();
  }

  /// 匿名可取的 B 站字幕列表接口：dm/view 带同构 subtitle 块且不受登录门控。
  static Uri biliDmViewUri(int aid, int cid) => Uri.https('api.bilibili.com', '/x/v2/dm/view', {
        'aid': '$aid',
        'oid': '$cid',
        'type': '1',
      });

  /// 从字幕轨列表里挑最合适的一条：英文人工 > 英文AI > 中文人工 > 中文AI > 其他。
  /// 过滤掉 subtitle_url 为空的轨道；全无效返回 null。
  static Map<String, dynamic>? pickBiliSubtitle(List<dynamic> subs) {
    int score(Map s) {
      final lan = (s['lan'] ?? '').toString().toLowerCase();
      final isManual = ((s['ai_status'] as num?)?.toInt() ?? 0) == 0 ? 1 : 0;
      var base = 0;
      if (lan.startsWith('en')) {
        base = 40;
      } else if (lan.startsWith('ai-en')) {
        base = 35;
      } else if (lan.startsWith('zh') || lan.startsWith('ai-zh')) {
        base = 20;
      }
      return base + isManual;
    }

    final valid = subs.whereType<Map>().where((s) {
      final url = (s['subtitle_url'] ?? '').toString();
      return url.isNotEmpty;
    }).toList();
    if (valid.isEmpty) return null;
    valid.sort((a, b) => score(b).compareTo(score(a)));
    return valid.first.cast<String, dynamic>();
  }

  /// probeDurationMs 目前只是占位：保留显式标记，避免界面误以为拿到了时长。
  static bool probeDurationIsStub() => true;

  /// 网页里的候选视频地址提取（纯函数，便于测试）
  /// 返回 (url, title)，找不到返回 null
  static ({String url, String? title})? extractMediaFromHtml(String html, String pageUrl) {
    final cands = <({String url, int score, int order})>[];
    var order = 0;
    void add(String raw) {
      var u = decodeHtmlEntities(raw).trim();
      if (u.isEmpty) return;
      u = u.replaceAll(r'\/', '/');
      final low = u.toLowerCase();
      if (low.startsWith('data:') || low.startsWith('blob:') || low.startsWith('javascript:')) return;
      if (!low.startsWith('http') && !low.startsWith('//') && !low.startsWith('/')) return;
      String abs;
      try {
        abs = Uri.parse(pageUrl).resolve(u.startsWith('//') ? 'https:$u' : u).toString();
      } catch (_) {
        return;
      }
      final al = abs.toLowerCase();
      if (!al.startsWith('http')) return;
      if (al.endsWith('.jpg') || al.endsWith('.jpeg') || al.endsWith('.png') || al.endsWith('.gif') || al.endsWith('.webp') || al.endsWith('.svg')) return;
      var score = 1;
      if (al.contains('.mp4') || al.contains('.m4v')) {
        score = 5;
      } else if (al.contains('.m3u8')) {
        score = 4;
      } else if (al.contains('.webm') || al.contains('.mov') || al.contains('.mkv')) {
        score = 3;
      } else if (al.contains('.mp3') || al.contains('.m4a') || al.contains('.aac')) {
        score = 2;
      }
      cands.add((url: abs, score: score, order: order++));
    }

    // 1) meta 标签
    final metas = <String, String>{};
    for (final m in RegExp(r'<meta\b[^>]*>', caseSensitive: false).allMatches(html)) {
      final tag = m.group(0)!;
      final attrs = <String, String>{};
      for (final a in RegExp(r'([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|\x27([^\x27]*)\x27|([^\s>]+))').allMatches(tag)) {
        final k = a.group(1)!.toLowerCase();
        final v = a.group(2) ?? a.group(3) ?? a.group(4) ?? '';
        attrs.putIfAbsent(k, () => v);
      }
      final key = (attrs['property'] ?? attrs['name'] ?? attrs['itemprop'] ?? '').toLowerCase();
      final content = attrs['content'] ?? '';
      if (key.isNotEmpty && content.isNotEmpty) metas.putIfAbsent(key, () => content);
    }
    const metaKeys = [
      'og:video:secure_url',
      'og:video:url',
      'og:video',
      'twitter:player:stream',
      'og:audio:secure_url',
      'og:audio:url',
      'og:audio',
    ];
    for (final k in metaKeys) {
      final v = metas[k];
      if (v != null) add(v);
    }

    // 2) <video src> / <source src>
    for (final m in RegExp(r'<(?:video|source)\b[^>]*?\bsrc\s*=\s*(?:"([^"]+)"|\x27([^\x27]+)\x27)', caseSensitive: false).allMatches(html)) {
      add(m.group(1) ?? m.group(2) ?? '');
    }
    for (final m in RegExp(r'<(?:video|source)\b[^>]*?\bdata-src\s*=\s*(?:"([^"]+)"|\x27([^\x27]+)\x27)', caseSensitive: false).allMatches(html)) {
      add(m.group(1) ?? m.group(2) ?? '');
    }

    // 3) JSON-LD / 内嵌 JSON 里的 contentUrl 或明显是视频的 url
    for (final m in RegExp(r'"contentUrl"\s*:\s*"([^"]+)"').allMatches(html)) {
      // JSON 转义
      try {
        add(jsonDecode('"${m.group(1)}"').toString());
      } catch (_) {
        add(m.group(1)!);
      }
    }
    for (final m in RegExp(r'"(https?:[^"\s]+?\.(?:mp4|m3u8|webm)[^"\s]*)"').allMatches(html)) {
      add(m.group(1)!);
    }

    if (cands.isEmpty) return null;
    // 去重取最高分，同分按出现顺序
    final best = <String, ({String url, int score, int order})>{};
    for (final c in cands) {
      final old = best[c.url];
      if (old == null || c.score > old.score) best[c.url] = c;
    }
    final sorted = best.values.toList()..sort((a, b) => b.score != a.score ? b.score - a.score : a.order.compareTo(b.order));
    final title = _cleanTitle(metas['og:title'] ?? metas['twitter:title'] ?? _firstMatch(html, RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false)));
    return (url: sorted.first.url, title: title.isEmpty ? null : title);
  }

  static String? _firstMatch(String s, RegExp re) => re.firstMatch(s)?.group(1);

  static String _cleanTitle(String? raw) {
    if (raw == null) return '';
    var t = decodeHtmlEntities(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
    // 去掉常见站名后缀
    t = t.replaceFirst(RegExp(r'\s*[-|_·]\s*(YouTube|Bilibili|哔哩哔哩|Dailymotion|Vimeo|TED)\s*$', caseSensitive: false), '');
    if (t.length > 80) t = t.substring(0, 80);
    return t;
  }

  static String decodeHtmlEntities(String s) {
    return s
        .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
        .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)))
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ');
  }

  /// B 站字幕 JSON（{"body":[{"from":1.2,"to":2.5,"content":"..."}]}）转 SRT
  static String subtitleJsonToSrt(String jsonText) {
    final j = jsonDecode(jsonText);
    final list = (j is Map ? j['body'] : j) as List?;
    if (list == null || list.isEmpty) return '';
    final sb = StringBuffer();
    var idx = 1;
    for (final e in list) {
      if (e is! Map) continue;
      final from = (e['from'] as num?)?.toDouble() ?? 0;
      final to = (e['to'] as num?)?.toDouble() ?? 0;
      var text = (e['content'] ?? '').toString().replaceAll(RegExp(r'<[^>]+>'), '').trim();
      if (text.isEmpty) continue;
      sb.writeln(idx++);
      sb.writeln('${_srtTime(from)} --> ${_srtTime(to)}');
      sb.writeln(text);
      sb.writeln();
    }
    return sb.toString().trimRight() + (sb.isEmpty ? '' : '\n');
  }

  static String _srtTime(double seconds) {
    final ms = (seconds * 1000).round();
    final h = ms ~/ 3600000;
    final m = (ms % 3600000) ~/ 60000;
    final s = (ms % 60000) ~/ 1000;
    final r = ms % 1000;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(h)}:${two(m)}:${two(s)},${r.toString().padLeft(3, '0')}';
  }

  static String _biliQuality(dynamic q) {
    switch (q) {
      case 120:
        return '4K';
      case 116:
        return '1080P60';
      case 112:
        return '1080P+';
      case 80:
        return '1080P';
      case 74:
        return '720P60';
      case 64:
        return '720P';
      case 32:
        return '480P';
      case 16:
        return '360P';
      default:
        return '原画质';
    }
  }

  // ---------------- 目录工具 ----------------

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

  // ---------------- 主入口 ----------------

  /// 主入口：解析并下载
  /// [onStage] 汇报阶段与进度（0~1）
  static Future<DownloadResult> download(
    String rawUrl, {
    void Function(DownloadStage stage, double progress, String message)? onStage,
    bool wantSubtitle = true,
  }) async {
    var url = extractUrlFromText(rawUrl);
    if (url.isEmpty) throw Exception('链接为空');
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      // 允许直接贴 BV 号
      final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(url);
      if (bv != null) {
        url = 'https://www.bilibili.com/video/${bv.group(0)}';
      } else {
        throw Exception('请输入以 http(s):// 开头的完整链接（也可直接粘贴 B 站 BV 号）');
      }
    }
    if (isTedTalkUrl(url)) {
      return _downloadTed(url, onStage: onStage, wantSubtitle: wantSubtitle);
    }
    if (isYouTube(url)) {
      return _downloadYouTube(url, onStage: onStage, wantSubtitle: wantSubtitle);
    }
    if (isBilibili(url)) {
      return _downloadBilibili(url, onStage: onStage, wantSubtitle: wantSubtitle);
    }
    if (isDouyin(url)) {
      throw Exception('已识别抖音链接，但抖音对未登录请求有签名/访客会话校验，App 内直接下载不稳定。'
          '请用手机浏览器打开链接下载视频，再到资料库「导入本地视频」；字幕可另配 SRT。');
    }
    if (isHlsUrl(url)) {
      return _downloadHls(url, onStage: onStage);
    }
    if (isDirectMedia(url)) {
      return _downloadDirect(url, onStage: onStage);
    }

    // 通用网页：找页面里内嵌的视频
    onStage?.call(DownloadStage.resolve, 0.05, '解析网页中的视频地址…');
    final page = await _extractFromPage(url);
    if (page != null) {
      if (isHlsUrl(page.url)) {
        return await _downloadHls(page.url, title: page.title, referer: url, onStage: onStage);
      }
      return await _downloadDirect(page.url, title: page.title, referer: url, onStage: onStage);
    }

    // 没有扩展名也可能是直链：交给直链下载做内容类型探测
    return _downloadDirect(url, onStage: onStage, probe: true);
  }

  // ---------------- 直链下载 ----------------

  static Future<DownloadResult> _downloadDirect(
    String url, {
    String? title,
    String? referer,
    bool probe = false,
    void Function(DownloadStage stage, double progress, String message)? onStage,
  }) async {
    onStage?.call(DownloadStage.resolve, 0, probe ? '探测链接类型…' : '解析直链…');
    final uri = Uri.parse(url);
    final client = http.Client();
    try {
      final headers = <String, String>{
        'User-Agent': ua,
        if (referer != null) 'Referer': referer,
        'Accept': '*/*',
      };
      final req = http.Request('GET', uri)..headers.addAll(headers);
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      final ct = (resp.headers['content-type'] ?? '').toLowerCase();
      if (resp.statusCode != 200) {
        await resp.stream.drain<void>();
        if (probe) {
          throw Exception('没从这个链接里找到视频（HTTP ${resp.statusCode}）。支持 YouTube、B站、带内嵌视频的网页和 mp4/mp3/m3u8 直链。');
        }
        throw Exception('下载失败（HTTP ${resp.statusCode}）');
      }
      if (ct.contains('mpegurl')) {
        await resp.stream.drain<void>();
        return await _downloadHls(uri.toString(), title: title, referer: referer, onStage: onStage);
      }
      if (probe && (ct.startsWith('text/') || ct.contains('json') || ct.contains('xml'))) {
        await resp.stream.drain<void>();
        throw Exception('没从这个网页里找到可直接下载的视频。支持 YouTube、B站，以及手机浏览器能直接播放的 mp4/m3u8 视频页。');
      }

      final total = resp.contentLength ?? 0;
      final dir = await _mediaDir();
      String stem;
      String ext;
      if (title != null && title.trim().isNotEmpty) {
        stem = _safeName(title.trim());
        ext = _extFromMime(ct);
      } else {
        var base = uri.pathSegments.isEmpty ? 'video' : uri.pathSegments.last;
        try {
          base = Uri.decodeComponent(base);
        } catch (_) {}
        final safe = _safeName(base);
        ext = p.extension(safe);
        if (ext.isEmpty) ext = _extFromMime(ct);
        stem = p.basenameWithoutExtension(safe);
        if (stem.isEmpty) stem = 'media';
      }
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
      return DownloadResult(
        title: title?.trim().isNotEmpty == true ? title!.trim() : stem,
        mediaPath: dest.path,
        bytes: got,
      );
    } finally {
      client.close();
    }
  }

  static String _extFromMime(String ct) {
    if (ct.contains('video/mp4')) return '.mp4';
    if (ct.contains('video/webm')) return '.webm';
    if (ct.contains('video/quicktime')) return '.mov';
    if (ct.contains('video/x-flv')) return '.flv';
    if (ct.contains('audio/mpeg')) return '.mp3';
    if (ct.contains('audio/mp4') || ct.contains('audio/x-m4a')) return '.m4a';
    if (ct.contains('audio/aac')) return '.aac';
    if (ct.contains('audio/wav')) return '.wav';
    if (ct.contains('video/mp2t')) return '.ts';
    return '.mp4';
  }

  // ---------------- 通用网页抓取 ----------------

  static Future<({String url, String? title})?> _extractFromPage(String pageUrl) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(pageUrl))
        ..headers.addAll({
          'User-Agent': ua,
          'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.9,zh-CN;q=0.8',
        });
      final resp = await client.send(req).timeout(const Duration(seconds: 20));
      final ct = (resp.headers['content-type'] ?? '').toLowerCase();
      if (resp.statusCode >= 400 || (ct.isNotEmpty && !ct.contains('html') && !ct.contains('xml'))) {
        await resp.stream.drain<void>();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 20))) {
        bytes.addAll(chunk);
        if (bytes.length > 3 * 1024 * 1024) break;
      }
      final html = utf8.decode(bytes, allowMalformed: true);
      return extractMediaFromHtml(html, pageUrl);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  // ---------------- TED 演讲页（官方字幕 + 双路音视频） ----------------

  static Future<DownloadResult> _downloadTed(
    String url, {
    bool wantSubtitle = true,
    void Function(DownloadStage stage, double progress, String message)? onStage,
  }) async {
    onStage?.call(DownloadStage.resolve, 0.01, '解析 TED 演讲页…');
    final client = http.Client();
    String html;
    try {
      // 报告实测：完整 Chrome UA 会 403，裸 Mozilla/5.0 正常。
      final resp = await client.get(Uri.parse(url), headers: {
        'User-Agent': 'Mozilla/5.0',
        'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
      }).timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200) {
        throw Exception('TED 演讲页获取失败（HTTP ${resp.statusCode}）');
      }
      html = utf8.decode(resp.bodyBytes, allowMalformed: true);
    } finally {
      client.close();
    }

    final info = parseTedPageInfo(html);
    if (info == null) throw Exception('TED 页面里没有解析出视频地址；可改用手机浏览器下载后从资料库导入本地视频。');

    final r = await _downloadHls(
      info.hlsUrl,
      title: info.title,
      referer: url,
      pickAudio: true,
      onStage: (stage, prog, msg) => onStage?.call(stage, prog * 0.9, msg),
    );

    // 官方 transcript 是短 cue：只按报告 D-2 验收条数，不合并成完整句（那是另一条链）。
    String? subPath;
    if (wantSubtitle && info.transcript != null) {
      final srt = tedTranscriptToSrt(
        info.transcript!,
        fallbackEndMs: info.durationSec == null ? null : info.durationSec! * 1000,
      );
      if (srt.isNotEmpty) {
        final dir = await _mediaDir();
        final f = File(p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}_${_safeName(info.title)}.srt'));
        await f.writeAsString(srt, flush: true);
        subPath = f.path;
      }
    }

    onStage?.call(DownloadStage.done, 1, subPath == null ? '下载完成（无官方字幕）' : '下载完成（含官方字幕）');
    return DownloadResult(
      title: r.title,
      mediaPath: r.mediaPath,
      subtitlePath: subPath,
      subtitleLang: subPath == null ? null : 'en',
      bytes: r.bytes,
    );
  }

  // ---------------- HLS (.m3u8) ----------------

  static Future<DownloadResult> _downloadHls(
    String url, {
    String? title,
    String? referer,
    bool pickAudio = false,
    void Function(DownloadStage stage, double progress, String message)? onStage,
  }) async {
    final headers = <String, String>{
      'User-Agent': ua,
      if (referer != null) 'Referer': referer,
    };
    final client = http.Client();
    try {
      Future<String> getText(String u) async {
        final r = await client.get(Uri.parse(u), headers: headers).timeout(const Duration(seconds: 25));
        if (r.statusCode != 200) throw Exception('HLS 播放列表获取失败（HTTP ${r.statusCode}）');
        return utf8.decode(r.bodyBytes, allowMalformed: true);
      }

      onStage?.call(DownloadStage.resolve, 0.05, '解析 HLS 播放列表…');
      var playlistUrl = url;
      var text = await getText(playlistUrl);
      // 主列表 → 选码率最高的一组；TED 另取同组 AUDIO 音轨（独立播放列表）
      String? audioPlaylistUrl;
      if (text.contains('#EXT-X-STREAM-INF')) {
        final variant = selectHlsVideoVariant(text);
        if (variant == null) throw Exception('HLS 主播放列表为空');
        if (pickAudio) {
          final audioRel = selectHlsAudioUri(text, variant.audioGroup);
          if (audioRel == null) {
            throw Exception('HLS 主列表未找到音轨（AUDIO 组 ${variant.audioGroup ?? '无'}），无法产出有声素材');
          }
          audioPlaylistUrl = Uri.parse(playlistUrl).resolve(audioRel).toString();
        }
        playlistUrl = Uri.parse(playlistUrl).resolve(variant.uri).toString();
        text = await getText(playlistUrl);
      }
      if (RegExp(r'#EXT-X-KEY[^\n]*METHOD=(AES-128|SAMPLE-AES)', caseSensitive: false).hasMatch(text)) {
        throw Exception('该视频是加密的 HLS 流，暂不支持直接下载；请换用 mp4 直链，或下载到本地后再导入。');
      }
      if (text.contains('#EXT-X-MAP')) {
        throw Exception('该视频是 fMP4 分片的 HLS 流，暂不支持合并下载；请换用 mp4 直链。');
      }
      Future<List<String>> segsOf(String txt, String listUrl) async {
        final base = Uri.parse(listUrl);
        final out = <String>[];
        for (final raw in txt.split(RegExp(r'\r?\n'))) {
          final l = raw.trim();
          if (l.isEmpty || l.startsWith('#')) continue;
          out.add(base.resolve(l).toString());
        }
        return out;
      }

      Future<int> fetchSegs(List<String> segs, File dest, double from, double to, String label) async {
        if (segs.isEmpty) throw Exception('$label 播放列表里没有分片');
        final sink = dest.openWrite();
        var got = 0;
        try {
          for (var i = 0; i < segs.length; i++) {
            final req = http.Request('GET', Uri.parse(segs[i]))..headers.addAll(headers);
            final resp = await client.send(req).timeout(const Duration(seconds: 30));
            if (resp.statusCode != 200) {
              await resp.stream.drain<void>();
              throw Exception('$label 分片下载失败（HTTP ${resp.statusCode}）');
            }
            await for (final c in resp.stream.timeout(const Duration(seconds: 30))) {
              sink.add(c);
              got += c.length;
            }
            final prog = (from + (to - from) * (i + 1) / segs.length).clamp(0.0, 0.99);
            onStage?.call(DownloadStage.downloading, prog, '$label ${i + 1}/${segs.length}（${(got / 1048576).toStringAsFixed(1)} MB）');
          }
        } finally {
          await sink.close();
        }
        return got;
      }

      final dir = await _mediaDir();
      final name = _safeName(title ?? 'hls_video');
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final videoSegs = await segsOf(text, playlistUrl);
      final videoFile = File(p.join(dir.path, '${stamp}_${name}_v.ts'));
      final videoBytes = await fetchSegs(videoSegs, videoFile, 0, audioPlaylistUrl == null ? 0.95 : 0.55, '下载视频分片');
      if (videoBytes == 0) throw Exception('下载内容为空');

      var mediaPath = videoFile.path;
      var total = videoBytes;
      if (audioPlaylistUrl != null) {
        final audioText = await getText(audioPlaylistUrl);
        if (RegExp(r'#EXT-X-KEY[^\n]*METHOD=(AES-128|SAMPLE-AES)', caseSensitive: false).hasMatch(audioText)) {
          throw Exception('音轨是加密的 HLS 流，暂不支持合并');
        }
        if (audioText.contains('#EXT-X-MAP')) {
          throw Exception('音轨是 fMP4 分片的 HLS 流，暂不支持合并');
        }
        final audioSegs = await segsOf(audioText, audioPlaylistUrl);
        final audioFile = File(p.join(dir.path, '${stamp}_${name}_a.ts'));
        final audioBytes = await fetchSegs(audioSegs, audioFile, 0.55, 0.9, '下载音轨分片');
        if (audioBytes == 0) throw Exception('音轨下载为空');
        total += audioBytes;

        onStage?.call(DownloadStage.resolve, 0.92, '合并视频与音轨…');
        final merged = File(p.join(dir.path, '${stamp}_$name.mp4'));
        // 两路都先落到本地 .ts，ffmpeg 只吃本地文件——复用工程已验证的 FFmpegKit 调用形态，
        // 不依赖 min 版是否编译进 hls demuxer / https 协议（release 符号被 strip 无法坐实）。
        final cmd = '-y -i "${videoFile.path}" -i "${audioFile.path}" '
            '-map 0:v -map 1:a -c copy -bsf:a aac_adtstoasc "${merged.path}"';
        final session = await FFmpegKit.execute(cmd);
        final rc = await session.getReturnCode();
        if (!ReturnCode.isSuccess(rc)) {
          final log = await session.getLogsAsString();
          throw Exception('音视频合并失败：${log.isEmpty ? '未知错误' : log.substring(log.length > 300 ? log.length - 300 : 0)}');
        }
        mediaPath = merged.path;
        try { videoFile.deleteSync(); } catch (_) {}
        try { audioFile.deleteSync(); } catch (_) {}
      }
      onStage?.call(DownloadStage.done, 1, '下载完成');
      return DownloadResult(
        title: title?.trim().isNotEmpty == true ? title!.trim() : 'hls_video',
        mediaPath: mediaPath,
        bytes: total,
      );
    } finally {
      client.close();
    }
  }

  // ---------------- 哔哩哔哩 ----------------

  static Future<String> _expandShortUrl(String url) async {
    final client = http.Client();
    try {
      var cur = Uri.parse(url);
      for (var i = 0; i < 5; i++) {
        final req = http.Request('GET', cur)
          ..followRedirects = false
          ..headers.addAll({'User-Agent': ua});
        final resp = await client.send(req).timeout(const Duration(seconds: 15));
        await resp.stream.drain<void>();
        final loc = resp.headers['location'];
        if (resp.statusCode >= 300 && resp.statusCode < 400 && loc != null && loc.isNotEmpty) {
          cur = cur.resolve(loc);
        } else {
          break;
        }
      }
      return cur.toString();
    } finally {
      client.close();
    }
  }

  static Future<DownloadResult> _downloadBilibili(
    String rawUrl, {
    void Function(DownloadStage stage, double progress, String message)? onStage,
    bool wantSubtitle = true,
  }) async {
    var id = bilibiliIdFromUrl(rawUrl);
    if (id == null) {
      onStage?.call(DownloadStage.resolve, 0.02, '展开 B 站短链接…');
      final expanded = await _expandShortUrl(rawUrl);
      id = bilibiliIdFromUrl(expanded);
    }
    final vid = id;
    if (vid == null) throw Exception('没有识别出 B 站视频编号（BV 号或 av 号）');
    final isAv = vid.startsWith('av');
    final client = http.Client();
    try {
      onStage?.call(DownloadStage.resolve, 0.08, '获取 B 站视频信息…');
      final viewUri = Uri.https('api.bilibili.com', '/x/web-interface/view', {
        if (isAv) 'aid': vid.substring(2) else 'bvid': vid,
      });
      final viewResp = await client.get(viewUri, headers: biliHeaders).timeout(const Duration(seconds: 20));
      final view = jsonDecode(utf8.decode(viewResp.bodyBytes)) as Map<String, dynamic>;
      if (view['code'] != 0) {
        throw Exception('B 站解析失败：${view['message'] ?? '视频不存在或需要登录'}');
      }
      final data = (view['data'] as Map).cast<String, dynamic>();
      final title = _cleanTitle((data['title'] ?? 'bilibili').toString());
      final bvid = (data['bvid'] ?? '').toString();
      final aid = (data['aid'] as num?)?.toInt() ?? (isAv ? int.tryParse(vid.substring(2)) ?? 0 : 0);
      final pages = (data['pages'] as List?) ?? [];
      final cid = biliPageCid(pages, rawUrl) ?? (data['cid'] as num).toInt();

      onStage?.call(DownloadStage.resolve, 0.15, '获取播放地址：$title');

      Future<Map<String, dynamic>?> tryPlay(int qn, bool hq) async {
        final uri = Uri.https('api.bilibili.com', '/x/player/playurl', {
          if (bvid.isNotEmpty) 'bvid': bvid else 'aid': vid.substring(2),
          'cid': '$cid',
          'qn': '$qn',
          'fnval': '1',
          'fnver': '0',
          'platform': 'html5',
          'high_quality': hq ? '1' : '0',
          'otype': 'json',
        });
        try {
          final r = await client.get(uri, headers: biliHeaders).timeout(const Duration(seconds: 20));
          final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
          if (j['code'] != 0) return null;
          final d = j['data'];
          if (d is! Map) return null;
          final durl = d['durl'];
          if (durl is! List || durl.isEmpty) return null;
          return d.cast<String, dynamic>();
        } catch (_) {
          return null;
        }
      }

      final pdata = await tryPlay(64, true) ?? await tryPlay(16, false);
      if (pdata == null) {
        throw Exception('B 站没有返回可下载的视频流（可能需要登录 / 大会员 / 充电专属，或为直播）。');
      }
      final segs = (pdata['durl'] as List).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
      final totalSize = segs.fold<int>(0, (a, e) => a + ((e['size'] as num?)?.toInt() ?? 0));
      final qLabel = _biliQuality(pdata['quality']);
      onStage?.call(DownloadStage.resolve, 0.22,
          '准备下载 $qLabel${totalSize > 0 ? '（${(totalSize / 1048576).toStringAsFixed(1)} MB）' : ''}');

      final dir = await _mediaDir();
      final firstUrl = (segs.first['url'] ?? '').toString();
      final ext = (segs.length > 1 && firstUrl.contains('.flv')) ? '.flv' : '.mp4';
      final dest = File(p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}_${_safeName(title)}$ext'));
      final sink = dest.openWrite();
      var got = 0;
      try {
        for (final seg in segs) {
          final segUrl = (seg['url'] ?? '').toString();
          if (segUrl.isEmpty) continue;
          final req = http.Request('GET', Uri.parse(segUrl))..headers.addAll(biliHeaders);
          final resp = await client.send(req).timeout(const Duration(seconds: 30));
          if (resp.statusCode != 200) {
            await resp.stream.drain<void>();
            throw Exception('B 站视频下载失败（HTTP ${resp.statusCode}），可稍后重试');
          }
          await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
            sink.add(chunk);
            got += chunk.length;
            final base = totalSize > 0 ? got / totalSize : 0.0;
            onStage?.call(DownloadStage.downloading, (0.22 + 0.7 * base).clamp(0.0, 0.94),
                '下载中 ${(got / 1048576).toStringAsFixed(1)} MB');
          }
        }
      } finally {
        await sink.close();
      }
      if (got == 0) throw Exception('下载内容为空');

      // 字幕（B 站部分视频有 CC 字幕 / AI 字幕，未登录也可能拿到）
      String? subPath;
      String? subLang;
      if (wantSubtitle) {
        try {
          onStage?.call(DownloadStage.resolve, 0.96, '查找 B 站字幕…');
          final v2Uri = Uri.https('api.bilibili.com', '/x/player/v2', {
            if (bvid.isNotEmpty) 'bvid': bvid else 'aid': vid.substring(2),
            'cid': '$cid',
          });
          // 第一路：播放器接口（登录态会有轨道，匿名常为空）
          List<dynamic>? subs;
          try {
            final v2r = await client.get(v2Uri, headers: biliHeaders).timeout(const Duration(seconds: 15));
            final v2 = jsonDecode(utf8.decode(v2r.bodyBytes)) as Map<String, dynamic>;
            final subNode = (v2['data'] is Map) ? (v2['data'] as Map)['subtitle'] : null;
            subs = (subNode is Map ? subNode['subtitles'] : null) as List?;
          } catch (_) {}

          // 第二路：dm/view 匿名兜底——同构字幕块且不受登录门控（实测匿名可取 12 轨）
          if ((subs == null || subs.isEmpty) && aid > 0) {
            try {
              final dmr = await client.get(biliDmViewUri(aid, cid), headers: biliHeaders)
                  .timeout(const Duration(seconds: 15));
              final dm = jsonDecode(utf8.decode(dmr.bodyBytes)) as Map<String, dynamic>;
              final dmNode = (dm['data'] is Map) ? (dm['data'] as Map)['subtitle'] : null;
              final dmSubs = (dmNode is Map ? dmNode['subtitles'] : null) as List?;
              if (dmSubs != null && dmSubs.isNotEmpty) subs = dmSubs;
            } catch (_) {}
          }

          final pick = (subs != null && subs.isNotEmpty) ? pickBiliSubtitle(subs) : null;
          if (pick != null) {
            var subUrl = (pick['subtitle_url'] ?? '').toString();
            if (subUrl.startsWith('//')) subUrl = 'https:$subUrl';
            final sr = await client.get(Uri.parse(subUrl), headers: {'User-Agent': ua}).timeout(const Duration(seconds: 15));
            final srt = subtitleJsonToSrt(utf8.decode(sr.bodyBytes, allowMalformed: true));
            if (srt.trim().isNotEmpty) {
              final sdir = await _subDir();
              final sfile = File(p.join(sdir.path, '${DateTime.now().millisecondsSinceEpoch}.srt'));
              await sfile.writeAsString(srt);
              subPath = sfile.path;
              subLang = (pick['lan'] ?? '').toString();
            }
          }
        } catch (_) {
          // 没字幕不算失败
        }
      }

      onStage?.call(DownloadStage.done, 1, '下载完成');
      return DownloadResult(
        title: title,
        mediaPath: dest.path,
        subtitlePath: subPath,
        subtitleLang: subLang,
        bytes: got,
      );
    } on FormatException {
      throw Exception('B 站接口返回异常，请稍后再试');
    } finally {
      client.close();
    }
  }

  // ---------------- YouTube ----------------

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
      if (muxed.isEmpty) {
        throw Exception('该 YouTube 视频没有音视频合并流（可能是直播或受保护内容），无法直接下载。');
      }
      muxed.sort((a, b) => b.videoQuality.index.compareTo(a.videoQuality.index));
      final pick = muxed.first;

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
      throw Exception('YouTube 解析失败：${e.message}。若浏览器能看 YouTube 但这里不行，说明 App 没走外网通道——请用浏览器下载视频+字幕后从资料库本地导入。');
    } finally {
      yt.close();
    }
  }

  /// YouTube 自动字幕转成 SRT 的兼容判断（保留给外部调用）
  static bool looksLikeSrt(String text) {
    final t = text.trimLeft();
    return t.contains('-->') || t.startsWith('WEBVTT');
  }

  static String srtFromVtt(String vtt) {
    // VTT 的 "00:00:01.000 --> 00:00:03.000" 与 SRT 兼容，去掉 WEBVTT 头即可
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
}
