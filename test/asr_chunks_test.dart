// 长视频分段断点纯函数测试：先红后绿，锁死切段/偏移/合并/断点/失败分类口径。
import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/asr_chunks.dart';
import 'package:engpro/auto_subtitle.dart';

void main() {
  group('planAsrChunks 分段计划', () {
    test('短视频只一段，窗口从 0 开始且无重叠', () {
      final chunks = planAsrChunks(const Duration(minutes: 3));
      expect(chunks.length, 1);
      expect(chunks.first.index, 0);
      expect(chunks.first.windowStart, Duration.zero);
      expect(chunks.first.windowEnd, const Duration(minutes: 3));
      expect(chunks.first.keepStart, Duration.zero);
      expect(chunks.first.keepEnd, const Duration(minutes: 3));
    });

    test('一小时切成 12 段，第二段窗口回退 overlap，归属区间不重叠', () {
      final chunks = planAsrChunks(const Duration(hours: 1));
      expect(chunks.length, 12);
      expect(chunks.first.windowStart, Duration.zero);
      expect(chunks[1].windowStart,
          const Duration(minutes: 5) - const Duration(seconds: 8));
      expect(chunks[1].keepStart, const Duration(minutes: 5));
      expect(chunks[1].windowEnd, const Duration(minutes: 10));
      expect(chunks.last.keepEnd, const Duration(hours: 1));
      for (var i = 1; i < chunks.length; i++) {
        expect(chunks[i].keepStart, chunks[i - 1].keepEnd);
        expect(chunks[i].windowStart, lessThanOrEqualTo(chunks[i].keepStart));
      }
    });

    test('末段不足整段按总时长夹取，不产生空段', () {
      final chunks = planAsrChunks(const Duration(minutes: 12, seconds: 30));
      expect(chunks.length, 3);
      expect(chunks.last.windowEnd, const Duration(minutes: 12, seconds: 30));
      expect(chunks.last.keepEnd, const Duration(minutes: 12, seconds: 30));
      expect(chunks.last.keepStart, lessThan(chunks.last.keepEnd));
    });

    test('总时长为零或负返回空；overlap 超过 chunk 时夹取为 0', () {
      expect(planAsrChunks(Duration.zero), isEmpty);
      expect(planAsrChunks(const Duration(seconds: -1)), isEmpty);
      final chunks = planAsrChunks(
        const Duration(minutes: 10),
        chunk: const Duration(minutes: 5),
        overlap: const Duration(minutes: 6),
      );
      expect(chunks[1].windowStart, chunks[1].keepStart);
    });
  });

  group('shiftCues / cuesInRange 偏移与归属', () {
    const c1 = SubtitleCue(Duration(seconds: 1), Duration(seconds: 3), 'A line.');

    test('shiftCues 把段内时间平移到全局时间轴', () {
      final shifted = shiftCues([c1], const Duration(minutes: 5));
      expect(shifted.first.start, const Duration(minutes: 5, seconds: 1));
      expect(shifted.first.end, const Duration(minutes: 5, seconds: 3));
      expect(shifted.first.text, 'A line.');
    });

    test('cuesInRange 保留归属区间内的 cue，夹取越过 keepEnd 的 end', () {
      final chunk = AsrChunk(
        index: 1,
        windowStart: const Duration(minutes: 4, seconds: 52),
        windowEnd: const Duration(minutes: 10),
        keepStart: const Duration(minutes: 5),
        keepEnd: const Duration(minutes: 6),
      );
      final cues = [
        SubtitleCue(const Duration(minutes: 4, seconds: 55), const Duration(minutes: 5), 'before.'),
        SubtitleCue(const Duration(minutes: 5, seconds: 1), const Duration(minutes: 5, seconds: 9), 'inside.'),
        SubtitleCue(const Duration(minutes: 5, seconds: 58), const Duration(minutes: 6, seconds: 4), 'tail.'),
      ];
      final kept = cuesInRange(cues, chunk);
      expect(kept.map((c) => c.text).toList(), ['inside.', 'tail.']);
      expect(kept.last.end, const Duration(minutes: 6));
    });
  });

  group('stitchChunkCues 跨段合并', () {
    test('重叠区重复句只保留一条（文本更完整者胜）', () {
      final perChunk = [
        [
          SubtitleCue(const Duration(seconds: 0), const Duration(seconds: 4), 'Hello there my friend.'),
          SubtitleCue(const Duration(seconds: 295), const Duration(seconds: 299), 'I went to the store and'),
        ],
        [
          SubtitleCue(const Duration(seconds: 292), const Duration(seconds: 299), 'I went to the store and bought some milk.'),
          SubtitleCue(const Duration(seconds: 305), const Duration(seconds: 309), 'See you tomorrow.'),
        ],
      ];
      final out = stitchChunkCues(perChunk);
      expect(out.length, 3);
      expect(out.map((c) => c.text).toList(), [
        'Hello there my friend.',
        'I went to the store and bought some milk.',
        'See you tomorrow.',
      ]);
    });

    test('跨段半句拼接：前句无句末标点且与后句紧邻则合并', () {
      final perChunk = [
        [SubtitleCue(const Duration(seconds: 0), const Duration(seconds: 3), 'He opened the door and')],
        [SubtitleCue(const Duration(seconds: 3, milliseconds: 200), const Duration(seconds: 6), 'walked into the room.')],
      ];
      final out = stitchChunkCues(perChunk);
      expect(out.length, 1);
      expect(out.first.text, 'He opened the door and walked into the room.');
      expect(out.first.end, const Duration(seconds: 6));
    });

    test('完整句不与后句合并；输出按时间有序', () {
      final perChunk = [
        [SubtitleCue(const Duration(seconds: 0), const Duration(seconds: 3), 'First sentence.')],
        [SubtitleCue(const Duration(seconds: 3, milliseconds: 100), const Duration(seconds: 6), 'Second sentence.')],
      ];
      final out = stitchChunkCues(perChunk);
      expect(out.length, 2);
      expect(out.first.text, 'First sentence.');
      expect(out.last.text, 'Second sentence.');
      for (var i = 1; i < out.length; i++) {
        expect(out[i].start, greaterThanOrEqualTo(out[i - 1].start));
      }
    });

    test('空输入返回空列表', () {
      expect(stitchChunkCues(const []), isEmpty);
      expect(stitchChunkCues([[], []]), isEmpty);
    });
  });

  group('pendingChunks 断点续跑', () {
    test('已完成段跳过，只返回未完成段号', () {
      expect(pendingChunks(12, const {0, 1, 2, 5}), [3, 4, 6, 7, 8, 9, 10, 11]);
    });
    test('全部完成返回空', () {
      expect(pendingChunks(3, const {0, 1, 2}), isEmpty);
    });
    test('零段返回空', () {
      expect(pendingChunks(0, const {}), isEmpty);
    });
  });

  group('classifyAsrFailure 失败分类', () {
    test('有结果即为成功', () {
      expect(classifyAsrFailure('something', hasCues: true), AsrFailureKind.success);
      expect(classifyAsrFailure(null), AsrFailureKind.success);
    });
    test('模型/网络/空音轨按关键词归类', () {
      expect(classifyAsrFailure('模型下载不完整'), AsrFailureKind.model);
      expect(classifyAsrFailure('HTTP 503'), AsrFailureKind.network);
      expect(classifyAsrFailure('视频可能没有音轨'), AsrFailureKind.emptyAudio);
      expect(classifyAsrFailure('weird error'), AsrFailureKind.unknown);
    });
    test('失败是否可重试：网络与未知可重试，模型与空音轨需换条件', () {
      expect(canRetry(AsrFailureKind.network), isTrue);
      expect(canRetry(AsrFailureKind.unknown), isTrue);
      expect(canRetry(AsrFailureKind.model), isFalse);
      expect(canRetry(AsrFailureKind.emptyAudio), isFalse);
      expect(canRetry(AsrFailureKind.success), isFalse);
    });
  });
}
