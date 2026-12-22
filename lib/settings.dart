import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'analysis_level.dart';

/// 一套皮肤 = 一个种子色 + 名称；主题模式（跟随系统/浅/深）单独存
class AppSkin {
  final String name;
  final Color seed;
  const AppSkin(this.name, this.seed);
}

const List<AppSkin> appSkins = [
  AppSkin('海蓝', Color(0xFF2E6F95)),
  AppSkin('松绿', Color(0xFF2E7D5B)),
  AppSkin('暖橙', Color(0xFFB05B2A)),
  AppSkin('紫藤', Color(0xFF6A4FB3)),
];

class AppSettings {
  static SharedPreferences? _p;

  /// 主题变化通知：设置页改完 bump 一下，根 Widget 立即重建
  static final ValueNotifier<int> themeRevision = ValueNotifier<int>(0);

  static Future<void> init() async {
    _p = await SharedPreferences.getInstance();
  }

  static String get aiBaseUrl => _p?.getString('ai_base_url') ?? '';
  static String get aiApiKey => _p?.getString('ai_api_key') ?? '';

  /// 设置页展示用：只露头尾，中间打码，避免肩窥泄露完整 Key。
  static String maskApiKey(String key) {
    if (key.isEmpty || key.length <= 6) return key;
    final head = key.substring(0, 4);
    final tail = key.substring(key.length - 4);
    return '$head••••••••$tail';
  }
  static String get aiModel => _p?.getString('ai_model') ?? '';
  static bool get aiConfigured => aiBaseUrl.isNotEmpty && aiApiKey.isNotEmpty && aiModel.isNotEmpty;

  static Future<void> setAi(String baseUrl, String apiKey, String model) async {
    await _p?.setString('ai_base_url', baseUrl.trim());
    await _p?.setString('ai_api_key', apiKey.trim());
    await _p?.setString('ai_model', model.trim());
  }

  /// 语法分析目标档位（只影响提示词深度，不影响已保存的解析结果）。
  static String get analysisLevel {
    final v = _p?.getString('analysis_level') ?? kDefaultAnalysisLevel;
    return isValidAnalysisLevel(v) ? v : kDefaultAnalysisLevel;
  }

  static Future<void> setAnalysisLevel(String v) async {
    if (!isValidAnalysisLevel(v)) return;
    await _p?.setString('analysis_level', v);
  }

  static double get ttsRate => _p?.getDouble('tts_rate') ?? 0.45;
  static Future<void> setTtsRate(double v) async => _p?.setDouble('tts_rate', v);

  /// 画面浮层字幕位置：0=上 1=中 2=下（默认中，避开视频自带字幕）
  static int get subtitlePosition {
    final i = _p?.getInt('subtitle_position') ?? 1;
    return (i >= 0 && i <= 2) ? i : 1;
  }

  static Future<void> setSubtitlePosition(int v) async {
    if (v < 0 || v > 2) return;
    await _p?.setInt('subtitle_position', v);
  }

  /// 字幕位置文案（纯函数，供 UI 与测试共用）
  static String subtitlePositionLabel(int v) => switch (v) {
        0 => '上',
        1 => '中',
        2 => '下',
        _ => '中',
      };

  static int get skinIndex {
    final i = _p?.getInt('skin_index') ?? 0;
    return (i >= 0 && i < appSkins.length) ? i : 0;
  }

  static AppSkin get skin => appSkins[skinIndex];

  static Future<void> setSkin(int index) async {
    if (index < 0 || index >= appSkins.length) return;
    await _p?.setInt('skin_index', index);
    themeRevision.value++;
  }

  /// 0=跟随系统 1=浅色 2=深色
  static int get themeModeIndex {
    final i = _p?.getInt('theme_mode') ?? 0;
    return (i >= 0 && i <= 2) ? i : 0;
  }

  static ThemeMode get themeMode => switch (themeModeIndex) {
        1 => ThemeMode.light,
        2 => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  static Future<void> setThemeMode(int index) async {
    if (index < 0 || index > 2) return;
    await _p?.setInt('theme_mode', index);
    themeRevision.value++;
  }
}
