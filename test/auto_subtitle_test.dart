import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/auto_subtitle.dart';
import 'package:engpro/srt.dart';
import 'package:engpro/subtitle_service.dart';

void main() {
  group('whisper.cpp 时间戳文本解析', () {
    test('标准单行 [start --> end] text', () {
      final cues = parseWhisperSegments(
        '[00:00:00.000 --> 00:00:06.800]  And the day came when the risk to remain tight.',
      );
      expect(cues.length, 1);
      expect(cues.first.start, const Duration(milliseconds: 0));
      expect(cues.first.end, const Duration(milliseconds: 6800));
      expect(cues.first.text, 'And the day came when the risk to remain tight.');
    });

    test('多行按序解析，忽略空行与非时间戳歌词行', () {
      final raw = '''
[00:00:01.200 --> 00:00:04.500]  First sentence here.
some junk line without timestamp
[00:00:04.500 --> 00:00:09.000]  Second sentence follows.

[00:00:09.000 --> 00:00:12.340]  Third one ends it.
''';
      final cues = parseWhisperSegments(raw);
      expect(cues.length, 3);
      expect(cues.map((c) => c.text).toList(), [
        'First sentence here.',
        'Second sentence follows.',
        'Third one ends it.',
      ]);
      expect(cues.last.end, const Duration(milliseconds: 12340));
    });

    test('小时位与毫秒一位两位容错', () {
      final cues = parseWhisperSegments(
        '[01:02:03.4 --> 01:02:05.56]  Time with hours and short fractions.',
      );
      expect(cues.length, 1);
      expect(cues.first.start, const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 400));
      expect(cues.first.end, const Duration(hours: 1, minutes: 2, seconds: 5, milliseconds: 560));
    });

    test('重复重叠时间戳按原文保留，不去重不改写', () {
      final raw = '[00:00:01.000 --> 00:00:02.000]  A line.\n'
          '[00:00:01.500 --> 00:00:02.500]  Overlap line.';
      final cues = parseWhisperSegments(raw);
      expect(cues.length, 2);
      expect(cues[1].start, const Duration(milliseconds: 1500));
    });

    test('clampTo 把超过片尾的 end 拉回总时长', () {
      final cues = parseWhisperSegments(
        '[00:00:58.000 --> 00:01:05.000]  Tail line past video end.',
        clampTo: const Duration(milliseconds: 60000),
      );
      expect(cues.first.end, const Duration(milliseconds: 60000));
    });

    test('空输入返回空列表，不抛异常', () {
      expect(parseWhisperSegments(''), isEmpty);
      expect(parseWhisperSegments('no timestamps at all\njust text'), isEmpty);
    });
  });

  group('Groq verbose_json 解析', () {
    test('解析 segments 为字幕，毫秒由秒浮点转换', () {
      final body = jsonEncode({
        'task': 'transcribe',
        'duration': 12.4,
        'text': ' Hello world.',
        'segments': [
          {'id': 0, 'start': 0.0, 'end': 5.25, 'text': ' Hello world.'},
          {'id': 1, 'start': 5.25, 'end': 12.4, 'text': ' Second part.'},
        ],
      });
      final cues = parseGroqSegments(body);
      expect(cues.length, 2);
      expect(cues.first.start, const Duration(milliseconds: 0));
      expect(cues.first.end, const Duration(milliseconds: 5250));
      expect(cues.first.text, 'Hello world.');
      expect(cues.last.text, 'Second part.');
    });

    test('segments 缺失时返回空列表（不拿整段 text 假装有时间轴）', () {
      final body = jsonEncode({'task': 'transcribe', 'text': ' no segments here.'});
      expect(parseGroqSegments(body), isEmpty);
    });

    test('空 segment 文本被跳过', () {
      final body = jsonEncode({
        'segments': [
          {'start': 0.0, 'end': 1.0, 'text': '   '},
          {'start': 1.0, 'end': 2.0, 'text': ' Real text.'},
        ],
      });
      final cues = parseGroqSegments(body);
      expect(cues.length, 1);
      expect(cues.first.text, 'Real text.');
    });

    test('非法 JSON 不抛异常', () {
      expect(parseGroqSegments('{not json'), isEmpty);
    });
  });

  group('SRT 生成', () {
    test('毫秒转 SRT 时间格式', () {
      expect(srtTime(const Duration(milliseconds: 0)), '00:00:00,000');
      expect(srtTime(const Duration(milliseconds: 5250)), '00:00:05,250');
      expect(srtTime(const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 400)),
          '01:02:03,400');
    });

    test('cues 生成标准 SRT，序号从 1 递增，块间空行', () {
      final cues = [
        SubtitleCue(const Duration(milliseconds: 0), const Duration(milliseconds: 2500), 'Line one.'),
        SubtitleCue(const Duration(milliseconds: 2500), const Duration(milliseconds: 6000), 'Line two.'),
      ];
      final srt = cuesToSrt(cues);
      expect(srt, contains('1\n00:00:00,000 --> 00:00:02,500\nLine one.'));
      expect(srt, contains('2\n00:00:02,500 --> 00:00:06,000\nLine two.'));
    });

    test('生成的 SRT 能被现有 parseSubtitles 读回同样的句数与文本', () {
      final cues = [
        SubtitleCue(const Duration(milliseconds: 1200), const Duration(milliseconds: 4500), 'First sentence.'),
        SubtitleCue(const Duration(milliseconds: 4500), const Duration(milliseconds: 9000), 'Second sentence.'),
      ];
      final srt = cuesToSrt(cues);
      final parsed = parseSubtitles(srt);
      expect(parsed.length, 2);
      expect(parsed[0].text, 'First sentence.');
      expect(parsed[1].start, const Duration(milliseconds: 4500));
    });

    test('空 cues 生成空串', () {
      expect(cuesToSrt([]), '');
    });
  });

  group('词级时间戳合并', () {
    test('间隔小于阈值的词合并为一句，遇到标点断句', () {
      final words = [
        SubtitleCue(const Duration(milliseconds: 0), const Duration(milliseconds: 300), 'Hello'),
        SubtitleCue(const Duration(milliseconds: 350), const Duration(milliseconds: 700), 'world'),
        SubtitleCue(const Duration(milliseconds: 750), const Duration(milliseconds: 1000), '.'),
        SubtitleCue(const Duration(milliseconds: 1600), const Duration(milliseconds: 2000), 'Next'),
      ];
      final merged = mergeWordCues(words, gap: const Duration(milliseconds: 500));
      expect(merged.length, 2);
      expect(merged.first.text, 'Hello world .');
      expect(merged.first.end, const Duration(milliseconds: 1000));
    });
  });

  group('抽音轨命令', () {
    test('ffmpeg 命令转 16k 单声道 wav，路径带引号防空格', () {
      final cmd = SubtitleService.extractAudioCommand('/path/a b.mp4', '/tmp/out.wav');
      expect(cmd, contains('-i "/path/a b.mp4"'));
      expect(cmd, contains('-ac 1'));
      expect(cmd, contains('-ar 16000'));
      expect(cmd, contains('pcm_s16le'));
      expect(cmd, startsWith('-y'));
    });

    test('模型下载走 hf-mirror 国内镜像', () {
      expect(SubtitleService.modelHost, contains('hf-mirror.com'));
    });
  });

  group('分段与来源标注', () {
    test('超长音频按固定长度切成多段区间', () {
      final ranges = planAudioChunks(
        const Duration(minutes: 18),
        chunk: const Duration(minutes: 5),
      );
      expect(ranges.length, 4);
      expect(ranges.first.start, Duration.zero);
      expect(ranges.first.end, const Duration(minutes: 5));
      expect(ranges.last.end, const Duration(minutes: 18));
    });

    test('短音频只切一段', () {
      final ranges = planAudioChunks(const Duration(minutes: 2), chunk: const Duration(minutes: 5));
      expect(ranges.length, 1);
      expect(ranges.single.end, const Duration(minutes: 2));
    });

    test('来源标注文案区分三种路径', () {
      expect(sourceLabel(SubtitleSource.whisperLocal), contains('端侧'));
      expect(sourceLabel(SubtitleSource.groqOnline), contains('在线'));
      expect(sourceLabel(SubtitleSource.imported), contains('导入'));
    });

    test('whisper 时间戳输出识别', () {
      expect(looksLikeWhisperOutput('[00:00:00.000 --> 00:00:02.000]  hi'), isTrue);
      expect(looksLikeWhisperOutput('just plain text'), isFalse);
    });
  });
}
