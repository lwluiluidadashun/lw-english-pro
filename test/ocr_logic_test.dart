// OCR 兜底纯函数层测试：帧变化检测、双语取行、同句合并、闪烁/半句过滤。
// 测试先行：先把边界钉死，再写实现。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ocr_logic.dart';

void main() {
  group('normalizeOcrText', () {
    test('折叠空白并去首尾空格', () {
      expect(normalizeOcrText('  Hello   world\n'), 'Hello world');
    });
    test('空串返回空', () {
      expect(normalizeOcrText('   '), '');
    });
  });

  group('textSimilarity', () {
    test('完全相同为 1', () {
      expect(textSimilarity('hello world', 'hello world'), 1.0);
    });
    test('OCR 单字抖动仍高相似', () {
      expect(textSimilarity('hello world', 'hello wurld'), greaterThan(0.8));
    });
    test('完全不同低相似', () {
      expect(textSimilarity('hello', 'goodbye'), lessThan(0.5));
    });
    test('忽略大小写', () {
      expect(textSimilarity('Hello World', 'hello world'), 1.0);
    });
  });

  group('frameChanged', () {
    test('采样一致不算变化', () {
      expect(frameChanged([10, 10, 10], [10, 10, 10]), isFalse);
    });
    test('局部明显变化算变化', () {
      expect(frameChanged([10, 10, 10], [100, 10, 10]), isTrue);
    });
    test('长度不同直接算变化', () {
      expect(frameChanged([10, 10], [10, 10, 10]), isTrue);
    });
    test('空采样不算变化', () {
      expect(frameChanged([], []), isFalse);
    });
  });

  group('框选手势几何', () {
    final r = OcrRegion(x: 0.1, y: 0.7, width: 0.8, height: 0.2);
    test('对角点生成规范区域', () {
      final box = ocrRectFromPoints((x: 0.8, y: 0.9), (x: 0.2, y: 0.7));
      expect(box.x, closeTo(0.2, 0.001));
      expect(box.y, closeTo(0.7, 0.001));
      expect(box.width, closeTo(0.6, 0.001));
    });
    test('极小框有最小尺寸', () {
      final box = ocrRectFromPoints((x: 0.5, y: 0.5), (x: 0.5, y: 0.5));
      expect(box.width >= 0.05, isTrue);
      expect(box.height >= 0.05, isTrue);
    });
    test('平移夹在画面内', () {
      final moved = ocrShiftRegion(r, 5, 5);
      expect(moved.x, closeTo(0.2, 0.001)); // 1 - 0.8
      expect(moved.y, closeTo(0.8, 0.001)); // 1 - 0.2
    });
    test('拖角对角保持不动', () {
      final resized = ocrResizeCorner(r, OcrHandle.topLeft, (x: 0.0, y: 0.6));
      expect(resized.x, closeTo(0.0, 0.001));
      expect(resized.y, closeTo(0.6, 0.001));
      expect(resized.x + resized.width, closeTo(0.9, 0.001));
    });
    test('命中四角优先于框内', () {
      expect(ocrHitHandle((x: 0.1, y: 0.7), r), OcrHandle.topLeft);
      expect(ocrHitHandle((x: 0.5, y: 0.8), r), OcrHandle.inside);
      expect(ocrHitHandle((x: 0.5, y: 0.3), r), OcrHandle.outside);
    });
  });

  group('OcrRegion / 抽帧命令', () {
    test('区域越界被夹到画面内', () {
      final r = OcrRegion(x: 0.9, y: 0.9, width: 0.5, height: 0.5).clamped();
      expect(r.x + r.width <= 1.0001, isTrue);
      expect(r.y + r.height <= 1.0001, isTrue);
    });
    test('抽帧命令含 fps 与比例裁剪且无需 ffprobe', () {
      final cmd = ocrFrameCommand(
        'a.mp4',
        'frames/f_%04d.jpg',
        const OcrRegion(x: 0.1, y: 0.7, width: 0.8, height: 0.2),
        intervalSec: 0.5,
      );
      expect(cmd, contains('fps=2.000'));
      expect(cmd, contains('crop=iw*0.8000:ih*0.2000:iw*0.1000:ih*0.7000'));
      expect(cmd, contains('f_%04d.jpg'));
      expect(cmd.contains('ffprobe'), isFalse);
    });
    test('试识别预览命令 -ss 前置且按区域裁剪', () {
      final cmd = ocrPreviewCommand(
        'a.mp4',
        'preview.jpg',
        5000,
        const OcrRegion(x: 0.1, y: 0.7, width: 0.8, height: 0.2),
      );
      expect(cmd, contains('-ss 5.000 -i "a.mp4"'));
      expect(cmd, contains('crop=iw*0.8000:ih*0.2000:iw*0.1000:ih*0.7000'));
      expect(cmd, contains('-frames:v 1'));
    });
    test('帧时间点从首帧 0 开始按间隔累加', () {
      expect(ocrFrameTimeMs(1), 0);
      expect(ocrFrameTimeMs(4), 3000);
      expect(ocrFrameTimeMs(3, intervalSec: 0.5), 1000);
    });
  });

  group('pickEnglishLine', () {
    test('双语框内取上方英文行', () {
      final frame = OcrFrame(1000, [
        OcrLine(text: 'I love you', top: 0.70, bottom: 0.75, confidence: 0.9),
        OcrLine(text: '我爱你', top: 0.78, bottom: 0.83, confidence: 0.9),
      ]);
      expect(pickEnglishLine(frame, regionTop: 0.65, regionBottom: 0.77), 'I love you');
    });
    test('低置信度行被过滤', () {
      final frame = OcrFrame(1000, [
        OcrLine(text: 'blur', top: 0.70, bottom: 0.75, confidence: 0.2),
      ]);
      expect(pickEnglishLine(frame, regionTop: 0.65, regionBottom: 0.77), isNull);
    });
    test('框内无行返回 null', () {
      final frame = OcrFrame(1000, [
        OcrLine(text: 'out of region', top: 0.20, bottom: 0.25, confidence: 0.9),
      ]);
      expect(pickEnglishLine(frame, regionTop: 0.65, regionBottom: 0.77), isNull);
    });
  });

  group('mergeTextSamples', () {
    test('连续相同文本合并取首末时间', () {
      final cues = mergeTextSamples([
        (timeMs: 1000, text: 'Hello world'),
        (timeMs: 2000, text: 'Hello world'),
        (timeMs: 3000, text: 'Hello world'),
        (timeMs: 4000, text: 'How are you'),
        (timeMs: 5000, text: 'How are you'),
        (timeMs: 6000, text: 'How are you'),
      ]);
      expect(cues.length, 2);
      expect(cues[0].start.inMilliseconds, 1000);
      expect(cues[0].end.inMilliseconds, 4000);
      expect(cues[0].text, 'Hello world');
      expect(cues[1].start.inMilliseconds, 4000);
      expect(cues[1].end.inMilliseconds, 7000);
    });

    test('单帧闪烁被丢弃，连续两帧才确认', () {
      final cues = mergeTextSamples([
        (timeMs: 1000, text: 'Hi'),
        (timeMs: 2000, text: 'Hello world'),
        (timeMs: 3000, text: 'Hello world'),
      ]);
      expect(cues.length, 1);
      expect(cues[0].text, 'Hello world');
      expect(cues[0].start.inMilliseconds, 2000);
    });

    test('淡入淡出半句（过短）被过滤', () {
      final cues = mergeTextSamples([
        (timeMs: 1000, text: 'a'),
        (timeMs: 2000, text: 'I'),
        (timeMs: 3000, text: 'am'),
      ]);
      expect(cues, isEmpty);
    });

    test('OCR 抖动不切句', () {
      final cues = mergeTextSamples([
        (timeMs: 1000, text: 'Hello world'),
        (timeMs: 2000, text: 'Hello wurld'),
        (timeMs: 3000, text: 'Hello world'),
      ]);
      expect(cues.length, 1);
      expect(cues[0].text, 'Hello world');
    });

    test('空样本列表返回空', () {
      expect(mergeTextSamples([]), isEmpty);
    });
  });
}
