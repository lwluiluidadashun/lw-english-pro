import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/thumbnail.dart';

void main() {
  group('抽帧命令', () {
    test('-ss 快速定位、-frames:v 1 只取一帧、输出 jpg', () {
      final cmd = thumbnailCommand('/sdcard/a.mp4', '/data/thumbs/7.jpg', 3000);
      expect(cmd, contains('-ss 3.000'));
      expect(cmd, contains('-frames:v 1'));
      expect(cmd, contains('"/data/thumbs/7.jpg"'));
      expect(cmd, contains('"/sdcard/a.mp4"'));
      expect(cmd.startsWith('-y '), isTrue);
    });

    test('时间毫秒转成秒并保留三位', () {
      expect(thumbnailCommand('i.mp4', 'o.jpg', 1250), contains('-ss 1.250'));
    });
  });

  group('取帧时间点', () {
    test('时长未知时取第 1 秒', () {
      expect(thumbTimeMs(0), 1000);
      expect(thumbTimeMs(-5), 1000);
    });

    test('正常时长取 10% 处，避开片头黑屏', () {
      expect(thumbTimeMs(600000), 60000);
      expect(thumbTimeMs(20000), 2000);
    });

    test('短视频至少取 1 秒且不超过时长', () {
      expect(thumbTimeMs(3000), 1000);
      expect(thumbTimeMs(1500), 1000);
    });
  });

  group('缩略图缓存路径', () {
    test('按材料 id 约定路径，不加数据库列', () {
      expect(thumbnailPathFor('/data/docs', 42), '/data/docs/thumbs/42.jpg');
    });
  });

  group('源码护栏：封面必须接入列表', () {
    final ui = File('lib/screens/library_screen.dart').readAsStringSync();

    test('列表使用 Image.file 显示本地封面', () {
      expect(ui.contains('Image.file'), isTrue);
    });

    test('导入与下载后都触发缩略图生成', () {
      expect(ui.contains('ThumbnailService.ensureThumbnail'), isTrue);
      expect(ui.split('_generateThumb(').length - 1, greaterThanOrEqualTo(2));
    });
  });
}
