import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'tts_service.dart';

/// 实际使用的发音来源（供界面诚实标注）
enum PronounceSource { youdao, system }

/// 有道按词发音 URL：英音 type=1，美音 type=2（真人录音，两者音频不同）
///
/// 纯函数，便于单测。有道对含空格/音标的"词"处理差，先清成单个英文词。
String youdaoVoiceUrl(String word, TtsAccent accent) {
  final w = cleanPronounceWord(word);
  final type = accent == TtsAccent.uk ? 1 : 2;
  return 'https://dict.youdao.com/dictvoice?audio=${Uri.encodeComponent(w)}&type=$type';
}

/// 清理待发音词：去空白、去音标/括号、取第一个英文词、转小写。
/// 查词面板传入的多半是单个词，此处兜住 OCR/选词带进来的杂字符。
String cleanPronounceWord(String raw) {
  var w = raw.trim();
  // 去掉音标斜杠、方括号、圆括号，避免 "water /ˈwɔːtə/" 被整段送去发音
  w = w.replaceAll(RegExp(r'[/\\[\]()]'), ' ');
  final m = RegExp(r"[A-Za-z][A-Za-z'\u2019-]*").firstMatch(w);
  return (m?.group(0) ?? w).trim().toLowerCase();
}

/// 判断响应体是否真的像音频：不能只看 HTTP 200（老坑——有道 word= 参数被忽略也回 200）。
/// 认 content-type 含 audio/mpeg/mp3，或字节头是 ID3 / MPEG 帧同步。
bool looksLikeAudio(String? contentType, List<int> bytes) {
  final ct = (contentType ?? '').toLowerCase();
  if (ct.contains('audio') || ct.contains('mpeg') || ct.contains('mp3')) return true;
  if (bytes.length >= 3) {
    if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) return true; // ID3
    if (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0) return true; // MPEG frame sync
  }
  return false;
}

/// 在线真人发音服务：联网优先有道英/美双音源，失败回退系统 TTS。
class OnlineTts {
  static final AudioPlayer _player = AudioPlayer();

  /// 用真人音朗读；成功返回 PronounceSource.youdao，任何失败抛异常交由调用方降级。
  static Future<void> speak(String word, TtsAccent accent) async {
    final url = youdaoVoiceUrl(word, accent);
    final resp = await http.get(
      Uri.parse(url),
      headers: {
        'User-Agent': 'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
        'Referer': 'https://dict.youdao.com/',
      },
    ).timeout(const Duration(seconds: 8));

    // 校验内容而不是只看状态码：HTTP 200 也可能是空体或错误页
    if (resp.statusCode != 200 ||
        !looksLikeAudio(resp.headers['content-type'], resp.bodyBytes)) {
      throw Exception('有道发音返回了非音频内容（HTTP ${resp.statusCode}）');
    }

    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/engpro_pronounce_${accent.name}.mp3');
    await f.writeAsBytes(resp.bodyBytes);
    await _player.stop();
    await _player.setFilePath(f.path);
    await _player.play();
  }

  /// 统一发音入口：联网优先有道真人音，任何失败自动降级到系统 TTS。
  /// 返回实际使用的来源，供界面诚实标注（别把降级冒充真人音）。
  static Future<PronounceSource> pronounce(
    String word,
    TtsAccent accent, {
    bool useOnline = true,
  }) async {
    if (useOnline) {
      try {
        await speak(word, accent);
        return PronounceSource.youdao;
      } catch (_) {
        // 断网 / 非音频响应 / 播放失败 → 静默降级，用户照样能听到声音
      }
    }
    await TtsService.speakWith(word, accent);
    return PronounceSource.system;
  }

  /// 有道真人音是否可用（联网探测，供设置页/按钮提示用）
  static Future<bool> available() async {
    try {
      final resp = await http
          .get(Uri.parse(youdaoVoiceUrl('test', TtsAccent.us)))
          .timeout(const Duration(seconds: 6));
      return resp.statusCode == 200 &&
          looksLikeAudio(resp.headers['content-type'], resp.bodyBytes);
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }
}
