import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  static SharedPreferences? _p;

  static Future<void> init() async {
    _p = await SharedPreferences.getInstance();
  }

  static String get aiBaseUrl => _p?.getString('ai_base_url') ?? '';
  static String get aiApiKey => _p?.getString('ai_api_key') ?? '';
  static String get aiModel => _p?.getString('ai_model') ?? '';
  static bool get aiConfigured => aiBaseUrl.isNotEmpty && aiApiKey.isNotEmpty && aiModel.isNotEmpty;

  static Future<void> setAi(String baseUrl, String apiKey, String model) async {
    await _p?.setString('ai_base_url', baseUrl.trim());
    await _p?.setString('ai_api_key', apiKey.trim());
    await _p?.setString('ai_model', model.trim());
  }

  static double get ttsRate => _p?.getDouble('tts_rate') ?? 0.45;
  static Future<void> setTtsRate(double v) async => _p?.setDouble('tts_rate', v);
}
