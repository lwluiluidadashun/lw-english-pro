import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/tts_service.dart';

void main() {
  const voices = [
    {'name': 'Google US English', 'locale': 'en-US', 'quality': 'high', 'network_required': false},
    {'name': 'Google UK English Female', 'locale': 'en_GB', 'quality': 'high', 'network_required': false},
    {'name': 'Google UK English Male', 'locale': 'en-GB', 'quality': 'normal', 'network_required': true},
  ];

  test('按口音选到真正的英音语音，不被 en-US 混用', () {
    final uk = pickAccentVoice(voices, TtsAccent.uk);
    expect(uk, isNotNull);
    expect(uk!['name'], 'Google UK English Female');

    final us = pickAccentVoice(voices, TtsAccent.us);
    expect(us, isNotNull);
    expect(us!['name'], 'Google US English');
  });

  test('只有美音语音时不误选，交给上层提示用户装语音包', () {
    final uk = pickAccentVoice([
      {'name': 'Google US English', 'locale': 'en-US'},
    ], TtsAccent.uk);
    expect(uk, isNull);
  });

  test('locale 大小写和下划线写法都能匹配', () {
    final uk = pickAccentVoice([
      {'name': 'UK Voice', 'locale': 'EN_GB'},
    ], TtsAccent.uk);
    expect(uk, isNotNull);
    expect(normalizeLocale('EN_GB'), 'en-gb');
  });

  test('空列表和非 Map 条目不崩', () {
    expect(pickAccentVoice([], TtsAccent.us), isNull);
    expect(pickAccentVoice(['bad', 1, null], TtsAccent.us), isNull);
  });
}
