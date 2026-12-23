import 'dart:convert';

import 'package:http/http.dart' as http;

/// 在线查询结果状态（用于区分「未收录 / 限流 / 断网」）
enum OnlineDictStatus {
  ok, // 有数据
  notFound, // 词典未收录该词
  rateLimited, // 请求过于频繁，被限流
  networkError, // 网络不通 / 超时
  error, // 其他错误
}

/// v2.41.0：Free Dictionary 解析层的**收集上限**（同义词与反义词共用）。
///
/// ⚠ 为什么从 10 放大到 64（实测根因，2026-12-23）：
/// Free Dictionary 对 bad 返回 26 个反义词、**按字母序**排列，good 排第 11。
/// 旧的 10 条上限在**下游按词频排序之前**就把 good 砍掉了——
/// v2.40.0 只改了 `cleanOnlineAntonyms` 的排序口径，解析层没动，
/// 于是「good 仍然进不了图」，大哥真机复现反馈「为什么没有good」。
///
/// 这里收全（64 覆盖实测最大 26 且留足余量），**限量仍由下游负责**：
/// 语义图只取 3 个（`kOnlineAntonymMax`），弹窗词族组只取 8 个，
/// 展示层不会因多收而撑爆（v2.30.0 已踩过「全露＝界面撑爆」）。
const int kFreeDictCollectCap = 64;

/// 在线词典结果
class OnlineDictResult {
  final OnlineDictStatus status;
  final List<OnlineExample> examples;
  final List<String> synonyms;
  /// 反义词（v2.33.0 新增）。
  ///
  /// 来源：Free Dictionary API（dictionaryapi.dev），其数据源是 **Wiktionary（CC BY-SA 4.0）**。
  /// 该 API 的 antonyms **与 synonyms 在同一次响应里**，因此新增反义词
  /// **不增加任何网络请求、不增加 App 体积**。
  ///
  /// ⚠ 重要事实（实测，2026-12-21）：`meanings[i].antonyms` 的元素**形态不统一**——
  /// 同一个 API 里既可能是字符串（`'hot'`），也可能是对象（`{'word': 'hot'}`）。
  /// 解析必须兼容两种形态，否则会静默漏词或产出 `{word: hot}` 这种脏串。
  final List<String> antonyms;
  final List<String> chineseMeanings; // 中文释义（部分源提供）
  final String? usPhonetic;
  final String? ukPhonetic;
  final String sourceName; // 数据来源名，用于界面显示
  final String? message;

  const OnlineDictResult({
    this.status = OnlineDictStatus.ok,
    this.examples = const [],
    this.synonyms = const [],
    this.antonyms = const [],
    this.chineseMeanings = const [],
    this.usPhonetic,
    this.ukPhonetic,
    this.sourceName = '',
    this.message,
  });

  bool get hasData =>
      examples.isNotEmpty ||
      synonyms.isNotEmpty ||
      antonyms.isNotEmpty ||
      chineseMeanings.isNotEmpty;

  /// 用户可读的错误提示
  String get userMessage {
    switch (status) {
      case OnlineDictStatus.ok:
        return '在线词典暂无例句，可看下方离线释义';
      case OnlineDictStatus.notFound:
        return '在线词典未收录这个词，可看下方离线释义';
      case OnlineDictStatus.rateLimited:
        return '在线词典请求过于频繁（每小时限 450 次），稍后再试；离线释义不受影响';
      case OnlineDictStatus.networkError:
        return '网络不通，在线例句用不了；离线释义照常可用';
      case OnlineDictStatus.error:
        return message ?? '在线词典出错了，离线释义照常可用';
    }
  }
}

/// 一条例句（可含中文翻译）
class OnlineExample {
  final String en;
  final String? zh;
  final String? source; // 词典来源，如《牛津词典》
  const OnlineExample(this.en, [this.zh, this.source]);
}

/// 在线词典服务：两个数据源自动接力
///
/// 1. 有道词典（dict.youdao.com）——国内访问快、不限流、例句带中文翻译与词典来源标注
/// 2. Free Dictionary API（dictionaryapi.dev）——维基词典语料，免 Key，作为补充
class OnlineDictService {
  // ── v2.38.0：语义图自动拉反义词用的会话缓存 ──
  // 有道不提供反义词（实测响应里 antonym 出现 0 次），所以这里只走 Free Dictionary，
  // 比 fetch() 少一次请求。缓存只存成功结果；失败不缓存，下次可重试。
  static final Map<String, List<String>> _graphAntonymCache = <String, List<String>>{};
  static final Map<String, Future<List<String>>> _graphAntonymPending =
      <String, Future<List<String>>>{};

  /// 供语义图自动拉反义词：只拉 Free Dictionary，带会话缓存 + 并发去重。
  /// 断网/限流/未收录一律返回空列表——调用方据此静默降级，不影响离线图。
  static Future<List<String>> antonymsForGraph(String word) async {
    final w = word.trim().toLowerCase();
    if (w.isEmpty) return const <String>[];
    final cached = _graphAntonymCache[w];
    if (cached != null) return cached;
    final inflight = _graphAntonymPending[w];
    if (inflight != null) return inflight;
    final task = _fetchAntonymsOnly(w);
    _graphAntonymPending[w] = task;
    try {
      final result = await task;
      _graphAntonymCache[w] = result;
      return result;
    } finally {
      _graphAntonymPending.remove(w);
    }
  }

  static Future<List<String>> _fetchAntonymsOnly(String w) async {
    try {
      final r = await _fetchFreeDict(w);
      return List<String>.unmodifiable(r.antonyms);
    } catch (_) {
      return const <String>[];
    }
  }

  /// 查询在线例句：先有道后 free-dictionary，任一有数据即返回
  static Future<OnlineDictResult> fetch(String word) async {
    final w = word.trim().toLowerCase();
    if (w.isEmpty) {
      return const OnlineDictResult(status: OnlineDictStatus.notFound);
    }

    // 第一源：有道（国内快、例句带中文翻译）
    OnlineDictResult? primary;
    try {
      primary = await _fetchYoudao(w);
    } catch (_) {
      primary = null;
    }

    if (primary != null && primary.hasData) {
      // v2.33.0：有道只提供近义词/例句，**不提供反义词**（实测 API 响应里
      // antonym/反义 出现次数为 0）；反义词只在 Free Dictionary 里。
      // 有道命中时若仍不补拉 Free Dictionary，反义词就整个拿不到
      // ⇒ 这里在「有道没给反义词」时补拉一次；失败不影响主结果。
      if (primary.antonyms.isEmpty) {
        try {
          // _fetchFreeDict 内部已 try/catch，返回类型非空。
          final extra = await _fetchFreeDict(w);
          if (extra.antonyms.isNotEmpty) {
            return OnlineDictResult(
              status: primary.status,
              examples: primary.examples,
              synonyms: primary.synonyms,
              antonyms: extra.antonyms,
              chineseMeanings: primary.chineseMeanings,
              usPhonetic: primary.usPhonetic ?? extra.usPhonetic,
              ukPhonetic: primary.ukPhonetic ?? extra.ukPhonetic,
              sourceName: '${primary.sourceName} + ${extra.sourceName}',
            );
          }
        } catch (_) {
          // 补拉失败就只用有道的结果，不报错
        }
      }
      return primary;
    }

    // 第二源：free-dictionary
    OnlineDictResult? secondary;
    try {
      secondary = await _fetchFreeDict(w);
    } catch (_) {
      secondary = null;
    }

    if (secondary != null && secondary.hasData) {
      // 合并有道的中文释义（如果有）
      if (primary != null && primary.chineseMeanings.isNotEmpty) {
        return OnlineDictResult(
          status: secondary.status,
          examples: secondary.examples,
          synonyms: secondary.synonyms,
          antonyms: secondary.antonyms,
          chineseMeanings: primary.chineseMeanings,
          usPhonetic: secondary.usPhonetic ?? primary.usPhonetic,
          ukPhonetic: secondary.ukPhonetic ?? primary.ukPhonetic,
          sourceName: '${secondary.sourceName} + ${primary.sourceName}',
        );
      }
      return secondary;
    }

    // 两个源都没数据：优先返回更具体的错误
    if (primary != null &&
        primary.status != OnlineDictStatus.ok &&
        primary.status != OnlineDictStatus.notFound) {
      return primary;
    }
    if (secondary != null &&
        secondary.status != OnlineDictStatus.ok &&
        secondary.status != OnlineDictStatus.notFound) {
      return secondary;
    }
    if (primary != null) return primary;
    if (secondary != null) return secondary;
    return const OnlineDictResult(
      status: OnlineDictStatus.networkError,
      message: '两个在线词典源都没响应',
    );
  }

  // ---------------- 有道词典 ----------------

  static Future<OnlineDictResult> _fetchYoudao(String word) async {
    final uri = Uri.parse('https://dict.youdao.com/jsonapi'
        '?q=${Uri.encodeComponent(word)}'
        '&client=pc&key=EverEdit-Web&doctype=json&vendor=app&appVer=1.0.0');
    final resp = await http.get(uri, headers: {
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
    }).timeout(const Duration(seconds: 12));

    if (resp.statusCode == 429) {
      return const OnlineDictResult(status: OnlineDictStatus.rateLimited, sourceName: '有道词典');
    }
    if (resp.statusCode != 200) {
      return OnlineDictResult(
        status: OnlineDictStatus.error,
        sourceName: '有道词典',
        message: '有道词典返回 ${resp.statusCode}',
      );
    }

    final data = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
    return parseYoudao(data, word);
  }

  /// 解析有道返回体（抽出来便于单元测试）
  static OnlineDictResult parseYoudao(dynamic data, String word) {
    if (data is! Map) {
      return const OnlineDictResult(status: OnlineDictStatus.notFound, sourceName: '有道词典');
    }
    final map = data.cast<String, dynamic>();

    // 有道用 "null" 表示未收录；input 与请求词不一致说明查的不是这个词
    final input = (map['input'] ?? '').toString().trim().toLowerCase();
    if (input.isEmpty || input == 'null' || input != word) {
      return const OnlineDictResult(status: OnlineDictStatus.notFound, sourceName: '有道词典');
    }

    // 例句：普通例句 + 权威词典例句
    final examples = <OnlineExample>[];
    void collect(dynamic holder) {
      if (holder is! Map) return;
      final pairs = holder['sentence-pair'];
      if (pairs is! List) return;
      for (final p in pairs) {
        if (p is! Map) continue;
        final pm = p.cast<String, dynamic>();
        final en = (pm['sentence'] ?? '').toString().trim();
        if (en.isEmpty) continue;
        final zh = (pm['sentence-translation'] ?? '').toString().trim();
        final src = (pm['source'] ?? '').toString().trim();
        examples.add(OnlineExample(en, zh.isEmpty ? null : zh, src.isEmpty ? null : src));
        if (examples.length >= 8) return;
      }
    }

    collect(map['blng_sents_part']);
    if (examples.length < 8) collect(map['auth_sents_part']);

    // 中文释义
    final meanings = <String>[];
    final ec = map['ec'];
    if (ec is Map) {
      final ws = ec['word'];
      if (ws is List && ws.isNotEmpty && ws.first is Map) {
        final trs = (ws.first as Map)['trs'];
        if (trs is List) {
          for (final t in trs) {
            if (t is! Map) continue;
            final tr = t['tr'];
            if (tr is! List) continue;
            for (final x in tr) {
              if (x is! Map) continue;
              final l = x['l'];
              if (l is! Map) continue;
              final items = l['i'];
              if (items is List) {
                for (final it in items) {
                  final s = _wordOf(it);
                  if (s.isNotEmpty && !meanings.contains(s)) meanings.add(s);
                  if (meanings.length >= 6) break;
                }
              }
            }
            if (meanings.length >= 6) break;
          }
        }
      }
    }

    // 音标
    String? us, uk;
    if (ec is Map && ec['word'] is List && (ec['word'] as List).isNotEmpty) {
      final w0 = (ec['word'] as List).first;
      if (w0 is Map) {
        final u = (w0['usphone'] ?? '').toString();
        final k = (w0['ukphone'] ?? '').toString();
        if (u.isNotEmpty && u != 'null') us = u;
        if (k.isNotEmpty && k != 'null') uk = k;
      }
    }

    // 同义词
    final syns = <String>[];
    final syno = map['syno'];
    if (syno is Map) {
      final ws = syno['words'];
      if (ws is List) {
        for (final w1 in ws) {
          if (w1 is! Map) continue;
          final wm = w1.cast<String, dynamic>();
          final pos = (wm['pos'] ?? '').toString().trim();
          final trs = wm['trs'];
          if (trs is List) {
            for (final t in trs) {
              if (t is! Map) continue;
              final tm = t.cast<String, dynamic>();
              final tr = tm['tr'];
              if (tr is List) {
                for (final x in tr) {
                  if (x is! Map) continue;
                  final l = x['l'];
                  if (l is! Map) continue;
                  final items = l['i'];
                  if (items is List) {
                    for (final it in items) {
                      final s = _wordOf(it);
                      final label = pos.isEmpty ? s : '$pos. $s';
                      if (s.isNotEmpty && !syns.contains(label)) syns.add(label);
                      if (syns.length >= 8) break;
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    if (examples.isEmpty && meanings.isEmpty && syns.isEmpty) {
      return const OnlineDictResult(status: OnlineDictStatus.notFound, sourceName: '有道词典');
    }

    return OnlineDictResult(
      status: OnlineDictStatus.ok,
      examples: examples,
      synonyms: syns,
      chineseMeanings: meanings,
      usPhonetic: us,
      ukPhonetic: uk,
      sourceName: '有道词典',
    );
  }

  // ---------------- Free Dictionary API ----------------

  static Future<OnlineDictResult> _fetchFreeDict(String word) async {
    final uri = Uri.parse(
        'https://api.dictionaryapi.dev/api/v2/entries/en/${Uri.encodeComponent(word)}');
    final resp = await http.get(uri).timeout(const Duration(seconds: 10));

    if (resp.statusCode == 429) {
      return const OnlineDictResult(
          status: OnlineDictStatus.rateLimited, sourceName: 'Free Dictionary');
    }
    if (resp.statusCode == 404) {
      return const OnlineDictResult(
          status: OnlineDictStatus.notFound, sourceName: 'Free Dictionary');
    }
    if (resp.statusCode != 200) {
      return OnlineDictResult(
        status: OnlineDictStatus.error,
        sourceName: 'Free Dictionary',
        message: 'Free Dictionary 返回 ${resp.statusCode}',
      );
    }

    final data = jsonDecode(utf8.decode(resp.bodyBytes));
    return parseFreeDict(data);
  }

  /// 解析 free-dictionary 返回体（抽出来便于单元测试）
  static OnlineDictResult parseFreeDict(dynamic data) {
    if (data is! List) {
      return const OnlineDictResult(
          status: OnlineDictStatus.notFound, sourceName: 'Free Dictionary');
    }

    final examples = <OnlineExample>[];
    final syns = <String>[];
    final ants = <String>[];
    String? phonetic;
    for (final entry in data) {
      if (entry is! Map) continue;
      final em = entry.cast<String, dynamic>();
      final ph = (em['phonetic'] ?? '').toString();
      if (ph.isNotEmpty) phonetic ??= ph;
      final meanings = em['meanings'];
      if (meanings is! List) continue;
      for (final m in meanings) {
        if (m is! Map) continue;
        final mm = m.cast<String, dynamic>();
        final synsRaw = mm['synonyms'];
        if (synsRaw is List) {
          for (final s in synsRaw) {
            final t = _wordOf(s);
            // v2.41.0：同原先反义词同一个 10 条硬上限（同样是字母序截断，
            // 高频同义词在下游排序前就被丢掉）⇒ 一并放到 kFreeDictCollectCap。
            if (t.isNotEmpty && !syns.contains(t) && syns.length < kFreeDictCollectCap) {
              syns.add(t);
            }
          }
        }
        // v2.41.0：解析层收集上限 10 → 64。
        //
        // ⚠ 实测根因（2026-12-23）：Free Dictionary 对 bad 返回 26 个反义词，
        // **按字母序**排列，good 排第 11。原先解析层只收 10 个 ⇒ good
        // **在下游词频排序之前就已被丢弃**（压根没生成这条关系），
        // 下游再怎么按词频排序也救不回来。
        // v2.40.0 只改了下游排序口径（cleanOnlineAntonyms），没动这里的解析上限，
        // 于是「good 仍然进不了图」——大哥真机复现反馈「为什么没有good」。
        //
        // 解析层收全（上限放到 64，覆盖实测最大 26 且留足余量），
        // **限量仍然由下游负责**（语义图只取 3 个，见 kOnlineAntonymMax），
        // 展示层不会因多收而撑爆（v2.30.0 已踩过「全露＝界面撑爆」）。
        final antsRaw = mm['antonyms'];
        if (antsRaw is List) {
          for (final a in antsRaw) {
            final t = _wordOf(a);
            if (t.isNotEmpty && !ants.contains(t) && ants.length < kFreeDictCollectCap) {
              ants.add(t);
            }
          }
        }
        final defs = mm['definitions'];
        if (defs is! List) continue;
        for (final d in defs) {
          if (d is! Map) continue;
          final dm = d.cast<String, dynamic>();
          final ex = dm['example'];
          if (ex is String && ex.trim().isNotEmpty) {
            final t = ex.trim();
            if (!examples.any((e) => e.en == t)) examples.add(OnlineExample(t));
            if (examples.length >= 6) break;
          }
        }
      }
    }

    if (examples.isEmpty && syns.isEmpty && ants.isEmpty) {
      return const OnlineDictResult(
          status: OnlineDictStatus.notFound, sourceName: 'Free Dictionary');
    }

    return OnlineDictResult(
      status: OnlineDictStatus.ok,
      examples: examples,
      synonyms: syns,
      antonyms: ants,
      usPhonetic: phonetic,
      sourceName: 'Free Dictionary（维基词典）',
    );
  }

  /// 从 Free Dictionary 的一个词条元素里取出单词文本。
  ///
  /// ⚠ 实测该 API 的 `synonyms` / `antonyms` **元素形态不统一**：
  /// 同一接口里既可能是裸字符串（`'hot'`），也可能是对象（`{'word': 'hot'}`）。
  /// 旧代码用 `'$s'.trim()` 只对字符串正确，遇到对象会产出 `{word: hot}` 这种脏串
  /// 混进 chip 列表 ⇒ 这里统一兼容两种形态，**不允许脏串漏到界面上**。
  static String _wordOf(dynamic item) {
    if (item is String) return item.trim();
    if (item is Map) return (item['word'] ?? '').toString().trim();
    return '';
  }
}
