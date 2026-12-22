import 'dart:convert';
import 'dart:io';

import 'package:engpro/online_dict.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('在线词典 · 状态分类', () {
    test('未收录 / 限流 / 断网 三种提示文案互不相同', () {
      const notFound = OnlineDictResult(status: OnlineDictStatus.notFound);
      const limited = OnlineDictResult(status: OnlineDictStatus.rateLimited);
      const offline = OnlineDictResult(status: OnlineDictStatus.networkError);

      expect(notFound.userMessage, contains('未收录'));
      expect(limited.userMessage, contains('过于频繁'));
      expect(offline.userMessage, contains('网络不通'));
      // 三条文案必须各自可区分
      expect(notFound.userMessage, isNot(limited.userMessage));
      expect(limited.userMessage, isNot(offline.userMessage));
      expect(notFound.userMessage, isNot(offline.userMessage));
      // 都要提示离线释义仍可用
      expect(notFound.userMessage, contains('离线释义'));
      expect(limited.userMessage, contains('离线释义'));
      expect(offline.userMessage, contains('离线释义'));
    });

    test('hasData 判定：任一有内容即为有数据', () {
      expect(const OnlineDictResult().hasData, isFalse);
      expect(const OnlineDictResult(examples: [OnlineExample('a')]).hasData, isTrue);
      expect(const OnlineDictResult(chineseMeanings: ['x']).hasData, isTrue);
      expect(const OnlineDictResult(synonyms: ['y']).hasData, isTrue);
    });
  });

  group('在线词典 · 有道解析', () {
    late Map<String, dynamic> fixture;

    setUpAll(() {
      final f = File('test/fixtures_youdao.json');
      fixture = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    });

    test('解析真实有道响应：拿到例句、中文翻译与来源', () {
      final r = OnlineDictService.parseYoudao(fixture, 'relax');
      expect(r.status, OnlineDictStatus.ok);
      expect(r.examples, isNotEmpty);
      // 例句带中文翻译
      expect(r.examples.first.en, isNotEmpty);
      expect(r.examples.first.zh, isNotNull);
      // 来源标注（如《牛津词典》）
      expect(r.examples.any((e) => e.source != null && e.source!.isNotEmpty), isTrue);
      expect(r.sourceName, '有道词典');
    });

    test('解析真实有道响应：拿到中文释义与音标', () {
      final r = OnlineDictService.parseYoudao(fixture, 'relax');
      expect(r.chineseMeanings, isNotEmpty);
      expect(r.usPhonetic, isNotNull);
      expect(r.ukPhonetic, isNotNull);
    });

    test('input 不匹配时判为未收录（防止返回默认词）', () {
      final r = OnlineDictService.parseYoudao(fixture, 'abandon');
      expect(r.status, OnlineDictStatus.notFound);
      expect(r.hasData, isFalse);
    });

    test('input 为 null 时判为未收录', () {
      final bad = Map<String, dynamic>.from(fixture)..['input'] = 'null';
      final r = OnlineDictService.parseYoudao(bad, 'relax');
      expect(r.status, OnlineDictStatus.notFound);
    });

    test('非 Map 返回体判为未收录', () {
      final r = OnlineDictService.parseYoudao(['not', 'a', 'map'], 'relax');
      expect(r.status, OnlineDictStatus.notFound);
    });

    test('空响应体判为未收录', () {
      final r = OnlineDictService.parseYoudao(<String, dynamic>{}, 'relax');
      expect(r.status, OnlineDictStatus.notFound);
    });
  });

  group('在线词典 · free-dictionary 解析', () {
    test('解析真实结构：拿到例句与同义词', () {
      const data = [
        {
          'word': 'relax',
          'phonetic': '/rɪˈlæks/',
          'meanings': [
            {
              'partOfSpeech': 'verb',
              'definitions': [
                {'definition': 'To calm down.', 'example': 'to relax a rope or cord'},
                {'definition': 'To become loose.'},
              ],
              'synonyms': ['calm', 'unwind'],
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.status, OnlineDictStatus.ok);
      expect(r.examples.length, 1);
      expect(r.examples.first.en, 'to relax a rope or cord');
      expect(r.synonyms, contains('calm'));
      expect(r.usPhonetic, '/rɪˈlæks/');
    });

    test('无例句无同义词时判为未收录', () {
      const data = [
        {
          'word': 'x',
          'meanings': [
            {
              'definitions': [
                {'definition': 'no example here'}
              ]
            }
          ]
        }
      ];
      final r = OnlineDictService.parseFreeDict(data);
      expect(r.status, OnlineDictStatus.notFound);
    });

    test('非 List 返回体判为未收录', () {
      final r = OnlineDictService.parseFreeDict({'not': 'list'});
      expect(r.status, OnlineDictStatus.notFound);
    });
  });
}
