/// TED 链接导入的纯函数：链接识别 / 页面 __NEXT_DATA__ 解析 / 官方 cue→SRT /
/// HLS 主列表视频变体与音轨组选择。
///
/// 只做字符串→结构化数据的解析，不联网、不读写文件、不调 ffmpeg，便于内容断言。
/// 网络与合并放在 DownloadService，本文件不引入任何平台依赖。
library;

import 'dart:convert';

/// 只认 TED 演讲页（`ted.com/talks/<slug>`），不误伤主站与 hls.ted.com 直链。
bool isTedTalkUrl(String url) {
  final u = url.toLowerCase();
  if (!u.contains('ted.com/talks/')) return false;
  final tail = u.split('ted.com/talks/').last;
  return tail.isNotEmpty && tail != '/';
}

/// TED 演讲页里拿到的最小事实集。
class TedPageInfo {
  final String hlsUrl;
  final int? durationSec;
  final String title;
  final List<String> speakers;
  final Map<String, dynamic>? transcript;

  const TedPageInfo({
    required this.hlsUrl,
    this.durationSec,
    required this.title,
    this.speakers = const [],
    this.transcript,
  });
}

/// 从页面 HTML 里解析 `__NEXT_DATA__`，取视频地址、时长、标题、讲者与官方 transcript。
/// 缺任何一项都返回 null，绝不臆造地址。
TedPageInfo? parseTedPageInfo(String html) {
  final m = RegExp(
    r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>',
    dotAll: true,
  ).firstMatch(html);
  if (m == null) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(m.group(1)!);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final props = decoded['props'];
  if (props is! Map) return null;
  final pageProps = props['pageProps'];
  if (pageProps is! Map) return null;
  final vd = pageProps['videoData'];
  if (vd is! Map) return null;
  final hls = vd['hlsUrl'];
  if (hls is! String || hls.isEmpty) return null;

  final titleRaw = vd['title'];
  final title = titleRaw is String && titleRaw.trim().isNotEmpty ? titleRaw.trim() : 'ted_talk';
  final durRaw = vd['duration'];
  final durationSec = durRaw is num ? durRaw.toInt() : null;

  final speakers = <String>[];
  final sp = vd['speakers'];
  if (sp is Map) {
    final nodes = sp['nodes'];
    if (nodes is List) {
      for (final n in nodes) {
        if (n is Map && n['name'] is String && (n['name'] as String).trim().isNotEmpty) {
          speakers.add((n['name'] as String).trim());
        }
      }
    }
  }

  final tr = pageProps['transcriptData'];
  return TedPageInfo(
    hlsUrl: hls,
    durationSec: durationSec,
    title: title,
    speakers: speakers,
    transcript: tr is Map<String, dynamic> ? tr : null,
  );
}

String _srtTime(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final h = clamped ~/ 3600000;
  final m = (clamped ~/ 60000) % 60;
  final s = (clamped ~/ 1000) % 60;
  final milli = clamped % 1000;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(h)}:${two(m)}:${two(s)},${milli.toString().padLeft(3, '0')}';
}

/// TED 官方 transcript 的 cue 实测只有 `time`（起始毫秒）和 `text`，**没有结束时间**。
/// 结束时间取下一条 cue 的起始；末条用 [fallbackEndMs]（videoData.duration×1000）兜底，
/// 没有则给 3 秒最小显示窗。同 time 只留第一条，保证 end > start。
String tedTranscriptToSrt(Map<String, dynamic> td, {int? fallbackEndMs}) {
  final tr = td['translation'];
  if (tr is! Map) return '';
  final paras = tr['paragraphs'];
  if (paras is! List) return '';

  final raw = <({int time, String text, int idx})>[];
  var idx = 0;
  for (final p in paras) {
    if (p is! Map) continue;
    final cues = p['cues'];
    if (cues is! List) continue;
    for (final c in cues) {
      if (c is! Map) continue;
      final t = c['time'];
      final x = c['text'];
      if (t is! num || x is! String) continue;
      final text = x.trim();
      if (text.isEmpty) continue;
      raw.add((time: t.toInt(), text: text, idx: idx++));
    }
  }
  if (raw.isEmpty) return '';

  // 显式按输入序做次级排序，避免 List.sort 不稳定导致同 time 谁在前不确定。
  raw.sort((a, b) => a.time != b.time ? a.time.compareTo(b.time) : a.idx.compareTo(b.idx));
  final items = <({int time, String text})>[];
  for (final r in raw) {
    if (items.isNotEmpty && items.last.time == r.time) continue;
    items.add((time: r.time, text: r.text));
  }

  final buf = StringBuffer();
  for (var i = 0; i < items.length; i++) {
    final start = items[i].time;
    var end = i + 1 < items.length ? items[i + 1].time : (fallbackEndMs ?? start + 3000);
    if (end <= start) end = start + 1000;
    buf.writeln(i + 1);
    buf.writeln('${_srtTime(start)} --> ${_srtTime(end)}');
    buf.writeln(items[i].text);
    buf.writeln();
  }
  return buf.toString();
}

/// m3u8 属性行解析：`KEY=VALUE` / `KEY="VALUE"`，引号内逗号不切分。
Map<String, String> _m3u8Attrs(String line) {
  final out = <String, String>{};
  // 先剥掉 `#EXT-X-MEDIA:` / `#EXT-X-STREAM-INF:` 标签前缀，否则首个 key 会带 `#`。
  var body = line;
  final colon = body.indexOf(':');
  if (body.startsWith('#') && colon >= 0) body = body.substring(colon + 1);
  var i = 0;
  while (i < body.length) {
    while (i < body.length && (body[i] == ' ' || body[i] == ',')) {
      i++;
    }
    if (i >= body.length) {
      break;
    }
    final s = i;
    while (i < body.length && body[i] != '=' && body[i] != ',') {
      i++;
    }
    final key = body.substring(s, i).trim().toUpperCase();
    if (i >= body.length || body[i] != '=') {
      if (i < body.length) {
        i++;
      }
      continue;
    }
    i++;
    String val;
    if (i < body.length && body[i] == '"') {
      i++;
      final vs = i;
      while (i < body.length && body[i] != '"') {
        i++;
      }
      val = body.substring(vs, i);
      if (i < body.length) {
        i++;
      }
    } else {
      final vs = i;
      while (i < body.length && body[i] != ',') {
        i++;
      }
      val = body.substring(vs, i).trim();
    }
    if (key.isNotEmpty) out[key] = val;
  }
  return out;
}

/// 选中的视频变体：相对 URI + 它挂的 AUDIO 组名（可能为空）。
class HlsVariant {
  final String uri;
  final String? audioGroup;

  const HlsVariant({required this.uri, this.audioGroup});
}

/// 从 master 里取 BANDWIDTH 最大的视频变体；坏的 BANDWIDTH 记 0，不影响好变体。
HlsVariant? selectHlsVideoVariant(String master) {
  final lines = master.split(RegExp(r'\r?\n'));
  HlsVariant? best;
  var bestBw = -1;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i].trim();
    if (!l.startsWith('#EXT-X-STREAM-INF')) continue;
    final a = _m3u8Attrs(l);
    final bw = int.tryParse(a['BANDWIDTH'] ?? '') ?? 0;
    var j = i + 1;
    while (j < lines.length && (lines[j].trim().isEmpty || lines[j].trim().startsWith('#'))) {
      j++;
    }
    if (j >= lines.length) continue;
    final uri = lines[j].trim();
    if (uri.isEmpty) continue;
    if (bw > bestBw) {
      bestBw = bw;
      best = HlsVariant(uri: uri, audioGroup: a['AUDIO']);
    }
  }
  return best;
}

/// 在 master 的 `#EXT-X-MEDIA` 里选音轨：先按 GROUP-ID 匹配，优先 DEFAULT=YES，
/// 否则取第一条；TYPE 必须是 AUDIO（不把 SUBTITLES 当音轨）。URI 原样返回，调用方 resolve。
String? selectHlsAudioUri(String master, String? group) {
  final lines = master.split(RegExp(r'\r?\n'));
  String? first;
  for (final raw in lines) {
    final l = raw.trim();
    if (!l.startsWith('#EXT-X-MEDIA:')) continue;
    final a = _m3u8Attrs(l);
    if ((a['TYPE'] ?? '').toUpperCase() != 'AUDIO') continue;
    if (group != null && group.isNotEmpty && a['GROUP-ID'] != group) continue;
    final uri = a['URI'];
    if (uri == null || uri.isEmpty) continue;
    if ((a['DEFAULT'] ?? '').toUpperCase() == 'YES') return uri;
    first ??= uri;
  }
  return first;
}
