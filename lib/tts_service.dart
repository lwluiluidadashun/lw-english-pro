import 'package:flutter_tts/flutter_tts.dart';
import 'settings.dart';

class TtsService {
  static final FlutterTts _tts = FlutterTts();
  static bool _init = false;

  static Future<void> _ensure() async {
    if (_init) return;
    try {
      await _tts.setLanguage('en-US');
      await _tts.setPitch(1.0);
      await _tts.awaitSpeakCompletion(false);
    } catch (_) {}
    _init = true;
  }

  static Future<void> speak(String text) async {
    try {
      await _ensure();
      await _tts.stop();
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
