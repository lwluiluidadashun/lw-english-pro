import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'settings.dart';

/// 口音
enum TtsAccent { us, uk }

extension TtsAccentLabel on TtsAccent {
  String get label => this == TtsAccent.uk ? '英音' : '美音';
  String get flag => this == TtsAccent.uk ? '🇬🇧' : '🇺🇸';
  String get locale => this == TtsAccent.uk ? 'en-GB' : 'en-US';
}

/// 纯函数：从系统 TTS 已安装语音里挑指定口音（便于单测，不依赖插件）
///
/// Android 上 setLanguage("en-GB") 只改语言标记；如果系统只装了 en-US 语音，
/// 引擎会回退到同一个声音，英美听起来完全一样。必须 getVoices + setVoice
/// 明确选中 en-GB 语音才行。
Map<String, dynamic>? pickAccentVoice(List<dynamic> voices, TtsAccent accent) {
  final target = normalizeLocale(accent.locale);
  final candidates = <Map<String, dynamic>>[];
  for (final raw in voices) {
    if (raw is! Map) continue;
    final m = raw.map((k, v) => MapEntry(k.toString(), v));
    final locale = normalizeLocale((m['locale'] ?? '').toString());
    if (locale != target) continue;
    final name = (m['name'] ?? '').toString();
    if (name.isEmpty) continue;
    candidates.add(m);
  }
  if (candidates.isEmpty) return null;
  // 优先离线可发音质高的；网络语音也可以，但离线优先更符合本 App 定位
  int rank(Map<String, dynamic> m) {
    final net = m['network_required'] == true || m['networkRequired'] == true;
    final q = (m['quality'] ?? '').toString().toLowerCase();
    return (net ? 0 : 10) + (q.contains('high') ? 2 : q.contains('normal') ? 1 : 0);
  }

  candidates.sort((a, b) {
    final r = rank(b).compareTo(rank(a));
    return r != 0 ? r : (a['name'].toString()).compareTo(b['name'].toString());
  });
  return candidates.first;
}

String normalizeLocale(String s) => s.replaceAll('_', '-').toLowerCase().trim();

/// 发音服务：明确选择英美语音；缺语音包时如实提示，而不是假装切换成功
class TtsService {
  static final FlutterTts _tts = FlutterTts();
  static bool _init = false;
  static List<dynamic>? _voices;

  static Future<void> _ensure() async {
    if (_init) return;
    try {
      await _tts.setPitch(1.0);
      await _tts.awaitSpeakCompletion(false);
    } catch (_) {}
    _init = true;
  }

  /// 美音朗读（默认）
  static Future<void> speak(String text) => speakWith(text, TtsAccent.us);

  /// 系统已安装语音列表（只取一次，设置里改语音包后可 invalidateVoices 重取）
  static Future<List<dynamic>> voices() async {
    if (_voices != null) return _voices!;
    try {
      final v = await _tts.getVoices;
      _voices = v;
      return v;
    } catch (_) {
      return const [];
    }
  }

  static void invalidateVoices() => _voices = null;

  static Future<Map<String, dynamic>?> voiceFor(TtsAccent accent) async =>
      pickAccentVoice(await voices(), accent);

  /// 该口音在设备上是否真有独立语音（用于按钮提示）
  static Future<bool> hasAccentVoice(TtsAccent accent) async =>
      await voiceFor(accent) != null;

  /// 实际会使用的语音名，供 Tooltip 展示
  static Future<String?> voiceName(TtsAccent accent) async {
    final v = await voiceFor(accent);
    return v == null ? null : (v['name'] ?? '').toString();
  }

  /// 指定口音朗读：先 setLanguage，再用 getVoices/setVoice 锁定具体语音
  static Future<void> speakWith(String text, TtsAccent accent) async {
    try {
      await _ensure();
      await _tts.stop();
      final lang = accent.locale;
      await _tts.setLanguage(lang);
      final voice = await voiceFor(accent);
      if (voice != null) {
        await _tts.setVoice({
          'name': (voice['name'] ?? '').toString(),
          'locale': (voice['locale'] ?? lang).toString(),
        });
      }
      await _tts.setSpeechRate(AppSettings.ttsRate);
      await _tts.speak(text);
    } catch (_) {}
  }

  static const MethodChannel _sys = MethodChannel('com.yidubu.engpro/system');

  /// 打开系统 TTS 设置页（原生 Intent；失败时返回 false，由调用方给文字兜底）
  static Future<bool> openTtsSettings() async {
    try {
      final r = await _sys.invokeMethod<bool>('openTtsSettings');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
