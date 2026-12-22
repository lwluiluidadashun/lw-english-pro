// OCR 预览帧可调的纯函数与源码护栏测试（先红后绿）。
// 目标：不再永远抽第 6 秒，用户能把预览帧拖到「画面里真有字幕」的时间点。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ocr_logic.dart';
import 'package:engpro/resource_feed.dart';

void main() {
  group('clampPreviewTimeMs', () {
    test('已知时长：夹到 [0, 时长-尾部保护]，不许越界抽不到帧', () {
      expect(clampPreviewTimeMs(6000, 10000), 6000);
      expect(clampPreviewTimeMs(6000, 3000), 2500);
      expect(clampPreviewTimeMs(-1, 30000), 0);
      expect(clampPreviewTimeMs(999999, 30000), 29500);
    });

    test('时长未知（0/负）：不擅自改请求值，交给界面如实提示', () {
      expect(clampPreviewTimeMs(6000, 0), 6000);
      expect(clampPreviewTimeMs(-5, 0), 0);
      expect(clampPreviewTimeMs(6000, -1), 6000);
    });

    test('极短视频也不产生负值', () {
      expect(clampPreviewTimeMs(6000, 200), 0);
      expect(clampPreviewTimeMs(6000, 0, tailGuardMs: 1000), 6000);
    });
  });

  group('formatPreviewTime', () {
    test('mm:ss / h:mm:ss / 0', () {
      expect(formatPreviewTime(0), '00:00');
      expect(formatPreviewTime(6000), '00:06');
      expect(formatPreviewTime(65000), '01:05');
      expect(formatPreviewTime(3723000), '1:02:03');
      expect(formatPreviewTime(-1), '00:00');
    });
  });

  group('parseSearchDurationSec 合集保护（B站搜索 duration 是「分:秒」）', () {
    test('正常单条按分:秒解析', () {
      expect(parseSearchDurationSec('22:17'), 22 * 60 + 17);
      expect(parseSearchDurationSec('0:05'), 5);
      expect(parseSearchDurationSec('12:3'), 12 * 60 + 3);
    });

    test('空/非法/合集级超长返回 0 并标合集', () {
      expect(parseSearchDurationSec(''), 0);
      expect(parseSearchDurationSec('abc'), 0);
      expect(parseSearchDurationSec('2867:3'), 0);
      expect(parseSearchDurationSec('2494:14'), 0);
      expect(isCollectionDuration('2867:3'), true);
      expect(isCollectionDuration('22:17'), false);
    });
  });

  group('源码护栏：预览时间真接上链路', () {
    test('ocr_service 有时长探测，且复用 ffprobe 解析纯函数', () {
      final s = File('lib/ocr_service.dart').readAsStringSync();
      expect(s, contains('probeMediaDurationMs('));
      expect(s, contains('FFprobeKit.getMediaInformation'));
      expect(s, contains('parseFfprobeDurationMs('));
    });

    test('框选页有 Slider / 微调按钮 / 时长探测 / 等比预览', () {
      final s = File('lib/widgets/ocr_region_sheet.dart').readAsStringSync();
      expect(s, contains('Slider('));
      expect(s, contains('clampPreviewTimeMs('));
      expect(s, contains('formatPreviewTime('));
      expect(s, contains('probeMediaDurationMs('));
      expect(s, contains('BoxFit.contain'));
      expect(s, contains('−5s'));
      expect(s, contains('+5s'));
    });

    test('预览/试识别两处都用当前预览时间，不再写死 6 秒', () {
      final s = File('lib/widgets/ocr_region_sheet.dart').readAsStringSync();
      expect(RegExp('timeMs: _previewMs').allMatches(s).length, greaterThanOrEqualTo(2));
      expect(s, isNot(contains('timeMs: widget.previewTimeMs')));
    });

    test('资料库调用点显式传起始预览时间', () {
      final s = File('lib/screens/library_screen.dart').readAsStringSync();
      expect(s, contains('previewTimeMs:'));
    });
  });
}
