import 'dart:io';

import 'package:engpro/learning.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('竖屏视频舞台高度上限', () {
    // 竖屏短视频 ar≈9/16=0.5625；屏宽 400、Column 可用高 700（AppBar 之下）
    const screenW = 400.0;
    const availH = 700.0;

    test('横屏视频（ar>=1）自然高度小，不触发上限，零回归', () {
      // 16:9 自然高度 = 400/1.777 ≈ 225 < 315，原样返回
      final h = videoStageMaxHeight(
        aspectRatio: 16 / 9,
        screenWidth: screenW,
        availableHeight: availH,
      );
      expect(h, closeTo(screenW / (16 / 9), 0.001));
      // 更宽的 2.35:1 也原样
      expect(
        videoStageMaxHeight(aspectRatio: 2.35, screenWidth: screenW, availableHeight: availH),
        closeTo(screenW / 2.35, 0.001),
      );
    });

    test('竖屏视频（ar<1）按上限截断，给字幕/控制区留空间', () {
      final h = videoStageMaxHeight(
        aspectRatio: 9 / 16,
        screenWidth: screenW,
        availableHeight: availH,
      );
      // 自然高度 400/0.5625≈711 > 700*0.45=315，返回 315
      expect(h, closeTo(availH * 0.45, 0.001));
      expect(h, lessThan(screenW / (9 / 16)));
    });

    test('上限比例可自定义且夹在 0..1', () {
      expect(
        videoStageMaxHeight(
          aspectRatio: 9 / 16,
          screenWidth: screenW,
          availableHeight: availH,
          maxFraction: 0.5,
        ),
        closeTo(350.0, 0.001),
      );
      // 传 >1 或 <0 都夹到边界
      expect(
        videoStageMaxHeight(
          aspectRatio: 9 / 16,
          screenWidth: screenW,
          availableHeight: availH,
          maxFraction: 2.0,
        ),
        closeTo(availH, 0.001),
      );
      expect(
        videoStageMaxHeight(
          aspectRatio: 9 / 16,
          screenWidth: screenW,
          availableHeight: availH,
          maxFraction: -0.1,
        ),
        0,
      );
    });

    test('非法入参返回 0，不除零不越界', () {
      expect(videoStageMaxHeight(aspectRatio: 0, screenWidth: screenW, availableHeight: availH), 0);
      expect(videoStageMaxHeight(aspectRatio: -1, screenWidth: screenW, availableHeight: availH), 0);
      expect(videoStageMaxHeight(aspectRatio: 16 / 9, screenWidth: 0, availableHeight: availH), 0);
      expect(videoStageMaxHeight(aspectRatio: 16 / 9, screenWidth: screenW, availableHeight: 0), 0);
    });
  });

  group('源码护栏', () {
    test('播放器必须按可用高度钳制视频舞台并居中', () {
      final src = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(src.contains('videoStageMaxHeight('), isTrue);
      expect(src.contains('availableHeight: constraints.maxHeight'), isTrue);
      // 居中对齐，竖屏视频两侧留黑而不是靠左上
      expect(src.contains('alignment: Alignment.center'), isTrue);
      // 外层 Container 必须真的用上这个高度
      expect(src.contains('height: _video != null && _video!.value.isInitialized'), isTrue);
      // 全屏分支不能被改动：仍走 _buildVideoStage 铺满，不受钳制
      expect(src.contains('body: _buildVideoStage()'), isTrue);
    });
  });
}
