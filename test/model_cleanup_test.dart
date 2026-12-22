import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/model_download.dart';

void main() {
  group('档位选择列表：去掉 medium / large', () {
    test('选择列表只剩 tiny / base-q8 / base / small 四档', () {
      final names = allWhisperModels();
      expect(names.length, 4);
      expect(names, ['tiny', 'base-q8', 'base', 'small']);
      expect(names.contains('medium'), isFalse);
      expect(names.contains('large-v1'), isFalse);
      expect(names.contains('large-v2'), isFalse);
    });

    test('清理列表仍含 medium / large（历史已下载文件要能清）', () {
      expect(kCleanableModelNames, contains('medium'));
      expect(kCleanableModelNames, contains('large-v1'));
      expect(kCleanableModelNames, contains('large-v2'));
      expect(kCleanableModelNames.length, 7);
      // 清理列表 ⊇ 选择列表
      for (final n in allWhisperModels()) {
        expect(kCleanableModelNames, contains(n));
      }
    });
  });

  group('模型文件相对路径（供清理页定位）', () {
    test('标准档直接在 supportDir 根目录', () {
      expect(modelRelativePath('tiny'), 'ggml-tiny.bin');
      expect(modelRelativePath('base'), 'ggml-base.bin');
      expect(modelRelativePath('medium'), 'ggml-medium.bin');
      expect(modelRelativePath('large-v1'), 'ggml-large-v1.bin');
    });

    test('量化档落独立子目录，与标准 base 不冲突', () {
      expect(modelRelativePath('base-q8'), 'asr/models/base-q8/ggml-base.bin');
      expect(modelRelativePath('base-q8') != modelRelativePath('base'), isTrue);
    });

    test('每个清理档位都有正体积（可展示大小）', () {
      for (final n in kCleanableModelNames) {
        expect(expectedModelBytes(n), greaterThan(0), reason: '$n 应有期望字节数');
      }
    });
  });

  group('体积展示文案', () {
    test('大文件用 GB，小文件用 MB', () {
      expect(formatModelSize(1533763059), contains('GB'));
      expect(formatModelSize(77691713), contains('MB'));
      expect(formatModelSize(0), '0 MB');
    });
  });

  group('源码护栏：设置页必须接入模型管理', () {
    final settings = File('lib/screens/settings_screen.dart').readAsStringSync();

    test('设置页引用清理档位常量与相对路径函数', () {
      expect(settings.contains('kCleanableModelNames'), isTrue);
      expect(settings.contains('modelRelativePath('), isTrue);
    });

    test('设置页有删除确认与删除动作', () {
      expect(settings.contains('删除模型'), isTrue);
      expect(settings.contains('.deleteSync('), isTrue);
    });

    test('版本双源升到 v2.35.0+51（测试包，不动线上）', () {
      final pub = File('pubspec.yaml').readAsStringSync();
      expect(pub, contains('version: 2.35.0+51'));
      expect(settings, contains('李武英语进阶 v2.35.0'));
    });
  });
}
