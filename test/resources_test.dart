// 可达源常量测试：内置源只准用实测可达、匿名无签名的端点；不再有 11 条假书签。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/resources.dart';

void main() {
  test('内置 feed 端点只包含实测可达的 B站匿名接口', () {
    expect(kBuiltInFeedUrls.length, 2);
    for (final u in kBuiltInFeedUrls) {
      expect(u.startsWith('https://api.bilibili.com/x/web-interface/'), true,
          reason: '不是匿名可达端点: $u');
    }
    final joined = kBuiltInFeedUrls.join(' ');
    expect(joined.contains('youtube'), false);
    expect(joined.contains('ted.com'), false);
    expect(joined.contains('bbci.co.uk'), false);
    expect(joined.contains('acast'), false);
    expect(joined.contains('/wbi/'), false, reason: 'WBI 签名接口匿名会 -352');
    expect(joined.contains('/space/'), false, reason: '空间接口匿名会 -799');
  });

  test('请求头带浏览器 UA 与 Referer（自定义后缀会触发 -352 风控）', () {
    final ua = kBiliRequestHeaders['User-Agent'] ?? '';
    expect(ua.contains('Mozilla/5.0'), true);
    expect(ua.contains('EngPro'), false);
    expect(kBiliRequestHeaders['Referer'], 'https://www.bilibili.com/');
  });

  test('可达源说明只做文字说明，不带可点的假链接', () {
    expect(kReachableSources.isNotEmpty, true);
    for (final s in kReachableSources) {
      expect(s.name.isNotEmpty, true);
      expect(s.detail.isNotEmpty, true);
      expect(s.detail.contains('http://'), false);
      expect(s.detail.contains('https://'), false);
    }
  });

  test('开源资源说明点名真实存在的资源，且写明境外实测不可达', () {
    final joined = kOpenResourceNotes.join('\n');
    expect(joined, contains('LibriSpeech'));
    expect(joined, contains('LibriVox'));
    expect(joined, contains('Common Voice'));
    expect(joined, contains('awesome-english'));
    expect(joined, contains('不可达'));
  });
}
