import 'dart:convert';

import 'package:http/http.dart' as http;

/// 在线词典补充（free Dictionary API，无需 Key，联网时可用）
class OnlineSupplement {
  final List<String> examples;
  final List<String> synonyms;
  const OnlineSupplement({this.examples = const [], this.synonyms = const []});
}

class OnlineDict {
  /// 拉取英文例句与同义词；离线/超时抛异常由调用方提示
  static Future<OnlineSupplement> fetch(String word) async {
    final uri = Uri.parse('https://api.dictionaryapi.dev/api/v2/entries/en/${Uri.encodeComponent(word)}');
    final resp = await http.get(uri).timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) {
      throw Exception('在线词典未收录或网络不可用');
    }
    final data = jsonDecode(resp.body);
    final examples = <String>[];
    final synonyms = <String>[];
    if (data is List) {
      for (final entry in data) {
        if (entry is! Map) continue;
        final meanings = entry['meanings'];
        if (meanings is! List) continue;
        for (final m in meanings) {
          if (m is! Map) continue;
          final syns = m['synonyms'];
          if (syns is List) {
            for (final s in syns) {
              final t = '$s'.trim();
              if (t.isNotEmpty && !synonyms.contains(t) && synonyms.length < 12) synonyms.add(t);
            }
          }
          final defs = m['definitions'];
          if (defs is! List) continue;
          for (final d in defs) {
            if (d is! Map) continue;
            final ex = d['example'];
            if (ex is String && ex.trim().isNotEmpty) {
              final t = ex.trim();
              if (!examples.contains(t) && examples.length < 6) examples.add(t);
            }
          }
        }
      }
    }
    return OnlineSupplement(examples: examples, synonyms: synonyms);
  }
}
