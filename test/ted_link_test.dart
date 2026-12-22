// TED 链接导入的纯函数护栏：链接识别 / __NEXT_DATA__ 解析 / 官方 cue→SRT /
// HLS 音轨组选择。UI、网络、ffmpeg 合并不在纯函数层，源码护栏层另验接线。
// 本工程 testWidgets=0，不冒充 widget 层。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/ted_link.dart';

void main() {
  String src(String rel) => File(rel).readAsStringSync();

  group('TED 链接与页面解析', () {
    test('只认 ted.com/talks 页，不误伤主站/其他站', () {
      expect(isTedTalkUrl('https://www.ted.com/talks/tim_cernak_meet_the_chemists_saving_endangered_animals'), true);
      expect(isTedTalkUrl('https://ted.com/talks/some_slug?language=en'), true);
      expect(isTedTalkUrl('https://www.ted.com/talks/'), false);
      expect(isTedTalkUrl('https://www.ted.com/'), false);
      expect(isTedTalkUrl('https://hls.ted.com/project_masters/12105/manifest.m3u8'), false);
      expect(isTedTalkUrl('https://youtube.com/watch?v=x'), false);
    });

    test('从 __NEXT_DATA__ 取 hlsUrl / duration / title / 讲者', () {
      const html = '''
      <html><head><script id="__NEXT_DATA__" type="application/json">
      {"props":{"pageProps":{"videoData":{"title":"Meet the chemists","slug":"tim_cernak_meet_the_chemists_saving_endangered_animals","duration":362,"hlsUrl":"https://hls.ted.com/project_masters/12105/manifest.m3u8","speakers":{"nodes":[{"name":"Tim Cernak"}]}},"transcriptData":{}}}}
      </script></head><body></body></html>
      ''';
      final info = parseTedPageInfo(html);
      expect(info, isNotNull);
      expect(info!.hlsUrl, 'https://hls.ted.com/project_masters/12105/manifest.m3u8');
      expect(info.durationSec, 362);
      expect(info.title, 'Meet the chemists');
      expect(info.speakers, ['Tim Cernak']);
    });

    test('缺 __NEXT_DATA__ / 缺 hlsUrl 一律返回 null，不臆造地址', () {
      expect(parseTedPageInfo('<html>no data</html>'), isNull);
      expect(
        parseTedPageInfo('<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"videoData":{"title":"x"}}}}</script>'),
        isNull,
      );
    });
  });

  group('TED 官方 transcript → SRT', () {
    // TED cue 实测只有 time（起始毫秒）+ text，没有 end；结束时间必须推算。
    const td = {
      'translation': {
        'paragraphs': [
          {
            'cues': [
              {'text': 'I am a storyteller.', 'time': 0},
              {'text': 'And I would like\nto tell you', 'time': 2000},
              {'text': 'about the danger\nof the single story.', 'time': 5000},
            ],
          },
        ],
      },
    };

    test('结束时间取下一条 cue，末条用时长兜底；多行文本保留', () {
      final srt = tedTranscriptToSrt(td, fallbackEndMs: 8000);
      expect(srt, contains('1\n00:00:00,000 --> 00:00:02,000\nI am a storyteller.'));
      expect(srt, contains('2\n00:00:02,000 --> 00:00:05,000\nAnd I would like\nto tell you'));
      expect(srt, contains('3\n00:00:05,000 --> 00:00:08,000\nabout the danger\nof the single story.'));
    });

    test('缺 fallback 时末条给 3 秒最小显示窗，不出现 end<=start', () {
      final srt = tedTranscriptToSrt({
        'translation': {'paragraphs': [{'cues': [{'text': 'Solo', 'time': 1234}]}]},
      });
      expect(srt, contains('00:00:01,234 --> 00:00:04,234'));
    });

    test('无 translation / 空 cues 返回空串，不造 SRT', () {
      expect(tedTranscriptToSrt({}), '');
      expect(tedTranscriptToSrt({'translation': {'paragraphs': []}}), '');
      expect(tedTranscriptToSrt({'translation': {'paragraphs': [{'cues': []}]}}), '');
    });

    test('跨段落按 time 排序、零时长与重复 time 去重，序号连续', () {
      final srt = tedTranscriptToSrt({
        'translation': {
          'paragraphs': [
            {'cues': [
              {'text': 'later', 'time': 4000},
              {'text': 'dupe', 'time': 2000},
            ]},
            {'cues': [
              {'text': 'first', 'time': 1000},
              {'text': 'same', 'time': 2000},
            ]},
          ],
        },
      }, fallbackEndMs: 6000);
      expect(srt, contains('1\n00:00:01,000 --> 00:00:02,000\nfirst'));
      expect(srt, contains('2\n00:00:02,000 --> 00:00:04,000\ndupe'));
      expect(srt, contains('3\n00:00:04,000 --> 00:00:06,000\nlater'));
      expect(srt.contains('same'), false);
    });
  });

  group('HLS 主列表音轨选择', () {
    const master = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio0",NAME="low",LANGUAGE="en",DEFAULT=NO,CHANNELS="1",URI="index-f5-a1.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio0",NAME="medium",LANGUAGE="en",DEFAULT=YES,CHANNELS="2",URI="index-f8-a1.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio0",NAME="high",LANGUAGE="en",DEFAULT=NO,CHANNELS="2",URI="index-f12-a1.m3u8"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",LANGUAGE="en",NAME="English",AUTOSELECT=YES,URI="/project_masters/12105/subtitles/en.m3u8"
#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=557526,RESOLUTION=854x480,AUDIO="audio0",SUBTITLES="subs"
index-f9-v1.m3u8
#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=3000000,RESOLUTION=1920x1080,AUDIO="audio0",SUBTITLES="subs"
index-f12-v1.m3u8
''';

    test('视频变体取最高码率并返回它挂的 AUDIO 组', () {
      final v = selectHlsVideoVariant(master);
      expect(v, isNotNull);
      expect(v!.uri, 'index-f12-v1.m3u8');
      expect(v.audioGroup, 'audio0');
    });

    test('音轨优先取 DEFAULT=YES，且不把 SUBTITLES 当音轨', () {
      expect(selectHlsAudioUri(master, 'audio0'), 'index-f8-a1.m3u8');
    });

    test('无 DEFAULT 时取第一条同组音轨；组不匹配返回 null', () {
      const noDefault = '''
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a1",NAME="low",DEFAULT=NO,URI="lo.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a1",NAME="hi",DEFAULT=NO,URI="hi.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=100,AUDIO="a1"
v.m3u8
''';
      expect(selectHlsAudioUri(noDefault, 'a1'), 'lo.m3u8');
      expect(selectHlsAudioUri(noDefault, 'missing'), isNull);
      expect(selectHlsAudioUri('#EXTM3U\nindex.m3u8', null), isNull);
    });

    test('坏的 BANDWIDTH 不影响好变体；空主列表返回 null', () {
      final v = selectHlsVideoVariant('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=abc\nbad.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=900\ngood.m3u8\n');
      expect(v!.uri, 'good.m3u8');
      expect(selectHlsVideoVariant('#EXTM3U\n'), isNull);
    });
  });

  group('源码护栏（接线，非行为）', () {
    test('下载入口接 TED 分支，HLS 合并用双输入显式 map', () {
      final s = src('lib/download_service.dart');
      expect(s, contains("import 'package:engpro/ted_link.dart';"));
      expect(s, contains('isTedTalkUrl(url)'));
      expect(s, contains('_downloadTed('));
      expect(s, contains('selectHlsAudioUri('));
      expect(s, contains('-map 0:v'));
      expect(s, contains('-map 1:a'));
      expect(s, contains('-bsf:a aac_adtstoasc'));
      expect(s, contains('tedTranscriptToSrt('));
      expect(s, contains('subtitlePath:'));
      // UI 文案把 TED 列进支持范围（报告 D-2 要求）
      final sheet = src('lib/widgets/link_import_sheet.dart');
      expect(sheet, contains('TED 官方字幕'));
    });

    test('版本双源升到 v2.35.0+51（测试包，不动线上）', () {
      expect(src('pubspec.yaml'), contains('version: 2.35.0+51'));
      expect(src('lib/screens/settings_screen.dart'), contains('李武英语进阶 v2.35.0'));
    });
  });
}
