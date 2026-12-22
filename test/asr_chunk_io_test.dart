// 分段服务层的纯函数：ffmpeg 切段命令、时长解析、断点 JSON 编解码。先红后绿。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/asr_chunks.dart';
import 'package:engpro/auto_subtitle.dart';

void main() {
  group('sliceAudioCommand 切段命令', () {
    test('用 -ss/-to 从整段 wav 切窗口，16k 单声道 pcm_s16le', () {
      final chunk = AsrChunk(
        index: 1,
        windowStart: const Duration(minutes: 4, seconds: 52),
        windowEnd: const Duration(minutes: 10),
        keepStart: const Duration(minutes: 5),
        keepEnd: const Duration(minutes: 10),
      );
      final cmd = sliceAudioCommand('/tmp/full.wav', '/tmp/seg1.wav', chunk);
      expect(cmd, contains('-ss 00:04:52.000'));
      expect(cmd, contains('-to 00:10:00.000'));
      expect(cmd, contains('-ac 1 -ar 16000'));
      expect(cmd, contains('pcm_s16le'));
      expect(cmd, contains('"/tmp/full.wav"'));
      expect(cmd, contains('"/tmp/seg1.wav"'));
      expect(cmd.startsWith('-y'), isTrue);
    });
  });

  group('parseFfprobeDurationMs 时长解析', () {
    test('毫秒字符串', () {
      expect(parseFfprobeDurationMs('3600000'), const Duration(hours: 1));
    });
    test('秒小数字符串也兼容', () {
      expect(parseFfprobeDurationMs('90.5'), const Duration(seconds: 90, milliseconds: 500));
    });
    test('空值与垃圾值返回 null，绝不猜测', () {
      expect(parseFfprobeDurationMs(null), isNull);
      expect(parseFfprobeDurationMs(''), isNull);
      expect(parseFfprobeDurationMs('N/A'), isNull);
      expect(parseFfprobeDurationMs('0'), isNull);
    });
  });

  group('断点 JSON 编解码', () {
    test('往返一致：毫秒与文本无损', () {
      final cues = [
        SubtitleCue(const Duration(milliseconds: 1234), const Duration(milliseconds: 5678), 'Line one.'),
        SubtitleCue(const Duration(milliseconds: 9000), const Duration(milliseconds: 12000), 'Line two, with punctuation!'),
      ];
      final json = encodeChunkCheckpoint(cues);
      final decoded = decodeChunkCheckpoint(jsonDecode(json));
      expect(decoded.length, 2);
      expect(decoded.first.start, const Duration(milliseconds: 1234));
      expect(decoded.first.end, const Duration(milliseconds: 5678));
      expect(decoded.last.text, 'Line two, with punctuation!');
    });
    test('版本不符或损坏返回空，不污染断点', () {
      expect(decodeChunkCheckpoint({'v': 99, 'cues': []}), isEmpty);
      expect(decodeChunkCheckpoint(const []), isEmpty);
      expect(decodeChunkCheckpoint({'v': 1}), isEmpty);
    });
    test('版本头存在', () {
      final decoded = jsonDecode(encodeChunkCheckpoint(const []));
      expect(decoded['v'], 1);
      expect(decoded['cues'], isEmpty);
    });
  });
}
