import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

class DictEntry {
  final String word;
  final String phonetic;
  final String definition;
  const DictEntry(this.word, this.phonetic, this.definition);
}

Map<String, dynamic> _decodeDict(String raw) => jsonDecode(raw) as Map<String, dynamic>;

/// 离线词典（ECDICT 精简版，约 2 万主词条 + 2.8 万变形映射）
class DictService {
  static Map<String, dynamic>? _dict;
  static Map<String, dynamic>? _vars;
  static bool _loading = false;

  static bool get ready => _dict != null;

  static Future<void> ensureLoaded() async {
    if (_dict != null || _loading) return;
    _loading = true;
    try {
      final raw = await rootBundle.loadString('assets/dict_v2.json');
      final data = await compute(_decodeDict, raw);
      _dict = (data['DICT'] as Map).cast<String, dynamic>();
      _vars = (data['VAR'] as Map).cast<String, dynamic>();
    } finally {
      _loading = false;
    }
  }

  static String _clean(String raw) {
    var w = raw.toLowerCase().trim();
    w = w.replaceAll(RegExp(r"^[^a-z]+"), '').replaceAll(RegExp(r"[^a-z']+$"), '');
    return w;
  }

  static DictEntry? _entry(String key, String original) {
    final d = _dict;
    if (d == null) return null;
    final e = d[key];
    if (e is Map) {
      return DictEntry(
        original,
        (e['p'] ?? '').toString(),
        (e['d'] ?? '').toString().replaceAll(r'\n', '\n'),
      );
    }
    return null;
  }

  /// 查词：直接命中 → 变形映射 → 规则去词尾
  static DictEntry? lookup(String raw) {
    final w = _clean(raw);
    if (w.isEmpty || _dict == null) return null;
    var hit = _entry(w, raw);
    if (hit != null) return hit;
    final v = _vars?[w];
    if (v is String) {
      hit = _entry(v, raw);
      if (hit != null) return hit;
    }
    // 规则回退
    final candidates = <String>[];
    if (w.endsWith('ies') && w.length > 4) candidates.add('${w.substring(0, w.length - 3)}y');
    if (w.endsWith('es') && w.length > 3) candidates.add(w.substring(0, w.length - 2));
    if (w.endsWith('s') && w.length > 2) candidates.add(w.substring(0, w.length - 1));
    if (w.endsWith('ied') && w.length > 4) candidates.add('${w.substring(0, w.length - 3)}y');
    if (w.endsWith('ed') && w.length > 3) {
      candidates.add(w.substring(0, w.length - 2));
      candidates.add(w.substring(0, w.length - 1));
    }
    if (w.endsWith('ing') && w.length > 4) {
      candidates.add(w.substring(0, w.length - 3));
      candidates.add('${w.substring(0, w.length - 3)}e');
    }
    if (w.endsWith('er') && w.length > 3) candidates.add(w.substring(0, w.length - 2));
    if (w.endsWith('est') && w.length > 4) candidates.add(w.substring(0, w.length - 3));
    for (final c in candidates) {
      hit = _entry(c, raw);
      if (hit != null) return hit;
      final vv = _vars?[c];
      if (vv is String) {
        hit = _entry(vv, raw);
        if (hit != null) return hit;
      }
    }
    return null;
  }
}
