import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:engpro/settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init();
  });

  test('四套皮肤种子色两两不同，默认海蓝', () {
    expect(appSkins.length, 4);
    final seeds = appSkins.map((s) => s.seed.toARGB32()).toSet();
    expect(seeds.length, 4);
    expect(AppSettings.skin.name, '海蓝');
  });

  test('换肤与明暗模式写盘后可读回，并通知根组件重建', () async {
    var revisions = 0;
    void listener() => revisions++;
    AppSettings.themeRevision.addListener(listener);
    try {
      await AppSettings.setSkin(2);
      await AppSettings.setThemeMode(2);
      expect(AppSettings.skin.name, '暖橙');
      expect(AppSettings.themeMode.toString(), contains('dark'));
      expect(revisions, 2);
      // 越界值忽略，不写入非法状态
      await AppSettings.setSkin(99);
      expect(AppSettings.skinIndex, 2);
    } finally {
      AppSettings.themeRevision.removeListener(listener);
    }
  });

  test('字幕位置默认居中，三档循环写盘可读回且越界忽略', () async {
    expect(AppSettings.subtitlePosition, 1);
    expect(AppSettings.subtitlePositionLabel(0), '上');
    expect(AppSettings.subtitlePositionLabel(1), '中');
    expect(AppSettings.subtitlePositionLabel(2), '下');
    for (final next in [2, 0, 1]) {
      await AppSettings.setSubtitlePosition(next);
      expect(AppSettings.subtitlePosition, next);
    }
    await AppSettings.setSubtitlePosition(99);
    expect(AppSettings.subtitlePosition, 1);
  });

  test('三种主题模式映射正确', () async {
    await AppSettings.setThemeMode(0);
    expect(AppSettings.themeMode.toString(), contains('system'));
    await AppSettings.setThemeMode(1);
    expect(AppSettings.themeMode.toString(), contains('light'));
  });
}
