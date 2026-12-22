// release 专属缺陷的护栏测试（单测/analyze 验不到，只能锁规则与源码链路）。
// 覆盖：① OCR release 崩溃（R8 裁掉 ML Kit 反射类）② 资源页配置区挤在不可滚底部。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String rel) => File(rel).readAsStringSync();

void main() {
  group('OCR release：ML Kit 反射类必须保住（官方 issue #1727 实证）', () {
    final rules = _src('android/app/proguard-rules.pro');

    test('firebase-components 只保类名不保 <init>()，必须补精确 keep', () {
      expect(rules, contains('-keep class * implements com.google.firebase.components.ComponentRegistrar'));
      expect(rules, contains('<init>();'));
    });

    test('ML Kit 公开包与 gms 内部混淆包保留（Builder / 注册链会被 R8 裁）', () {
      expect(rules, contains('-keep class com.google.mlkit.** { *; }'));
      expect(rules, contains('-keep class com.google.android.gms.internal.mlkit_** { *; }'));
    });

    test('原有 -dontwarn 语种/Play Core 规则不删，build.gradle.kts release 仍引用', () {
      expect(rules, contains('-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions'));
      expect(rules, contains('-dontwarn com.google.android.play.core.splitcompat.SplitCompatApplication'));
      final gradle = _src('android/app/build.gradle.kts');
      expect(gradle, contains('proguard-android-optimize.txt'));
      expect(gradle, contains('"proguard-rules.pro"'));
    });
  });

  group('资源页布局：配置区不占不可滚的固定底部', () {
    final s = _src('lib/screens/resources_screen.dart');

    test('配置走可滚 bottom sheet（带键盘避让），不再塞在 body Column 底部', () {
      expect(s, contains('showModalBottomSheet'));
      expect(s, contains('isScrollControlled: true'));
      expect(s, contains('SingleChildScrollView'));
      expect(s, contains('viewInsets.bottom'));
      expect(s, contains('_openConfigSheet'));
    });

    test('body 里只剩本地导入卡 + 搜索 + Expanded 素材列表', () {
      final body = s.substring(s.indexOf('body: Column('), s.indexOf('Widget _localImportCard'));
      expect(body, contains('Expanded('));
      expect(body, isNot(contains('_sourcesTile(cs)')));
      expect(body, isNot(contains('_sourceNotes(cs)')));
      expect(body, isNot(contains('_customCard(cs)')));
      expect(body, contains('onChanged: (v)'));
    });
  });
}
