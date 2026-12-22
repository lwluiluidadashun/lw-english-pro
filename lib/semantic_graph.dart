// 局部语义图（只读内容包）的解析、校验与展示辅助。
// 校验规则只在本文件定义一份：App 与 tool/semantic_graph/validate_graph.dart 共用。
// 纯 Dart，不依赖 Flutter，便于电脑端 CLI 直接用 dart run 执行。

import 'dart:convert';
import 'dart:math' as math;

const String kSemanticGraphSchemaVersion = '1.0';
const int kSemanticGraphMaxNodes = 12;
const int kSemanticRelationMinWeight = 1;
const int kSemanticRelationMaxWeight = 100;

const List<String> kSemanticRelationTypes = <String>[
  'synonym',
  'related',
  'contrast',
  'word_family',
  'confusable',
  'collocation',
];

const Map<String, String> _kRelationLabels = <String, String>{
  'synonym': '近义',
  'related': '相关',
  'contrast': '对照',
  'word_family': '词族',
  'confusable': '易混',
  'collocation': '搭配',
};

const Map<String, String> _kRelationColors = <String, String>{
  'synonym': 'blue',
  'related': 'grey',
  'contrast': 'purple',
  'word_family': 'green',
  'confusable': 'red',
  'collocation': 'orange',
};

const Set<String> _kReviewStatuses = <String>{'pending', 'approved', 'rejected'};

// ─────────────────────── v2.30.0：扩词后的「找得到」配套 ───────────────────────
//
// 背景：v2.28.0 收录 6 词，v2.30.0 扩到 12 词；大哥问「多了会怎样，要不要加个搜索框」。
// 答案：运行时性能不变（按词读单个 asset，内存只持有一张图），但 **UI 会失控**——
//   词条弹窗里的已收录词是无上限全量 Wrap，词一多就把弹窗撑爆。
// 于是定两条配套规则：
//   ① 一处直接列出的词最多 kGraphWordChipLimit 个，超出的靠搜索找（不静默丢掉，
//      要明确告诉用户「还有 N 个词，去搜索」）。
//   ② 搜索只搜「有图的词」（索引里的词），不搜全量词库——
//      搜到一个没有内容包的词、点进去显示「本词暂无内容包」＝又一次「功能不存在」。
//
// 纯函数放在本文件：App 与 CLI 共用一份，行为可单测，不依赖 Flutter。

/// 一处直接列出（芯片行）最多显示多少个收录词。
/// 超出部分靠搜索框找——避免词条弹窗 / 设置页被几十个芯片撑爆。
const int kGraphWordChipLimit = 8;

/// 按查询串过滤收录词（v2.30.0 搜索框用）。
///
/// - 空串（或全空白）返回全量，不丢词；
/// - 大小写不敏感；
/// - 子串匹配（输 "ove" 能命中 "movement"）；
/// - 无匹配返回空列表，**不回落成全量**——否则用户以为搜索没生效；
/// - 不就地修改传入的列表。
List<String> filterGraphWords(List<String> words, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return List<String>.from(words);
  return words.where((String w) => w.toLowerCase().contains(q)).toList(growable: false);
}

// 一条校验问题：精确到 JSON 路径（第几条 + 字段）、期望值、实际值。
class SemanticGraphIssue {
  const SemanticGraphIssue({
    required this.path,
    required this.message,
    required this.expected,
    required this.actual,
  });

  final String path;
  final String message;
  final String expected;
  final String actual;

  @override
  String toString() => '$path：$message（期望：$expected；实际：$actual）';
}

class SemanticWord {
  const SemanticWord({
    required this.word,
    required this.phoneticUk,
    required this.phoneticUs,
    required this.pos,
    required this.briefMeaning,
    required this.tags,
    required this.senseScope,
    required this.reviewStatus,
    required this.manualDraft,
    required this.source,
    required this.license,
    this.reviewedBy = '',
    this.reviewedAt = '',
  });

  final String word;
  final String phoneticUk;
  final String phoneticUs;
  final List<String> pos;
  final String briefMeaning;
  final List<String> tags;
  final String senseScope;
  final String reviewStatus;
  final bool manualDraft;
  final String source;
  final String license;

  /// 核验留痕（v2.28.0）：人工核验人/核验日期。approved 必须有，否则校验报错。
  final String reviewedBy;
  final String reviewedAt;
}

class SemanticRelation {
  const SemanticRelation({
    required this.relId,
    required this.target,
    required this.type,
    required this.weight,
    required this.targetGloss,
    required this.senseScope,
    required this.reviewStatus,
    required this.manualDraft,
    required this.source,
    required this.license,
    required this.note,
    this.reviewedBy = '',
    this.reviewedAt = '',
  });

  final String relId;
  final String target;
  final String type;
  final int weight;
  final String targetGloss;
  final String senseScope;
  final String reviewStatus;
  final bool manualDraft;
  final String source;
  final String license;
  final String note;

  /// 核验留痕（v2.28.0）
  final String reviewedBy;
  final String reviewedAt;
}

class SemanticDistinctionPoint {
  const SemanticDistinctionPoint({
    required this.title,
    required this.detail,
    required this.example,
  });

  final String title;
  final String detail;
  final String example;
}

class SemanticDistinction {
  const SemanticDistinction({
    required this.id,
    required this.title,
    required this.words,
    required this.points,
    required this.status,
    required this.manualDraft,
    required this.source,
    required this.license,
    this.reviewedBy = '',
    this.reviewedAt = '',
  });

  final String id;
  final String title;
  final List<String> words;
  final List<SemanticDistinctionPoint> points;
  final String status;
  final bool manualDraft;
  final String source;
  final String license;

  /// 核验留痕（v2.28.0）
  final String reviewedBy;
  final String reviewedAt;
}

class SemanticGraphUiHint {
  const SemanticGraphUiHint({
    required this.layout,
    required this.defaultCenter,
    required this.maxNodes,
    required this.showPendingBadge,
    required this.pendingBadgeText,
  });

  final String layout;
  final String defaultCenter;
  final int maxNodes;
  final bool showPendingBadge;
  final String pendingBadgeText;
}

class SemanticGraph {
  const SemanticGraph({
    required this.schemaVersion,
    required this.generatedAt,
    required this.note,
    required this.word,
    required this.relations,
    required this.distinctions,
    required this.uiHint,
  });

  final String schemaVersion;
  final String generatedAt;
  final String note;
  final SemanticWord word;
  final List<SemanticRelation> relations;
  final List<SemanticDistinction> distinctions;
  final SemanticGraphUiHint uiHint;
}

class SemanticGraphParseResult {
  const SemanticGraphParseResult({required this.graph, required this.issues});

  final SemanticGraph? graph;
  final List<SemanticGraphIssue> issues;

  bool get ok => graph != null && issues.isEmpty;
}

// 展示切片：按 weight 降序（大在前）排序，并受总节点上限截断（含中心节点）。
class SemanticGraphDisplaySlice {
  const SemanticGraphDisplaySlice({required this.visible, required this.hiddenCount});

  final List<SemanticRelation> visible;
  final int hiddenCount;
}

String semanticRelationLabel(String type) => _kRelationLabels[type] ?? type;

String semanticRelationColorName(String type) => _kRelationColors[type] ?? 'grey';

/// 截断时返回的 `hiddenCount` 必须由 UI 显式展示（如「还有 N 条未展示」），
/// 不允许静默丢弃超过节点上限的关系。
SemanticGraphDisplaySlice sliceRelationsForDisplay(
  List<SemanticRelation> relations, {
  int maxNodes = kSemanticGraphMaxNodes,
}) {
  final sorted = List<SemanticRelation>.of(relations);
  sorted.sort((a, b) {
    final byWeight = b.weight.compareTo(a.weight);
    if (byWeight != 0) return byWeight;
    final byType = kSemanticRelationTypes.indexOf(a.type).compareTo(kSemanticRelationTypes.indexOf(b.type));
    if (byType != 0) return byType;
    return a.relId.compareTo(b.relId);
  });
  final limit = maxNodes - 1;
  if (limit <= 0) {
    return SemanticGraphDisplaySlice(visible: const <SemanticRelation>[], hiddenCount: sorted.length);
  }
  if (sorted.length <= limit) {
    return SemanticGraphDisplaySlice(visible: List<SemanticRelation>.unmodifiable(sorted), hiddenCount: 0);
  }
  return SemanticGraphDisplaySlice(
    visible: List<SemanticRelation>.unmodifiable(sorted.take(limit)),
    hiddenCount: sorted.length - limit,
  );
}

// 语义图内容包（v2.28.0 起为多词）：
//   · index.json 登记「词 → 图文件」的映射，运行时按词查表，加词 = 加 JSON + 改 index 一行；
//   · assets/semantic_graph/<word>_graph.json 是各词的关系图内容包（只读离线）。
// 保留 kSemanticGraphSampleAsset/Word 作为 P0 单词口径的向后兼容常量（不再被 UI 依赖）。
const String kSemanticGraphIndexAsset = 'assets/semantic_graph/index.json';
const String kSemanticGraphSampleAsset = 'assets/semantic_graph/effect_graph.json';
const String kSemanticGraphSampleWord = 'effect';

/// 索引里的一条登记：词 → 资产文件路径。
class SemanticGraphIndexEntry {
  const SemanticGraphIndexEntry({
    required this.word,
    required this.assetPath,
  });

  final String word;
  final String assetPath;
}

class SemanticGraphIndex {
  const SemanticGraphIndex({required this.entries});

  final List<SemanticGraphIndexEntry> entries;

  /// 按词取登记（大小写不敏感）；未收录返回 null —— 不臆造路径。
  SemanticGraphIndexEntry? entryFor(String word) {
    final target = word.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final e in entries) {
      if (e.word.toLowerCase() == target) return e;
    }
    return null;
  }

  /// 全部登记词（按登记顺序）。
  List<String> get words => entries.map((SemanticGraphIndexEntry e) => e.word).toList(growable: false);
}

class SemanticGraphIndexParseResult {
  const SemanticGraphIndexParseResult({this.index, this.issues = const <SemanticGraphIssue>[]});

  final SemanticGraphIndex? index;
  final List<SemanticGraphIssue> issues;

  bool get ok => index != null && issues.isEmpty;
}

/// 解析 index.json：登记「词 → 资产路径」。
/// 只读离线内容包，不联网、不生成。
SemanticGraphIndexParseResult parseSemanticGraphIndex(String raw) {
  final issues = <SemanticGraphIssue>[];
  void add(String path, String message, String expected, Object? actual) {
    issues.add(SemanticGraphIssue(
      path: path,
      message: message,
      expected: expected,
      actual: describeSemanticValue(actual),
    ));
  }

  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (e) {
    add('\$', 'JSON 解析失败', '合法 JSON', '$e');
    return SemanticGraphIndexParseResult(issues: issues);
  }
  if (decoded is! Map) {
    add('\$', '索引根必须是对象', 'JSON 对象', describeSemanticValue(decoded));
    return SemanticGraphIndexParseResult(issues: issues);
  }
  final map = decoded as Map<String, dynamic>;
  if (!map.containsKey('schema_version')) {
    add('schema_version', '缺少必填字段', '存在', '缺失');
  } else if (map['schema_version'] != '1.0') {
    add('schema_version', 'schema_version 必须为 1.0', '1.0', describeSemanticValue(map['schema_version']));
  }
  if (!map.containsKey('graphs')) {
    add('graphs', '缺少必填字段', '存在', '缺失');
    return SemanticGraphIndexParseResult(issues: issues);
  }
  final rawGraphs = map['graphs'];
  if (rawGraphs is! Map) {
    add('graphs', 'graphs 必须是对象', 'JSON 对象', describeSemanticValue(rawGraphs));
    return SemanticGraphIndexParseResult(issues: issues);
  }
  final entries = <SemanticGraphIndexEntry>[];
  final seen = <String>{};
  rawGraphs.forEach((Object? k, Object? v) {
    final word = (k as String).trim();
    if (word.isEmpty) {
      add('graphs', '词不能为空', '非空字符串', '空');
      return;
    }
    final lw = word.toLowerCase();
    if (!seen.add(lw)) {
      add('graphs.$word', '词重复登记', '唯一', word);
      return;
    }
    if (v is! String || v.trim().isEmpty) {
      add('graphs.$word', '资产路径必须是非空字符串', '非空字符串', describeSemanticValue(v));
      return;
    }
    entries.add(SemanticGraphIndexEntry(word: word, assetPath: v.trim()));
  });
  if (entries.isEmpty) {
    add('graphs', '索引为空', '至少 1 个词', '空');
  }
  if (issues.isNotEmpty) {
    return SemanticGraphIndexParseResult(issues: issues);
  }
  return SemanticGraphIndexParseResult(index: SemanticGraphIndex(entries: entries));
}

// 逻辑画布坐标（与原型一致）：CustomPaint 按实际宽度等比缩放。
const double kSemanticGraphCanvasWidth = 360;
const double kSemanticGraphCanvasHeight = 380;
const double kSemanticGraphCenterX = 180;
const double kSemanticGraphCenterY = 190;
const double kSemanticGraphCenterRadius = 46;
const double kSemanticGraphChipHeight = 34;
const double kSemanticGraphChipGap = 4;

/// 找到包含该词的辨析卡片（大小写不敏感）；没有样例返回 null，不臆造。
SemanticDistinction? findSemanticDistinctionForWord(SemanticGraph graph, String word) {
  final target = word.trim().toLowerCase();
  if (target.isEmpty) return null;
  for (final d in graph.distinctions) {
    for (final w in d.words) {
      if (w.trim().toLowerCase() == target) return d;
    }
  }
  return null;
}

/// 节点 chip 宽度（逻辑坐标）：按标签长度估算，夹在 72–128 之间，长搭配也不溢出画布。
double semanticNodeChipWidth(String label) {
  final raw = 24 + 6.4 * label.trim().length;
  if (raw < 72) return 72;
  if (raw > 128) return 128;
  return raw;
}

class SemanticNodeBox {
  const SemanticNodeBox({
    required this.relation,
    required this.centerX,
    required this.centerY,
    required this.width,
    required this.height,
  });

  final SemanticRelation relation;
  final double centerX;
  final double centerY;
  final double width;
  final double height;

  double get left => centerX - width / 2;
  double get top => centerY - height / 2;
  double get right => centerX + width / 2;
  double get bottom => centerY + height / 2;
}

class SemanticGraphLayout {
  const SemanticGraphLayout({
    required this.nodes,
    required this.centerX,
    required this.centerY,
    required this.centerRadius,
  });

  final List<SemanticNodeBox> nodes;
  final double centerX;
  final double centerY;
  final double centerRadius;
}

/// 固定中心 + 环形布局（纯函数、确定性）：先按角度放到环上，再做有限次
/// 斥力松弛（中心避让 + 两两不重叠 + 画布边界），保证节点不重叠到看不清。
SemanticGraphLayout layoutSemanticGraphRing(List<SemanticRelation> visible) {
  final n = visible.length;
  const cx = kSemanticGraphCenterX;
  const cy = kSemanticGraphCenterY;
  const cr = kSemanticGraphCenterRadius;
  const h = kSemanticGraphChipHeight;
  const gap = kSemanticGraphChipGap;
  const pad = 2.0;
  const minGapFromCenter = cr + 8;

  final xs = List<double>.filled(n, 0);
  final ys = List<double>.filled(n, 0);
  final ws = List<double>.filled(n, 0);

  for (var i = 0; i < n; i++) {
    final angle = (-90 + i * 360.0 / n) * math.pi / 180.0;
    xs[i] = cx + 120 * math.cos(angle);
    ys[i] = cy + 130 * math.sin(angle);
    ws[i] = semanticNodeChipWidth(visible[i].target);
  }

  for (var iter = 0; iter < 240; iter++) {
    var moved = false;

    // 1) 不与中心圆重叠：沿中心 → 节点方向推开
    for (var i = 0; i < n; i++) {
      final l = xs[i] - ws[i] / 2;
      final r = xs[i] + ws[i] / 2;
      final t = ys[i] - h / 2;
      final b = ys[i] + h / 2;
      final nx = cx < l ? l : (cx > r ? r : cx);
      final ny = cy < t ? t : (cy > b ? b : cy);
      final d = math.sqrt((nx - cx) * (nx - cx) + (ny - cy) * (ny - cy));
      if (d < minGapFromCenter) {
        final vx = xs[i] - cx;
        final vy = ys[i] - cy;
        final len = math.sqrt(vx * vx + vy * vy);
        if (len > 0) {
          final push = (minGapFromCenter - d) * 0.5 + 0.5;
          xs[i] += vx / len * push;
          ys[i] += vy / len * push;
          moved = true;
        }
      }
    }

    // 2) 节点两两不重叠：沿重叠较小的轴各推开一半
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        final ox = math.min(xs[i] + ws[i] / 2, xs[j] + ws[j] / 2) -
            math.max(xs[i] - ws[i] / 2, xs[j] - ws[j] / 2) +
            gap;
        final oy = math.min(ys[i] + h / 2, ys[j] + h / 2) -
            math.max(ys[i] - h / 2, ys[j] - h / 2) +
            gap;
        if (ox > 0 && oy > 0) {
          if (ox < oy) {
            final s = xs[i] < xs[j] ? 1.0 : -1.0;
            xs[i] -= s * ox / 2;
            xs[j] += s * ox / 2;
          } else {
            final s = ys[i] < ys[j] ? 1.0 : -1.0;
            ys[i] -= s * oy / 2;
            ys[j] += s * oy / 2;
          }
          moved = true;
        }
      }
    }

    // 3) 夹回画布内
    for (var i = 0; i < n; i++) {
      final l = xs[i] - ws[i] / 2;
      final r = xs[i] + ws[i] / 2;
      final t = ys[i] - h / 2;
      final b = ys[i] + h / 2;
      if (l < pad) xs[i] += pad - l;
      if (r > kSemanticGraphCanvasWidth - pad) xs[i] -= r - (kSemanticGraphCanvasWidth - pad);
      if (t < pad) ys[i] += pad - t;
      if (b > kSemanticGraphCanvasHeight - pad) ys[i] -= b - (kSemanticGraphCanvasHeight - pad);
    }

    if (!moved) break;
  }

  return SemanticGraphLayout(
    nodes: List<SemanticNodeBox>.unmodifiable(<SemanticNodeBox>[
      for (var i = 0; i < n; i++)
        SemanticNodeBox(
          relation: visible[i],
          centerX: xs[i],
          centerY: ys[i],
          width: ws[i],
          height: h,
        ),
    ]),
    centerX: cx,
    centerY: cy,
    centerRadius: cr,
  );
}

/// 命中检测：逻辑坐标落进哪个节点（含 4px 触控容差）；空白返回 null。
SemanticRelation? semanticRelationAt(SemanticGraphLayout layout, double x, double y) {
  const slop = 4.0;
  for (final box in layout.nodes) {
    if (x >= box.left - slop &&
        x <= box.right + slop &&
        y >= box.top - slop &&
        y <= box.bottom + slop) {
      return box.relation;
    }
  }
  return null;
}

bool semanticCenterAt(SemanticGraphLayout layout, double x, double y) {
  final dx = x - layout.centerX;
  final dy = y - layout.centerY;
  return dx * dx + dy * dy <= layout.centerRadius * layout.centerRadius;
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map) {
    return value.map<String, dynamic>((Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v));
  }
  return null;
}

bool _isNonEmptyString(Object? value) => value is String && value.trim().isNotEmpty;

String describeSemanticValue(Object? value) {
  if (value == null) return 'null';
  if (value is String) return '"$value"';
  if (value is Map) return 'JSON 对象';
  if (value is List) return 'JSON 数组';
  return value.toString();
}

SemanticGraphParseResult parseSemanticGraph(String raw) {
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (e) {
    return SemanticGraphParseResult(
      graph: null,
      issues: <SemanticGraphIssue>[
        SemanticGraphIssue(
          path: r'$',
          message: 'JSON 解析失败',
          expected: '合法 JSON',
          actual: e.message,
        ),
      ],
    );
  }
  final issues = validateSemanticGraphMap(decoded);
  if (issues.isNotEmpty) {
    return SemanticGraphParseResult(graph: null, issues: List<SemanticGraphIssue>.unmodifiable(issues));
  }
  final map = _asMap(decoded);
  if (map == null) {
    return SemanticGraphParseResult(
      graph: null,
      issues: const <SemanticGraphIssue>[
        SemanticGraphIssue(path: r'$', message: '顶层必须是 JSON 对象', expected: 'JSON 对象', actual: '其他类型'),
      ],
    );
  }
  return SemanticGraphParseResult(graph: _buildGraph(map), issues: const <SemanticGraphIssue>[]);
}

List<SemanticGraphIssue> validateSemanticGraphMap(Object? root) {
  final issues = <SemanticGraphIssue>[];
  void add(String path, String message, String expected, Object? actual, {bool quote = true}) {
    issues.add(SemanticGraphIssue(
      path: path,
      message: message,
      expected: expected,
      actual: quote ? describeSemanticValue(actual) : actual.toString(),
    ));
  }

  final map = _asMap(root);
  if (map == null) {
    add(r'$', '顶层必须是 JSON 对象', 'JSON 对象', root);
    return issues;
  }

  const topRequired = <String>[
    'schema_version',
    'generated_at',
    'note',
    'word',
    'relations',
    'distinctions',
    'ui_hint',
  ];
  for (final key in topRequired) {
    if (!map.containsKey(key)) {
      add(key, '缺少必填字段', '存在', '缺失', quote: false);
    }
  }

  if (map.containsKey('schema_version') && map['schema_version'] != kSemanticGraphSchemaVersion) {
    add('schema_version', '不支持的 schema 版本', kSemanticGraphSchemaVersion, map['schema_version']);
  }
  if (map.containsKey('generated_at') && !_isNonEmptyString(map['generated_at'])) {
    add('generated_at', 'generated_at 不能为空', '非空字符串', map['generated_at']);
  }
  if (map.containsKey('note') && !_isNonEmptyString(map['note'])) {
    add('note', 'note 不能为空', '非空字符串', map['note']);
  }

  String? centerWord;
  if (map.containsKey('word')) {
    centerWord = _validateWord(map['word'], issues);
  }
  if (map.containsKey('relations')) {
    _validateRelations(map['relations'], centerWord, issues);
  }
  if (map.containsKey('ui_hint')) {
    _validateUiHint(map['ui_hint'], centerWord, issues);
  }
  if (map.containsKey('distinctions')) {
    _validateDistinctions(map['distinctions'], issues);
  }
  return issues;
}

String? _validateWord(Object? raw, List<SemanticGraphIssue> issues) {
  void add(String path, String message, String expected, Object? actual, {bool quote = true}) {
    issues.add(SemanticGraphIssue(
      path: path,
      message: message,
      expected: expected,
      actual: quote ? describeSemanticValue(actual) : actual.toString(),
    ));
  }

  final map = _asMap(raw);
  if (map == null) {
    add('word', 'word 必须是 JSON 对象', 'JSON 对象', raw);
    return null;
  }
  const required = <String>[
    'word',
    'phonetic_uk',
    'phonetic_us',
    'brief_meaning',
    'tags',
    'sense_scope',
    'review_status',
    'manual_draft',
    'source',
    'license',
  ];
  for (final key in required) {
    if (!map.containsKey(key)) {
      add('word.$key', '缺少必填字段', '存在', '缺失', quote: false);
    }
  }
  String? wordValue;
  if (map.containsKey('word')) {
    if (_isNonEmptyString(map['word'])) {
      wordValue = (map['word'] as String).trim();
    } else {
      add('word.word', 'word 不能为空', '非空字符串', map['word']);
    }
  }
  for (final key in <String>['phonetic_uk', 'phonetic_us', 'brief_meaning', 'sense_scope', 'source', 'license']) {
    if (map.containsKey(key) && !_isNonEmptyString(map[key])) {
      add('word.$key', '$key 不能为空', '非空字符串', map[key]);
    }
  }
  if (map.containsKey('tags')) {
    final tags = map['tags'];
    if (tags is! List || tags.isEmpty) {
      add('word.tags', 'tags 必须是非空数组', '非空字符串数组', tags);
    } else {
      for (var i = 0; i < tags.length; i++) {
        if (!_isNonEmptyString(tags[i])) {
          add('word.tags[$i]', 'tag 必须是非空字符串', '非空字符串', tags[i]);
        }
      }
    }
  }
  if (map.containsKey('pos')) {
    final pos = map['pos'];
    if (pos is! List || pos.any((Object? e) => !_isNonEmptyString(e))) {
      add('word.pos', 'pos 必须是字符串数组', '字符串数组', pos);
    }
  }
  final status = map['review_status'];
  if (map.containsKey('review_status') && !_kReviewStatuses.contains(status)) {
    add('word.review_status', 'review_status 非法', 'pending / approved / rejected', status);
  }
  if (map.containsKey('manual_draft')) {
    final manual = map['manual_draft'];
    if (manual is! bool) {
      add('word.manual_draft', 'manual_draft 必须为布尔值', 'true / false', manual);
    }
  }
  // v2.28.0：manual_draft 与 review_status 解绑（自编来源 ≠ 未核验）；
  // 但 status=approved 必须留核验痕迹，否则「已核验」无从追溯。
  _validateReviewTrace(map, 'word', status, add);
  return wordValue;
}

/// 核验留痕校验：approved 必须有非空 reviewed_by / reviewed_at。
void _validateReviewTrace(
  Map<String, dynamic> map,
  String prefix,
  Object? status,
  void Function(String path, String message, String expected, Object? actual, {bool quote}) add,
) {
  if (status != 'approved') return;
  for (final key in <String>['reviewed_by', 'reviewed_at']) {
    if (!map.containsKey(key)) {
      add('$prefix.$key', '缺少必填字段', '存在', '缺失', quote: false);
    } else if (!_isNonEmptyString(map[key])) {
      add('$prefix.$key', '$key 不能为空', '非空字符串', map[key]);
    }
  }
}

void _validateRelations(Object? raw, String? centerWord, List<SemanticGraphIssue> issues) {
  void add(String path, String message, String expected, Object? actual, {bool quote = true}) {
    issues.add(SemanticGraphIssue(
      path: path,
      message: message,
      expected: expected,
      actual: quote ? describeSemanticValue(actual) : actual.toString(),
    ));
  }

  if (raw is! List) {
    add('relations', 'relations 必须是数组', 'JSON 数组', raw);
    return;
  }
  if (raw.isEmpty) {
    add('relations', 'relations 不能为空', '至少 1 条关系', raw);
    return;
  }
  const required = <String>[
    'rel_id',
    'target',
    'type',
    'weight',
    'sense_scope',
    'review_status',
    'manual_draft',
    'source',
    'license',
    'note',
  ];
  final seenIds = <String>{};
  final seenTargets = <String>{};
  final normalizedCenter = centerWord?.toLowerCase();

  for (var i = 0; i < raw.length; i++) {
    final item = raw[i];
    final prefix = 'relations[$i]';
    final map = _asMap(item);
    if (map == null) {
      add(prefix, '第 ${i + 1} 条关系非法：期望 JSON 对象', 'JSON 对象', item);
      continue;
    }
    for (final key in required) {
      if (!map.containsKey(key)) {
        add('$prefix.$key', '缺少必填字段', '存在', '缺失', quote: false);
      }
    }
    if (map.containsKey('rel_id')) {
      final id = map['rel_id'];
      if (!_isNonEmptyString(id)) {
        add('$prefix.rel_id', 'rel_id 不能为空', '非空字符串', id);
      } else {
        final text = (id as String).trim();
        if (!seenIds.add(text)) {
          add('$prefix.rel_id', 'rel_id 重复', '唯一', text);
        }
      }
    }
    String? targetText;
    if (map.containsKey('target')) {
      final target = map['target'];
      if (!_isNonEmptyString(target)) {
        add('$prefix.target', 'target 不能为空', '非空字符串', target);
      } else {
        targetText = (target as String).trim();
        if (normalizedCenter != null && targetText.toLowerCase() == normalizedCenter) {
          add('$prefix.target', 'target 不能指向中心词自身', '与中心词不同的词或搭配', targetText);
        } else if (!seenTargets.add(targetText.toLowerCase())) {
          add('$prefix.target', 'target 重复：同一个词只允许一条一层关系', '唯一 target', targetText);
        }
      }
    }
    if (map.containsKey('type')) {
      final type = map['type'];
      final allowed = kSemanticRelationTypes.join(' / ');
      if (type is! String || !kSemanticRelationTypes.contains(type)) {
        // P0 主动收紧口径：本样例不使用 antonym（因果对照用 contrast）。
        // 这不等于永久禁用：antonym 留给 M2 评估，只有在能带 sense_scope
        // 严格限定词义时才允许引入，避免把多义词的某一义项误标成整体反义。
        if (type == 'antonym') {
          if (targetText != null && targetText.toLowerCase() == 'cause') {
            add('$prefix.type', 'cause 与 effect 是因果对照，不是反义词', 'contrast', type);
          } else {
            add('$prefix.type', 'type 非法：不使用 antonym（因果对照用 contrast）', allowed, type);
          }
        } else {
          add('$prefix.type', 'type 非法', allowed, type);
        }
      }
    }
    if (map.containsKey('weight')) {
      final weight = map['weight'];
      if (weight is! int) {
        add('$prefix.weight', 'weight 必须是整数', '$kSemanticRelationMinWeight–$kSemanticRelationMaxWeight 的整数', weight);
      } else if (weight < kSemanticRelationMinWeight || weight > kSemanticRelationMaxWeight) {
        add('$prefix.weight', 'weight 超出范围', '$kSemanticRelationMinWeight–$kSemanticRelationMaxWeight 的整数', weight);
      }
    }
    if (map.containsKey('sense_scope') && !_isNonEmptyString(map['sense_scope'])) {
      add('$prefix.sense_scope', 'sense_scope 不能为空（用于限定义项，避免多义词连错）', '非空字符串', map['sense_scope']);
    }
    if (map.containsKey('target_gloss') && !_isNonEmptyString(map['target_gloss'])) {
      add('$prefix.target_gloss', 'target_gloss 必须为非空字符串', '非空字符串', map['target_gloss']);
    }
    final status = map['review_status'];
    if (map.containsKey('review_status') && !_kReviewStatuses.contains(status)) {
      add('$prefix.review_status', 'review_status 非法', 'pending / approved / rejected', status);
    }
    if (map.containsKey('manual_draft')) {
      final manual = map['manual_draft'];
      if (manual is! bool) {
        add('$prefix.manual_draft', 'manual_draft 必须为布尔值', 'true / false', manual);
      }
    }
    // v2.28.0：manual_draft 与 review_status 解绑；approved 必须留核验痕迹。
    _validateReviewTrace(map, prefix, status, add);
    for (final key in <String>['source', 'license', 'note']) {
      if (map.containsKey(key) && !_isNonEmptyString(map[key])) {
        add('$prefix.$key', '$key 不能为空', '非空字符串', map[key]);
      }
    }
  }

  final totalNodes = 1 + seenTargets.length;
  if (totalNodes > kSemanticGraphMaxNodes) {
    add(
      'relations',
      '节点数超过上限（含中心词）',
      '总节点 ≤ $kSemanticGraphMaxNodes（含中心 1 个）',
      '总节点 $totalNodes（1 中心 + ${seenTargets.length} 个不同目标）',
    );
  }
}

void _validateUiHint(Object? raw, String? centerWord, List<SemanticGraphIssue> issues) {
  void add(String path, String message, String expected, Object? actual, {bool quote = true}) {
    issues.add(SemanticGraphIssue(
      path: path,
      message: message,
      expected: expected,
      actual: quote ? describeSemanticValue(actual) : actual.toString(),
    ));
  }

  final map = _asMap(raw);
  if (map == null) {
    add('ui_hint', 'ui_hint 必须是 JSON 对象', 'JSON 对象', raw);
    return;
  }
  for (final key in <String>['layout', 'default_center', 'max_nodes', 'show_pending_badge']) {
    if (!map.containsKey(key)) {
      add('ui_hint.$key', '缺少必填字段', '存在', '缺失', quote: false);
    }
  }
  if (map.containsKey('layout') && !_isNonEmptyString(map['layout'])) {
    add('ui_hint.layout', 'layout 不能为空', '非空字符串', map['layout']);
  }
  if (map.containsKey('default_center')) {
    final center = map['default_center'];
    if (!_isNonEmptyString(center)) {
      add('ui_hint.default_center', 'default_center 不能为空', '非空字符串', center);
    } else if (centerWord != null && (center as String).trim().toLowerCase() != centerWord.toLowerCase()) {
      add('ui_hint.default_center', 'default_center 必须与中心词一致', centerWord, center);
    }
  }
  if (map.containsKey('max_nodes')) {
    final maxNodes = map['max_nodes'];
    if (maxNodes is! int) {
      add('ui_hint.max_nodes', 'max_nodes 必须为整数', '$kSemanticGraphMaxNodes', maxNodes);
    } else if (maxNodes != kSemanticGraphMaxNodes) {
      add('ui_hint.max_nodes', 'max_nodes 与校验上限不一致', '$kSemanticGraphMaxNodes', maxNodes);
    }
  }
  if (map.containsKey('show_pending_badge')) {
    final flag = map['show_pending_badge'];
    if (flag is! bool) {
      add('ui_hint.show_pending_badge', 'show_pending_badge 必须为布尔值', 'true / false', flag);
    }
  }
}

void _validateDistinctions(Object? raw, List<SemanticGraphIssue> issues) {
  void add(String path, String message, String expected, Object? actual, {bool quote = true}) {
    issues.add(SemanticGraphIssue(
      path: path,
      message: message,
      expected: expected,
      actual: quote ? describeSemanticValue(actual) : actual.toString(),
    ));
  }

  if (raw is! List) {
    add('distinctions', 'distinctions 必须是数组', 'JSON 数组', raw);
    return;
  }
  final seenIds = <String>{};
  for (var i = 0; i < raw.length; i++) {
    final item = raw[i];
    final prefix = 'distinctions[$i]';
    final map = _asMap(item);
    if (map == null) {
      add(prefix, '第 ${i + 1} 条辨析非法：期望 JSON 对象', 'JSON 对象', item);
      continue;
    }
    for (final key in <String>['id', 'words', 'points', 'status', 'manual_draft', 'source', 'license']) {
      if (!map.containsKey(key)) {
        add('$prefix.$key', '缺少必填字段', '存在', '缺失', quote: false);
      }
    }
    if (map.containsKey('id')) {
      final id = map['id'];
      if (!_isNonEmptyString(id)) {
        add('$prefix.id', 'id 不能为空', '非空字符串', id);
      } else {
        final text = (id as String).trim();
        if (!seenIds.add(text)) {
          add('$prefix.id', '辨析 id 重复', '唯一', text);
        }
      }
    }
    if (map.containsKey('title') && !_isNonEmptyString(map['title'])) {
      add('$prefix.title', 'title 必须为非空字符串', '非空字符串', map['title']);
    }
    if (map.containsKey('words')) {
      final words = map['words'];
      if (words is! List || words.length < 2 || words.any((Object? e) => !_isNonEmptyString(e))) {
        add('$prefix.words', 'words 必须是至少 2 个非空字符串', '至少 2 个非空字符串的数组', words);
      }
    }
    if (map.containsKey('points')) {
      final points = map['points'];
      if (points is! List || points.isEmpty) {
        add('$prefix.points', 'points 必须是非空数组', '至少 1 条辨析要点', points);
      } else {
        for (var j = 0; j < points.length; j++) {
          final pointPrefix = '$prefix.points[$j]';
          final point = _asMap(points[j]);
          if (point == null) {
            add(pointPrefix, '辨析要点非法：期望 JSON 对象', 'JSON 对象', points[j]);
            continue;
          }
          for (final key in <String>['title', 'detail', 'example']) {
            if (!point.containsKey(key)) {
              add('$pointPrefix.$key', '缺少必填字段', '存在', '缺失', quote: false);
            } else if (!_isNonEmptyString(point[key])) {
              add('$pointPrefix.$key', '$key 不能为空', '非空字符串', point[key]);
            }
          }
        }
      }
    }
    final status = map['status'];
    if (map.containsKey('status') && !_kReviewStatuses.contains(status)) {
      add('$prefix.status', 'status 非法', 'pending / approved / rejected', status);
    }
    if (map.containsKey('manual_draft')) {
      final manual = map['manual_draft'];
      if (manual is! bool) {
        add('$prefix.manual_draft', 'manual_draft 必须为布尔值', 'true / false', manual);
      }
    }
    // v2.28.0：解绑 manual_draft；approved 必须留核验痕迹。
    _validateReviewTrace(map, prefix, status, add);
    for (final key in <String>['source', 'license']) {
      if (map.containsKey(key) && !_isNonEmptyString(map[key])) {
        add('$prefix.$key', '$key 不能为空', '非空字符串', map[key]);
      }
    }
  }
}

SemanticGraph _buildGraph(Map<String, dynamic> map) {
  final wordMap = _asMap(map['word'])!;
  final word = SemanticWord(
    word: (wordMap['word'] as String).trim(),
    phoneticUk: (wordMap['phonetic_uk'] as String).trim(),
    phoneticUs: (wordMap['phonetic_us'] as String).trim(),
    pos: wordMap.containsKey('pos') ? (wordMap['pos'] as List).map((Object? e) => e as String).toList(growable: false) : const <String>[],
    briefMeaning: (wordMap['brief_meaning'] as String).trim(),
    tags: (wordMap['tags'] as List).map((Object? e) => e as String).toList(growable: false),
    senseScope: (wordMap['sense_scope'] as String).trim(),
    reviewStatus: wordMap['review_status'] as String,
    manualDraft: wordMap['manual_draft'] as bool,
    source: (wordMap['source'] as String).trim(),
    license: (wordMap['license'] as String).trim(),
    reviewedBy: wordMap.containsKey('reviewed_by') ? (wordMap['reviewed_by'] as String).trim() : '',
    reviewedAt: wordMap.containsKey('reviewed_at') ? (wordMap['reviewed_at'] as String).trim() : '',
  );

  final relations = (map['relations'] as List).map((Object? e) {
    final m = _asMap(e)!;
    return SemanticRelation(
      relId: (m['rel_id'] as String).trim(),
      target: (m['target'] as String).trim(),
      type: m['type'] as String,
      weight: m['weight'] as int,
      targetGloss: m.containsKey('target_gloss') ? (m['target_gloss'] as String).trim() : '',
      senseScope: (m['sense_scope'] as String).trim(),
      reviewStatus: m['review_status'] as String,
      manualDraft: m['manual_draft'] as bool,
      source: (m['source'] as String).trim(),
      license: (m['license'] as String).trim(),
      note: (m['note'] as String).trim(),
      reviewedBy: m.containsKey('reviewed_by') ? (m['reviewed_by'] as String).trim() : '',
      reviewedAt: m.containsKey('reviewed_at') ? (m['reviewed_at'] as String).trim() : '',
    );
  }).toList(growable: false);

  final distinctions = (map['distinctions'] as List).map((Object? e) {
    final m = _asMap(e)!;
    final points = (m['points'] as List).map((Object? p) {
      final pm = _asMap(p)!;
      return SemanticDistinctionPoint(
        title: (pm['title'] as String).trim(),
        detail: (pm['detail'] as String).trim(),
        example: (pm['example'] as String).trim(),
      );
    }).toList(growable: false);
    return SemanticDistinction(
      id: (m['id'] as String).trim(),
      title: m.containsKey('title') ? (m['title'] as String).trim() : '',
      words: (m['words'] as List).map((Object? w) => (w as String).trim()).toList(growable: false),
      points: points,
      status: m['status'] as String,
      manualDraft: m['manual_draft'] as bool,
      source: (m['source'] as String).trim(),
      license: (m['license'] as String).trim(),
      reviewedBy: m.containsKey('reviewed_by') ? (m['reviewed_by'] as String).trim() : '',
      reviewedAt: m.containsKey('reviewed_at') ? (m['reviewed_at'] as String).trim() : '',
    );
  }).toList(growable: false);

  final hintMap = _asMap(map['ui_hint'])!;
  final uiHint = SemanticGraphUiHint(
    layout: (hintMap['layout'] as String).trim(),
    defaultCenter: (hintMap['default_center'] as String).trim(),
    maxNodes: hintMap['max_nodes'] as int,
    showPendingBadge: hintMap['show_pending_badge'] as bool,
    pendingBadgeText: hintMap.containsKey('pending_badge_text') ? (hintMap['pending_badge_text'] as String).trim() : '待核验',
  );

  return SemanticGraph(
    schemaVersion: map['schema_version'] as String,
    generatedAt: (map['generated_at'] as String).trim(),
    note: (map['note'] as String).trim(),
    word: word,
    relations: List<SemanticRelation>.unmodifiable(relations),
    distinctions: List<SemanticDistinction>.unmodifiable(distinctions),
    uiHint: uiHint,
  );
}
