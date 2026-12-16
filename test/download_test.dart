import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/download_service.dart';

void main() {
  group('链接识别', () {
    test('分类', () {
      expect(DownloadService.isYouTube('https://www.youtube.com/watch?v=abc'), true);
      expect(DownloadService.isYouTube('https://youtu.be/abc'), true);
      expect(DownloadService.isBilibili('https://www.bilibili.com/video/BV1xx411c7mD'), true);
      expect(DownloadService.isBilibili('https://b23.tv/abc'), true);
      expect(DownloadService.isHlsUrl('https://x.com/a/index.m3u8?token=1'), true);
      expect(DownloadService.isDirectMedia('https://x.com/a/clip.MP4?x=1'), true);
      expect(DownloadService.isDirectMedia('https://x.com/page.html'), false);
    });

    test('抖音整段分享文字自动抠出网址', () {
      const share = '6.43 复制打开抖音，看看【死囚漫步的作品】你是如何掉入爱情陷阱的 爱是自身散发的不是别人给的... '
          'https://v.douyin.com/L9ngq3BLcHY/ g@o.Du :2pm 05/07 WMw:/';
      final url = DownloadService.extractUrlFromText(share);
      expect(url, 'https://v.douyin.com/L9ngq3BLcHY/');
      expect(DownloadService.isDouyin(url), true);
      expect(DownloadService.extractUrlFromText('https://x.com/a.mp4'), 'https://x.com/a.mp4');
      expect(DownloadService.extractUrlFromText('BV1xx411c7mD'), 'BV1xx411c7mD');
    });

    test('B站编号提取', () {
      expect(DownloadService.bilibiliIdFromUrl('https://www.bilibili.com/video/BV1xx411c7mD?p=2'), 'BV1xx411c7mD');
      expect(DownloadService.bilibiliIdFromUrl('https://m.bilibili.com/video/av170001'), 'av170001');
      expect(DownloadService.bilibiliIdFromUrl('https://b23.tv/xyz'), isNull);
    });
  });

  group('网页视频地址提取', () {
    test('og:video 优先于普通 video 标签', () {
      const html = '''
      <html><head>
      <meta property="og:title" content="Learn English &amp; Fun - Dailymotion">
      <meta content="https://cdn.example.com/og.mp4" property="og:video:secure_url">
      </head><body>
      <video src="/low/small.mp4"></video>
      </body></html>
      ''';
      final r = DownloadService.extractMediaFromHtml(html, 'https://www.example.com/watch/1');
      expect(r, isNotNull);
      expect(r!.url, 'https://cdn.example.com/og.mp4');
      expect(r.title, 'Learn English & Fun');
    });

    test('相对路径 video/source 与 JSON-LD contentUrl', () {
      const html = '''
      <html><head><title>My Video</title></head><body>
      <video controls><source src="/media/clip.mp4" type="video/mp4"></video>
      <script type="application/ld+json">{"@type":"VideoObject","contentUrl":"https:\\/\\/cdn.example.com\\/hd.webm"}</script>
      </body></html>
      ''';
      final r = DownloadService.extractMediaFromHtml(html, 'https://site.example.com/a/b');
      expect(r, isNotNull);
      expect(r!.url, 'https://site.example.com/media/clip.mp4');
      expect(r.title, 'My Video');
    });

    test('优先 mp4 而不是 m3u8；过滤图片和 blob', () {
      const html = '''
      <html><body>
      <img src="/x.jpg">
      <video src="blob:https://x/123"></video>
      <source src="https://cdn.example.com/master.m3u8">
      <a href="https://cdn.example.com/a.mp4">dl</a>
      <script>var u="https://cdn.example.com/b.mp4?t=1";</script>
      </body></html>
      ''';
      final r = DownloadService.extractMediaFromHtml(html, 'https://x.example.com/p');
      expect(r, isNotNull);
      expect(r!.url, 'https://cdn.example.com/a.mp4');
    });

    test('找不到返回 null', () {
      final r = DownloadService.extractMediaFromHtml('<html><body>hello</body></html>', 'https://x.com');
      expect(r, isNull);
    });

    test('HTML 实体解码', () {
      expect(DownloadService.decodeHtmlEntities('a&amp;b&#39;c&#x2F;d'), "a&b'c/d");
    });
  });

  group('B站字幕 JSON 转 SRT', () {
    test('正常转换并去掉标签', () {
      const json = '{"body":[{"from":1.2,"to":3.45,"content":"Hello <b>there</b>"},{"from":3.5,"to":5,"content":"Second &amp; line"},{"from":6,"to":7,"content":"  "}]}';
      final srt = DownloadService.subtitleJsonToSrt(json);
      expect(srt, contains('1\n00:00:01,200 --> 00:00:03,450\nHello there\n'));
      expect(srt, contains('2\n00:00:03,500 --> 00:00:05,000\nSecond &amp; line\n'));
      expect(srt, isNot(contains('\n3\n')));
    });

    test('超过一小时的时间格式', () {
      const json = '{"body":[{"from":3661.5,"to":3663,"content":"x"}]}';
      final srt = DownloadService.subtitleJsonToSrt(json);
      expect(srt, contains('01:01:01,500 --> 01:01:03,000'));
    });

    test('空字幕', () {
      expect(DownloadService.subtitleJsonToSrt('{"body":[]}').trim(), '');
    });
  });


  group('B站字幕轨挑选（匿名 dm/view 降级用）', () {
    test('英文人工轨优先于中文与AI轨', () {
      final subs = [
        {'lan': 'zh-CN', 'ai_status': 0, 'subtitle_url': 'https://x/zh'},
        {'lan': 'ai-zh', 'ai_status': 1, 'subtitle_url': 'https://x/aizh'},
        {'lan': 'en-US', 'ai_status': 0, 'subtitle_url': 'https://x/en'},
      ];
      final pick = DownloadService.pickBiliSubtitle(subs);
      expect(pick?['lan'], 'en-US');
    });

    test('同为英文时人工优先于AI', () {
      final subs = [
        {'lan': 'en-US', 'ai_status': 1, 'subtitle_url': 'https://x/enai'},
        {'lan': 'en-US', 'ai_status': 0, 'subtitle_url': 'https://x/enman'},
      ];
      expect(DownloadService.pickBiliSubtitle(subs)?['subtitle_url'], 'https://x/enman');
    });

    test('无英文时选中文人工轨', () {
      final subs = [
        {'lan': 'ai-zh', 'ai_status': 1, 'subtitle_url': 'https://x/aizh'},
        {'lan': 'zh-Hans', 'ai_status': 0, 'subtitle_url': 'https://x/zhhans'},
      ];
      expect(DownloadService.pickBiliSubtitle(subs)?['lan'], 'zh-Hans');
    });

    test('过滤掉 subtitle_url 为空的轨道', () {
      final subs = [
        {'lan': 'en-US', 'ai_status': 0, 'subtitle_url': ''},
        {'lan': 'zh-CN', 'ai_status': 0, 'subtitle_url': 'https://x/zh'},
      ];
      expect(DownloadService.pickBiliSubtitle(subs)?['lan'], 'zh-CN');
    });

    test('空列表或全无效返回 null', () {
      expect(DownloadService.pickBiliSubtitle([]), isNull);
      expect(DownloadService.pickBiliSubtitle([
        {'lan': 'en', 'subtitle_url': ''}
      ]), isNull);
    });

    test('实测12轨（含en-US）能挑出英文', () {
      final subs = ['zh-CN','zh-Hans','zh-Hant','zh-HK','en-US','ja','ko','de-DE','ru','iw','ca','ase']
          .map((l) => {'lan': l, 'ai_status': 0, 'subtitle_url': 'https://x/$l'}).toList();
      expect(DownloadService.pickBiliSubtitle(subs)?['lan'], 'en-US');
    });

    test('dm/view 接口路径与参数正确', () {
      final uri = DownloadService.biliDmViewUri(80433022, 137649199);
      expect(uri.host, 'api.bilibili.com');
      expect(uri.path, '/x/v2/dm/view');
      expect(uri.queryParameters['aid'], '80433022');
      expect(uri.queryParameters['oid'], '137649199');
      expect(uri.queryParameters['type'], '1');
    });
  });
}
