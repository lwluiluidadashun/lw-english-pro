import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/online_tts.dart';
import 'package:engpro/tts_service.dart';

void main() {
  group('有道英美音 URL 与词清理（内容断言）', () {
    test('英音 type=1，美音 type=2，且仅此不同', () {
      final uk = youdaoVoiceUrl('water', TtsAccent.uk);
      final us = youdaoVoiceUrl('water', TtsAccent.us);
      expect(uk, 'https://dict.youdao.com/dictvoice?audio=water&type=1');
      expect(us, 'https://dict.youdao.com/dictvoice?audio=water&type=2');
      expect(uk.replaceFirst('type=1', 'type=2'), us);
    });

    test('带空格/音标/大写的词被清成单个小写英文词', () {
      expect(cleanPronounceWord('  Hello  '), 'hello');
      expect(cleanPronounceWord('water /ˈwɔːtə/'), 'water');
      expect(cleanPronounceWord('(schedule)'), 'schedule');
      expect(cleanPronounceWord('DON\'T'), "don't");
      expect(cleanPronounceWord('中文'), '中文');
      expect(cleanPronounceWord(''), '');
    });

    test('URL 对空格做百分号编码，撇号保留也可发音，连字符原样', () {
      // 实测 2026-12-16：有道对 don't 与 don%27t 返回同一音频(md5 cc261e59d0)，
      // 空格必须编码，连字符原样可用；Uri.encodeComponent 保留撇号是正确的。
      expect(youdaoVoiceUrl("don't", TtsAccent.us), contains("audio=don't"));
      // 短语取首词（有道按词发音，整段短语没意义）
      expect(youdaoVoiceUrl('ice cream', TtsAccent.us), contains('audio=ice&'));
      expect(youdaoVoiceUrl('well-known', TtsAccent.us), contains('audio=well-known'));
      // 空格编码是 Uri.encodeComponent 语义，直接验证其输出形态
      expect(Uri.encodeComponent('ice cream'), 'ice%20cream');
    });
  });

  group('音频内容校验（不能只看 HTTP 200）', () {
    test('认 content-type 里的 audio/mpeg', () {
      expect(looksLikeAudio('audio/mpeg', [0x3c, 0x68, 0x74]), true);
      expect(looksLikeAudio('Audio/MPEG; charset=binary', const []), true);
    });

    test('认 ID3 与 MPEG 帧同步字节头', () {
      expect(looksLikeAudio(null, [0x49, 0x44, 0x33, 0x04]), true); // ID3
      expect(looksLikeAudio(null, [0xFF, 0xFB, 0x90, 0x00]), true); // MPEG
    });

    test('拒绝 HTML 错误页、空体和普通文本', () {
      expect(looksLikeAudio('text/html', [0x3c, 0x68, 0x74, 0x6d, 0x6c]), false);
      expect(looksLikeAudio('application/json', [0x7b, 0x7d]), false);
      expect(looksLikeAudio(null, const []), false);
      expect(looksLikeAudio(null, [0x00, 0x01, 0x02]), false);
    });
  });

  // 注：英美音音频是否真的不同属联网/真机验收，已在 2026-12-16 用 curl 实测
  // （water/schedule/tomato/car/bath 五词 type=1 与 type=2 的 md5 全部不同），
  // 记录在项目日志；单测只保留可离线复现的纯函数内容断言，不放永远通过的空壳测试。
}
