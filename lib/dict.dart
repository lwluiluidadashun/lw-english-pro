import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 词条（ECDICT 富字段）
class DictEntry {
  final String word;
  final String phonetic;
  final String translation; // 中文释义（多行，每行通常以词性开头）
  final String definition; // 英文释义
  final String exchange; // 词形变化原始串 p:abandoned/p:...
  final String tag; // 考试标签 zk gk cet4 cet6 ky toefl ielts gre
  final String pos; // 词性占比 n:96/v:4
  final int collins; // 柯林斯星级 1-5
  final bool oxford; // 牛津 3000
  final int freq; // 词频排名（越小越常用）

  const DictEntry({
    required this.word,
    this.phonetic = '',
    this.translation = '',
    this.definition = '',
    this.exchange = '',
    this.tag = '',
    this.pos = '',
    this.collins = 0,
    this.oxford = false,
    this.freq = 10000000,
  });

  factory DictEntry.fromMap(String word, Map e) {
    final cv = e['c'];
    final fv = e['f'];
    return DictEntry(
      word: word,
      phonetic: (e['p'] ?? '').toString(),
      translation: ((e['t'] ?? e['d']) ?? '').toString().replaceAll(r'\n', '\n'),
      definition: (e['e'] ?? '').toString(),
      exchange: (e['x'] ?? '').toString(),
      tag: (e['g'] ?? '').toString(),
      pos: (e['s'] ?? '').toString(),
      collins: cv is int ? cv : int.tryParse('${cv ?? ''}') ?? 0,
      oxford: e['o'] == 1 || e['o'] == true,
      freq: fv is int ? fv : 10000000,
    );
  }

  static const _tagNames = {
    'zk': '中考',
    'gk': '高考',
    'cet4': '四级',
    'cet6': '六级',
    'ky': '考研',
    'toefl': '托福',
    'ielts': '雅思',
    'gre': 'GRE',
  };

  /// 考试标签（中文）
  List<String> get examLabels {
    final out = <String>[];
    for (final t in tag.split(RegExp(r'\s+'))) {
      final n = _tagNames[t];
      if (n != null && !out.contains(n)) out.add(n);
    }
    return out;
  }

  static const _formNames = {
    'p': '过去式',
    'd': '过去分词',
    'i': '现在分词',
    '3': '第三人称单数',
    's': '复数',
    'r': '比较级',
    't': '最高级',
  };

  /// 词形变化（过去式/分词/复数...）
  List<MapEntry<String, String>> get forms {
    final out = <MapEntry<String, String>>[];
    for (final seg in exchange.split('/')) {
      final i = seg.indexOf(':');
      if (i <= 0) continue;
      final k = seg.substring(0, i).trim();
      final v = seg.substring(i + 1).trim();
      final n = _formNames[k];
      if (n != null && v.isNotEmpty && v != word) {
        out.add(MapEntry(n, v));
      }
    }
    return out;
  }

  static const _posNames = {
    'n': '名词',
    'v': '动词',
    'j': '形容词',
    'r': '副词',
    'm': '数词',
  };

  /// 词性占比
  List<MapEntry<String, int>> get posDist {
    final out = <MapEntry<String, int>>[];
    for (final seg in pos.split('/')) {
      final i = seg.indexOf(':');
      if (i <= 0) continue;
      final n = _posNames[seg.substring(0, i)];
      final v = int.tryParse(seg.substring(i + 1));
      if (n != null && v != null && v > 0) out.add(MapEntry(n, v));
    }
    out.sort((a, b) => b.value.compareTo(a.value));
    return out;
  }

  /// 中文释义行（有正式释义时去掉 [网络] 噪音行）
  List<String> get translationLines {
    final all = translation
        .split(RegExp(r'\r?\n'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final noWeb = all.where((s) => !s.startsWith('[网络]')).toList();
    return noWeb.isNotEmpty ? noWeb : all;
  }

  /// 英文释义行
  List<String> get definitionLines => definition
      .split(RegExp(r'\r?\n'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  /// 一句话释义（存进生词本用）
  String get primaryMeaning {
    var s = translationLines.take(2).map((l) => l.replaceAll(RegExp(r'\[[^\]]+\]'), '')).join('；').trim();
    if (s.length > 100) s = s.substring(0, 100);
    return s;
  }
}

/// 可在线下载的扩展词库包
class DictPack {
  final String id;
  final String name;
  final String desc;
  final String url;
  final double sizeMb;
  final int count;
  const DictPack({
    required this.id,
    required this.name,
    required this.desc,
    required this.url,
    required this.sizeMb,
    required this.count,
  });
  String get fileName => 'pack_$id.json';
}

Map<String, dynamic> _decodeTop(String raw) => jsonDecode(raw) as Map<String, dynamic>;

/// 离线词典：内置标准词库（约 5.8 万词条 + 887 短语）+ 可下载扩展词包
class DictService {
  static Map<String, dynamic>? _baseDict;
  static Map<String, dynamic>? _baseVar;
  static Map<String, dynamic>? _phrases;
  static Map<String, List<String>>? _phraseIndex;
  /// v2.41.0：搭配（短语）使用频率表：短语 → zipf 频率×100（越大越常用）。
  ///
  /// 为什么不用 ECDICT 的 f 字段：主词库 DICT 有 f（词频排名），
  /// 但**短语表 PH 的 f 全部是 10000000**（实测 887/887 一致）⇒ 短语本身无词频。
  /// 本表由构建期用 wordfreq 3.1.1 对 16498 条搭配算出（zipf 值 100% 有值）。
  static Map<String, int>? _phraseFreq;
  static Set<String>? _wordSet;
  static final Map<String, Map<String, dynamic>> _packDicts = {};
  static final Map<String, Map<String, dynamic>> _packVars = {};
  static Future<void>? _loadingFuture;

  static bool get ready => _baseDict != null;

  /// 在线词包清单（托管在 GitHub Releases）
  static const List<DictPack> packs = [
    DictPack(
      id: 'it',
      name: '计算机 / IT 词包',
      desc: '编程、网络、软件工程词汇（ECDICT [计] 标签）',
      url: 'https://github.com/lwluiluidadashun/lw-english-pro/releases/download/dictpacks-v1/pack_it.json',
      sizeMb: 0.83,
      count: 7219,
    ),
    DictPack(
      id: 'med',
      name: '医学词包',
      desc: '医学、生理、药学词汇（ECDICT [医] 标签）',
      url: 'https://github.com/lwluiluidadashun/lw-english-pro/releases/download/dictpacks-v1/pack_med.json',
      sizeMb: 5.37,
      count: 52706,
    ),
    DictPack(
      id: 'oral',
      name: '口语 / 俚语词包',
      desc: '口语、俚语、影视用语（ECDICT [口语][俚语][电影]）',
      url: 'https://github.com/lwluiluidadashun/lw-english-pro/releases/download/dictpacks-v1/pack_oral.json',
      sizeMb: 0.86,
      count: 3593,
    ),
  ];

  static Future<void> ensureLoaded() {
    final f = _loadingFuture ??= _load();
    return f;
  }

  // ───────────────── v2.32.0：形近易混词表（ECDICT resemble.txt）─────────────────
  // 与主词库**分开加载**：主词库是必需项（加载失败 = App 不可用），
  // 形近表是可选增强（加载失败只少一类关系，不影响其它功能）。
  static Map<String, dynamic>? _confusableWords;
  static Future<void>? _confusableFuture;

  static Future<void> ensureConfusableLoaded() {
    final f = _confusableFuture ??= _loadConfusable();
    return f;
  }

  static Future<void> _loadConfusable() async {
    try {
      final raw = await rootBundle.loadString('assets/semantic_graph/confusable.json');
      final data = await compute(_decodeTop, raw);
      _confusableWords = ((data['words'] ?? {}) as Map).cast<String, dynamic>();
    } catch (_) {
      _confusableFuture = null; // 失败允许重试
      _confusableWords = null;
    }
  }

  /// 形近易混词表：键为小写词，值为 `{g: 组词串, s: 摘要, n: {词: 辨析}}`。
  static Map<String, dynamic>? get confusableWords => _confusableWords;

  /// 形近易混词表覆盖的词数（用于「关于」页展示，避免用户误以为覆盖全库）。
  static int get confusableWordCount => _confusableWords?.length ?? 0;

  static Future<void> _load() async {
    try {
      final raw = await rootBundle.loadString('assets/dict_v3.json');
      final data = await compute(_decodeTop, raw);
      _baseDict = ((data['DICT'] ?? {}) as Map).cast<String, dynamic>();
      _baseVar = ((data['VAR'] ?? {}) as Map).cast<String, dynamic>();
      _phrases = ((data['PH'] ?? {}) as Map).cast<String, dynamic>();
      // v2.37.0：并入 open-learner-dict 的精选短语/搭配（CC BY-SA 4.0，独立包）。
      // 增量并入：旧 887 条原样保留；同键以新数据（人工审校、释义更准）覆盖。
      // 异常隔离：新包损坏/缺失时主词库照常可用，只是少了这批短语。
      try {
        final extraRaw = await rootBundle.loadString('assets/semantic_graph/collocations.json');
        final extra = jsonDecode(extraRaw) as Map<String, dynamic>;
        extra.forEach((String k, dynamic v) {
          if (v is Map) _phrases![k] = v.cast<String, dynamic>();
        });
      } catch (_) {
        // 新增短语包不可用时静默降级到原有 887 条，不阻断主词库加载。
      }
      _phraseIndex = {};
      for (final k in _phrases!.keys) {
        for (final w in k.toLowerCase().split(RegExp(r'\s+'))) {
          final list = _phraseIndex!.putIfAbsent(w, () => []);
          if (!list.contains(k)) list.add(k);
        }
      }
      // v2.41.0：搭配使用频率表（构建期用 wordfreq 算好）。
      // 缺失/损坏 ⇒ 静默降级为「无频率」，排序退回旧口径（不臆造数值、不阻断加载）。
      try {
        final freqRaw = await rootBundle.loadString('assets/semantic_graph/phrase_freq.json');
        final freqMap = jsonDecode(freqRaw) as Map<String, dynamic>;
        _phraseFreq = <String, int>{
          for (final e in freqMap.entries)
            if (e.value is int) e.key.toLowerCase(): e.value as int,
        };
      } catch (_) {
        _phraseFreq = null;
      }
      await _loadLocalPacks();
    } catch (e) {
      _loadingFuture = null; // 失败允许重试
      rethrow;
    }
  }

  static Future<Directory> _packDir() async {
    final d = await getApplicationSupportDirectory();
    final dir = Directory(p.join(d.path, 'dictpacks'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Map<String, dynamic> _deriveVars(Map<String, dynamic> dict) {
    final vars = <String, dynamic>{};
    for (final ent in dict.entries) {
      final v = ent.value;
      if (v is! Map) continue;
      final ex = v['x'];
      if (ex is! String || ex.isEmpty) continue;
      for (final seg in ex.split('/')) {
        final i = seg.indexOf(':');
        if (i <= 0) continue;
        final fv = seg.substring(i + 1).trim();
        if (fv.isNotEmpty && fv != ent.key && !fv.contains(' ') && !vars.containsKey(fv)) {
          vars[fv] = ent.key;
        }
      }
    }
    return vars;
  }

  static Future<void> _loadLocalPacks() async {
    try {
      final dir = await _packDir();
      for (final pack in packs) {
        final f = File(p.join(dir.path, pack.fileName));
        if (await f.exists()) {
          try {
            final raw = await f.readAsString();
            final data = await compute(_decodeTop, raw);
            final dict = ((data['DICT'] ?? {}) as Map).cast<String, dynamic>();
            _packDicts[pack.id] = dict;
            _packVars[pack.id] = _deriveVars(dict);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static int get baseWordCount => _baseDict?.length ?? 0;
  static int get phraseCount => _phrases?.length ?? 0;
  static int get totalWords => baseWordCount + _packDicts.values.fold<int>(0, (a, m) => a + m.length);
  static int get packWordCount => _packDicts.values.fold<int>(0, (a, m) => a + m.length);
  static Set<String> get installedPackIds => _packDicts.keys.toSet();

  // ───────────────── v2.31.0：语义图搜索放开到全量词库 ─────────────────
  //
  // 背景：语义图内容包只收了 12 个精图词，搜索框只搜这 12 个 ⇒ 搜 "good" 搜不到。
  // 现在放开到全量 58,261 词，让「搜别的词」这个最自然的用法可用。
  //
  // 性能实测（本机 Dart，词库 58,261 条已常驻内存）：
  //   全表 contains 扫描 ≈ 7 ms；首字母分桶后 ≈ 0.24 ms；
  //   构造 Set<String>(58k) ≈ 6 ms。
  // ⇒ 每次输入都扫一遍完全可接受，不需要额外索引结构。

  /// 词库全部词（用于前缀/子串搜索）。
  /// 已下载的扩展词包里的词也一并算进来。
  static List<String> get allWords {
    final out = <String>[];
    final seen = <String>{};
    final base = _baseDict?.keys ?? const <String>[];
    for (final k in base) {
      if (seen.add(k.toLowerCase())) out.add(k);
    }
    for (final d in _packDicts.values) {
      for (final k in d.keys) {
        if (seen.add(k.toLowerCase())) out.add(k);
      }
    }
    return out;
  }

  /// 词库里真实存在的词集合（推导层校验「这个词真的存在」用）。
  static Set<String>? get wordSet {
    if (_wordSet == null) {
      final s = <String>{};
      final base = _baseDict?.keys;
      if (base != null) {
        for (final k in base) {
          s.add(k.toLowerCase());
        }
      }
      for (final d in _packDicts.values) {
        for (final k in d.keys) {
          s.add(k.toLowerCase());
        }
      }
      _wordSet = s;
    }
    return _wordSet;
  }

  /// 按子串搜索词库里的词（离线，不联网）。
  ///
  /// - 大小写不敏感；输 "ove" 能命中 "movement"；
  /// - 结果按「词频排名升序」——越常用越靠前（ECDICT 的 f 字段，越小越常用）；
  /// - 命中数超过 [limit] 时按词频截断，**并在返回值里如实反映总数**由调用方决定是否提示；
  /// - 空查询返回空列表（不一次铺 5 万个词）。
  static List<String> searchWords(String query, {int limit = 50}) {
    final q = _clean(query);
    if (q.isEmpty || _baseDict == null || limit <= 0) return const <String>[];
    final hits = <MapEntry<String, int>>[];
    for (final e in _baseDict!.entries) {
      final k = e.key.toLowerCase();
      if (!k.contains(q)) continue;
      final fv = (e.value is Map) ? (e.value as Map)['f'] : null;
      hits.add(MapEntry(e.key, fv is int ? fv : 10000000));
    }
    hits.sort((MapEntry<String, int> a, MapEntry<String, int> b) {
      final c = a.value.compareTo(b.value);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
    return hits.take(limit).map((MapEntry<String, int> e) => e.key).toList(growable: false);
  }

  /// v2.40.0：查一个词的「词频排名」（ECDICT 的 f 字段，越小越常用）。
  ///
  /// - 词条不存在、或该词条没有 f 字段 ⇒ 返回 null（**不臆造数值**）；
  /// - 调用方据此按常用度排序（如在线反义词取前 N 个时让高频词优先）。
  /// - 词库未加载时同样返回 null，调用方需能处理「无词频」的降级路径。
  static int? frequencyRank(String raw) {
    final w = _clean(raw);
    if (w.isEmpty || _baseDict == null) return null;
    final e = _baseDict![w];
    if (e is Map) {
      final fv = e['f'];
      if (fv is int) return fv;
    }
    return null;
  }

  /// 词库里词的总数（搜索范围提示用，如「共 58261 个词」）。
  static int get searchableWordCount => _baseDict?.length ?? 0;

  /// 下载并安装扩展词包
  static Future<void> downloadPack(String id, {void Function(double)? onProgress}) async {
    final pack = packs.firstWhere((x) => x.id == id);
    final dir = await _packDir();
    final tmp = File(p.join(dir.path, '${pack.fileName}.part'));
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(pack.url));
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw Exception('下载失败（HTTP ${resp.statusCode}）');
      }
      final total = resp.contentLength != null && resp.contentLength! > 0
          ? resp.contentLength!
          : (pack.sizeMb * 1048576).round();
      var got = 0;
      final sink = tmp.openWrite();
      try {
        await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress?.call((got / total).clamp(0.0, 1.0));
        }
      } finally {
        await sink.close();
      }
      final raw = await tmp.readAsString();
      final data = await compute(_decodeTop, raw);
      final dict = ((data['DICT'] ?? {}) as Map).cast<String, dynamic>();
      if (dict.isEmpty) throw Exception('词包内容为空');
      final dst = File(p.join(dir.path, pack.fileName));
      if (await dst.exists()) await dst.delete();
      await tmp.rename(dst.path);
      _packDicts[id] = dict;
      _packVars[id] = _deriveVars(dict);
      onProgress?.call(1.0);
    } finally {
      client.close();
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  /// 删除已下载的词包
  static Future<void> removePack(String id) async {
    final dir = await _packDir();
    final f = File(p.join(dir.path, 'pack_$id.json'));
    if (await f.exists()) await f.delete();
    _packDicts.remove(id);
    _packVars.remove(id);
  }

  static String _clean(String raw) {
    var w = raw.toLowerCase().trim();
    w = w.replaceAll(RegExp(r"^[^a-z]+"), '').replaceAll(RegExp(r"[^a-z']+$"), '');
    return w;
  }

  static DictEntry? _entry(String key, String original) {
    final e = _baseDict?[key];
    if (e is Map) return DictEntry.fromMap(key, e);
    for (final d in _packDicts.values) {
      final pe = d[key];
      if (pe is Map) return DictEntry.fromMap(key, pe);
    }
    final ph = _phrases?[key];
    if (ph is Map) return DictEntry.fromMap(key, ph);
    return null;
  }

  static String? _varOf(String w) {
    final v = _baseVar?[w];
    if (v is String) return v;
    for (final d in _packVars.values) {
      final pv = d[w];
      if (pv is String) return pv;
    }
    return null;
  }

  /// 查词：直接命中 → 首字母大写 → 变形映射 → 规则去词尾
  static DictEntry? lookup(String raw) {
    final w = _clean(raw);
    if (w.isEmpty || _baseDict == null) return null;
    var hit = _entry(w, raw);
    if (hit != null) return hit;
    if (w.isNotEmpty) {
      final cap = w[0].toUpperCase() + w.substring(1);
      hit = _entry(cap, raw);
      if (hit != null) return hit;
    }
    final v = _varOf(w);
    if (v != null) {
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
      final vv = _varOf(c);
      if (vv != null) {
        hit = _entry(vv, raw);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  /// 包含该词的常用短语（内置短语库）
  ///
  /// v2.41.0：排序口径由「字母序」改为「**使用频率降序**」——
  /// 大哥要求「词组搭配最好排序为使用频率高的固定搭配在前，频率低的在后」。
  /// 旧口径下 `time` 的搭配前几名是 `about time / any time / big time / buy time…`
  /// （字母序靠前但都是低频搭配），真正高频的 `in time / on time` 排在 i/o 位，
  /// 在 11 节点上限里被截掉——这正是 v2.39.0「短搭配优先」也没解决的问题
  /// （短 ≠ 高频：`a convenient time` 也只有 2 词）。
  /// 现在按 wordfreq 的 zipf 频率排（构建期算好，见 _phraseFreq）。
  /// 无频率数据的搭配排到有频率之后（不臆造数值），同频率按字母序保证稳定。
  static List<DictEntry> relatedPhrases(String raw) {
    final w = _clean(raw);
    final idx = _phraseIndex;
    final ph = _phrases;
    if (idx == null || ph == null || w.isEmpty) return const [];
    final keys = idx[w] ?? const <String>[];
    final out = <DictEntry>[];
    for (final k in keys) {
      final e = ph[k];
      if (e is Map) out.add(DictEntry.fromMap(k, e));
    }
    out.sort((a, b) => _compareByPhraseFrequency(a.word, b.word));
    return out;
  }

  /// v2.41.0：查一个搭配的使用频率（zipf×100，越大越常用）；无此搭配返回 null。
  ///
  /// - 词频表缺失（资产损坏）或该搭配不在表内 ⇒ 返回 null（**不臆造数值**）；
  /// - 调用方据此把「有频率的」排在前面。
  static int? phraseFrequency(String raw) {
    final w = raw.trim().toLowerCase();
    if (w.isEmpty) return null;
    return _phraseFreq?[w];
  }

  /// v2.41.0：按搭配使用频率比较（降序）。
  ///
  /// - 双方都有频率 ⇒ 频率高的在前；
  /// - 只有一方有频率 ⇒ 有频率的在前（不把未知当成 0 去比，避免臆造）；
  /// - 双方都无频率 ⇒ 字母序（保证结果稳定可预期）。
  static int _compareByPhraseFrequency(String a, String b) {
    final fa = _phraseFreq?[a.trim().toLowerCase()];
    final fb = _phraseFreq?[b.trim().toLowerCase()];
    if (fa != null && fb != null) {
      final c = fb.compareTo(fa);
      if (c != 0) return c;
      return a.toLowerCase().compareTo(b.toLowerCase());
    }
    if (fa != null) return -1;
    if (fb != null) return 1;
    return a.toLowerCase().compareTo(b.toLowerCase());
  }

  /// 同根词 / 同词族：找共享词干的相关词（如 relax / relax / relaxation / relaxed）
  /// 做法：取词干（去常见后缀），在词库里找同词干的词条，按词频排序。
  ///
  /// ⚠ v2.31.0 记录：这里的「去后缀取词干」有缺陷——后缀表里 'd' 排在 'ness'/'ly' 之前，
  /// 导致 good 被切成 goo、study 被切成 stud，找不到 goodness/goodly/study。
  /// 语义图推导层因此**不复用本方法**，改用「正向枚举 + 词库存在性验证」
  /// （见 lib/semantic_graph_derived.dart）。本方法保持原样，避免影响词族分区的既有行为。
  static List<DictEntry> sameRoot(String raw) {
    final w = _clean(raw);
    if (w.isEmpty || _baseDict == null) return [];
    final root = _stemOf(w);
    if (root.length < 3) return [];

    // 收集候选：正序（root + 后缀）与逆序（词干在中间，如 re-lax）
    final cands = <String, int>{};

    void consider(String key) {
      if (key == w) return;
      final e = _entry(key, key);
      if (e == null) return;
      cands[key] = e.freq;
    }

    // 后缀派生：relaxed / relaxation / relaxing ...
    for (final suf in _suffixes) {
      consider('${root}$suf');
    }
    // 逆序派生：un-/re-/dis- 前缀
    for (final pre in const ['un', 're', 'dis', 'non', 'over', 'under']) {
      consider('$pre$root');
    }
    // 前缀相同：relaxed -> relaxed 里 stem = relax；若 stem 已等于 w，则再试加后缀的变体
    final stem = _stemOf(w);
    for (final suf in _suffixes) {
      consider('$stem$suf');
    }

    final out = <DictEntry>[];
    for (final key in cands.keys) {
      final e = _entry(key, key);
      if (e != null) out.add(e);
    }
    out.sort((a, b) => a.freq.compareTo(b.freq));
    return out.take(8).toList();
  }

  static const _suffixes = [
    'ed', 'ing', 'es', 's', 'd', 'ion', 'tion', 'ation', 'ions', 'ations',
    'ment', 'ments', 'ness', 'ity', 'ities', 'able', 'ible', 'ful', 'less',
    'ly', 'er', 'est', 'al', 'ic', 'ize', 'ise', 'ized', 'ised', 'izing',
    'ising', 'y', 'ance', 'ence', 'ant', 'ent',
  ];

  /// 粗略词干：剥离常见后缀（保留至少 3 个字符）
  static String _stemOf(String w) {
    for (final suf in _suffixes) {
      if (w.length - suf.length >= 3 && w.endsWith(suf)) {
        var s = w.substring(0, w.length - suf.length);
        // 双写辅音还原：running -> run
        if (s.length >= 2 &&
            s[s.length - 1] == s[s.length - 2] &&
            'bcdfglmnprt'.contains(s[s.length - 1])) {
          s = s.substring(0, s.length - 1);
        }
        // e 结尾还原：relaxed -> relax（handled by suffix 'ed' → relax）
        return s;
      }
    }
    return w;
  }
}
