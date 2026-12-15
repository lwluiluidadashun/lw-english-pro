import 'package:flutter_tts/flutter_tts.dart';
import 'settings.dart';

/// 发音服务：支持美音（en-US）与英音（en-GB）分别朗读
class TtsService {
  static final FlutterTts _tts = FlutterTts();
  static bool _init = false;
  static String _lang = 'en-US';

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

  /// 指定口音朗读
  /// [accent]：TtsAccent.us / TtsAccent.uk
  static Future<void> speakWith(String text, TtsAccent accent) async {
    try {
      await _ensure();
      await _tts.stop();
      final lang = accent == TtsAccent.uk ? 'en-GB' : 'en-US';
      if (lang != _lang) {
        await _tts.setLanguage(lang);
        _lang = lang;
      }
      await _tts.setSpeechRate(AppSettings.ttsRate);
      await _tts.speak(text);
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

/// 口音
enum TtsAccent { us, uk }

extension TtsAccentLabel on TtsAccent {
  String get label => this == TtsAccent.uk ? '英音' : '美音';
  String get flag => this == TtsAccent.uk ? '🇬🇧' : '🇺🇸';
}
