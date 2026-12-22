// 局部语义图扩词 + 内容核验 v2.28.0：
//   ① 架构：硬编码单文件 → index.json 按词查表（加词 = 加 JSON + 改 index 一行）
//   ② 核验：manual_draft 与 review_status 解绑（自编草稿 ≠ 未核验），approved + reviewed_by/at 留痕
//   ③ 预览页加「切换中心词」，词清单在设置页直接切换
//
// 本工程 testWidgets=0：纯函数层用真实数据断言，UI 接线用源码护栏，最终观感以真机为准。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/semantic_graph.dart';

/// 目标中心词集合（大哥 2026-12-21 拍板：扩 5 个新词 + effect，共 6 个）
const List<String> kTargetWords = <String>[
  'effect',
  'movement',
  'education',
  'life',
  'focus',
  'study',
  // v2.30.0 新增 6 词（首批扩展）
  'learn',
  'move',
  'health',
  'energy',
  'decide',
  'pressure',
];

void main() {
  String src(String rel) => File(rel).readAsStringSync();

  group('① 多词索引架构（纯函数 + 真实资产）', () {
    test('索引文件存在，列出全部 12 个目标词，映射到各自的图文件', () {
      final raw = src(kSemanticGraphIndexAsset);
      final index = jsonDecode(raw) as Map<String, dynamic>;
      final graphs = index['graphs'] as Map<String, dynamic>;
      for (final w in kTargetWords) {
        expect(graphs.containsKey(w), true, reason: '索引缺词：$w');
        expect(graphs[w], isA<String>(), reason: '$w 的 asset 路径必须是字符串');
      }
      expect(graphs.length, kTargetWords.length,
          reason: '索引词数应与目标词集合一致（加词须改这里）');
    });

    test('索引解析器：按词取出 asset 路径，未收录词返回 null（不臆造）', () {
      final parsed = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset));
      expect(parsed.ok, true, reason: parsed.issues.join('; '));
      final index = parsed.index!;
      expect(index.entryFor('effect'), isNotNull);
      expect(index.entryFor('EFFECT'), isNotNull, reason: '查词应大小写不敏感');
      expect(index.entryFor('not_a_word_in_index'), isNull,
          reason: '未收录的词必须返回 null，不能臆造路径');
      expect(index.entryFor(''), isNull);
    });

    test('索引里每个词都有对应资产文件，且文件能被解析器校验通过', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      for (final entry in index.entries) {
        final path = entry.assetPath;
        expect(File(path).existsSync(), true, reason: '资产缺失：$path');
        final result = parseSemanticGraph(src(path));
        expect(result.ok, true, reason: '$path 校验失败：${result.issues.join('; ')}');
        expect(result.graph!.word.word.toLowerCase(), entry.word,
            reason: '$path 的中心词与索引登记不一致');
      }
    });

    test('全部收录词都能解析出非空关系（每个词真有关系图）', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      for (final entry in index.entries) {
        final g = parseSemanticGraph(src(entry.assetPath)).graph!;
        expect(g.relations.length, greaterThanOrEqualTo(6),
            reason: '${entry.word} 关系过少：${g.relations.length}');
        expect(g.relations.map((SemanticRelation r) => r.target).toSet().length,
            g.relations.length, reason: '${entry.word} 有重复 target');
      }
    });

    test('每个词都带至少一条辨析（易混对），这是语义图最值钱的输出', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      for (final entry in index.entries) {
        final g = parseSemanticGraph(src(entry.assetPath)).graph!;
        expect(g.distinctions.length, greaterThanOrEqualTo(1),
            reason: '${entry.word} 缺辨析');
        for (final d in g.distinctions) {
          expect(d.points.length, greaterThanOrEqualTo(3), reason: '${entry.word} 辨析要点不足 3 条');
          for (final p in d.points) {
            expect(p.example, isNotEmpty);
            expect(p.detail, isNotEmpty);
          }
        }
      }
    });

    test('每个词至少有 4 类关系（不能只有一种，图形才有信息量）', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      for (final entry in index.entries) {
        final g = parseSemanticGraph(src(entry.assetPath)).graph!;
        final types = g.relations.map((SemanticRelation r) => r.type).toSet();
        expect(types.length, greaterThanOrEqualTo(4), reason: '${entry.word} 关系类型只有 ${types.length} 类');
        for (final t in types) {
          expect(kSemanticRelationTypes, contains(t));
        }
      }
    });
  });

  group('② 内容核验：manual_draft 与 review_status 解绑（纯函数）', () {
    test('核验后的内容是 manual_draft=false + approved，并带核验留痕', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      for (final entry in index.entries) {
        final g = parseSemanticGraph(src(entry.assetPath)).graph!;
        expect(g.word.reviewStatus, 'approved', reason: '${entry.word} 未核验');
        expect(g.word.manualDraft, false, reason: '${entry.word} manual_draft 应为 false');
        expect(g.word.reviewedBy, isNotEmpty, reason: '${entry.word} 缺 reviewed_by');
        expect(g.word.reviewedAt, isNotEmpty, reason: '${entry.word} 缺 reviewed_at');
        for (final r in g.relations) {
          expect(r.reviewStatus, 'approved', reason: '${entry.word}/${r.relId} 未核验');
          expect(r.manualDraft, false);
          expect(r.reviewedBy, isNotEmpty, reason: '${entry.word}/${r.relId} 缺 reviewed_by');
        }
        for (final d in g.distinctions) {
          expect(d.status, 'approved', reason: '${entry.word}/${d.id} 未核验');
          expect(d.manualDraft, false);
          expect(d.reviewedBy, isNotEmpty);
        }
      }
    });

    test('已核验内容仍标注「不含第三方词典文本」的许可口径', () {
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      for (final entry in index.entries) {
        final g = parseSemanticGraph(src(entry.assetPath)).graph!;
        expect(g.word.license, contains('不含第三方词典文本'), reason: entry.word);
        expect(g.word.source, contains('核验'), reason: '${entry.word} 的 source 未写明核验事实');
      }
    });

    test('解析器不再强制 manual_draft=true 必须 pending（规则已解绑）', () {
      // manual_draft=false + approved：应通过
      final ok = parseSemanticGraph(_graphJson(manualDraft: false, status: 'approved'));
      expect(ok.ok, true, reason: ok.issues.join('; '));
      // manual_draft=true + pending：应仍然通过（旧口径不破坏）
      final legacy = parseSemanticGraph(_graphJson(manualDraft: true, status: 'pending'));
      expect(legacy.ok, true, reason: legacy.issues.join('; '));
      // manual_draft=true + approved：解绑后允许（内容已核验但仍标自编来源）
      final mixed = parseSemanticGraph(_graphJson(manualDraft: true, status: 'approved'));
      expect(mixed.ok, true, reason: mixed.issues.join('; '));
    });

    test('状态非法值仍然被抓（解绑不等于放开枚举）', () {
      final bad = parseSemanticGraph(_graphJson(manualDraft: false, status: 'whatever'));
      expect(bad.ok, false);
      expect(bad.issues.first.message, contains('review_status 非法'));
    });

    test('缺 reviewed_by（approved 却无核验留痕）被抓', () {
      final raw = _graphJson(manualDraft: false, status: 'approved')
          .replaceAll('"reviewed_by":"local-review",', '');
      final bad = parseSemanticGraph(raw);
      expect(bad.ok, false);
      expect(bad.issues.map((SemanticGraphIssue i) => i.path).join(','),
          contains('reviewed_by'));
      expect(bad.issues.first.message, '缺少必填字段');
    });

    test('关系与辨析同样要求 approved 必须带核验留痕', () {
      final raw = _graphJson(manualDraft: false, status: 'approved')
          .replaceAll('"reviewed_by":"local-review",', '');
      final bad = parseSemanticGraph(raw);
      expect(bad.ok, false);
      final paths = bad.issues.map((SemanticGraphIssue i) => i.path).join(',');
      expect(paths, contains('relations[0]'));
      expect(paths, contains('distinctions[0]'));
    });
  });

  group('③ 预览页切换中心词（源码护栏）', () {
    test('预览页支持切换中心词，走索引查表而不是硬编码', () {
      final v = src('lib/widgets/semantic_graph_preview.dart');
      expect(v, contains('showSemanticGraphPreview'));
      expect(v, contains('parseSemanticGraphIndex'));
      expect(v, contains('kSemanticGraphIndexAsset'));
      expect(v, contains('rootBundle.loadString('));
      // 不能再写死 effect 这一个词
      expect(RegExp(r"loadString\(kSemanticGraphSampleAsset\)").hasMatch(v), false,
          reason: '预览页不得再读单个硬编码样例文件');
    });

    test('预览页切换词时不联网、仍复用既有组件', () {
      final v = src('lib/widgets/semantic_graph_preview.dart');
      expect(RegExp(r'http://|https://').hasMatch(v), false, reason: '预览页不得直接联网');
      expect(v, contains('SemanticGraphView('));
      expect(v, contains('SemanticGraphLegend('));
      expect(v, contains('showWordDistinctionSheet'));
      expect(v, contains('showSemanticCollocationSheet'));
      expect(v, contains('showWordSheet'));
      expect(v, contains('本地样例数据损坏'));
    });

    test('词条弹窗按词查表：有样例的词显示图谱，没有的词不显示（不联网生成）', () {
      final sheet = src('lib/widgets/word_sheet.dart');
      expect(sheet, contains('parseSemanticGraphIndex'));
      expect(sheet, contains('kSemanticGraphIndexAsset'));
      expect(sheet, isNot(contains('if (w == kSemanticGraphSampleWord)')),
          reason: '词条弹窗不得再按单一硬编码词判断');
    });

    test('设置页入口文案改成多词口径（不再是单个样例）', () {
      final s = src('lib/screens/settings_screen.dart');
      expect(s, contains('showSemanticGraphPreview'));
      expect(s, contains('局部语义图'));
      expect(s, isNot(contains('P0 只读样例')),
          reason: '扩到 6 个词后不应再标「P0 只读样例」');
    });

    test('版本双源升到 v2.35.0+51（测试包，不动线上）', () {
      expect(src('pubspec.yaml'), contains('version: 2.35.0+51'));
      expect(src('lib/screens/settings_screen.dart'), contains('李武英语进阶 v2.35.0'));
    });
  });

  group('④ 资产与许可文件同步', () {
    test('LICENSES.md 写明 12 个词、核验状态与不搬第三方文本的口径', () {
      final license = src('assets/semantic_graph/LICENSES.md');
      expect(license, contains('manual_draft'));
      expect(license, contains('Word Atlas'));
      expect(license, contains('Open English WordNet'));
      expect(license, contains('欧路'));
      for (final w in kTargetWords) {
        expect(license.toLowerCase(), contains(w), reason: 'LICENSES.md 漏词：$w');
      }
    });

    test('索引里的词与 assets/semantic_graph 目录下的图文件一一对应，无孤儿文件', () {
      final dir = Directory('assets/semantic_graph');
      final files = dir
          .listSync()
          .whereType<File>()
          .map((File f) => f.path.split(RegExp(r'[/\\]')).last)
          .where((String n) => n.endsWith('_graph.json'))
          .toSet();
      final index = parseSemanticGraphIndex(src(kSemanticGraphIndexAsset)).index!;
      final mapped = index.entries.map((SemanticGraphIndexEntry e) {
        final p = e.assetPath.split(RegExp(r'[/\\]')).last;
        return p;
      }).toSet();
      expect(files.difference(mapped), isEmpty, reason: '有图文件没进索引（孤儿）');
      expect(mapped.difference(files), isEmpty, reason: '索引指向了不存在的文件');
    });
  });
}

/// 造一份最小合法图 JSON，用于验证 manual_draft / review_status 规则。
String _graphJson({required bool manualDraft, required String status}) {
  return jsonEncode(<String, dynamic>{
    'schema_version': '1.0',
    'generated_at': '2026-12-21T00:00:00+08:00',
    'note': '单元测试用最小样例',
    'word': <String, dynamic>{
      'word': 'probe',
      'phonetic_uk': '/prəʊb/',
      'phonetic_us': '/prəʊb/',
      'pos': <String>['n.'],
      'brief_meaning': '探针',
      'tags': <String>['CET-4'],
      'sense_scope': '仅名词义',
      'review_status': status,
      'manual_draft': manualDraft,
      'reviewed_by': 'local-review',
      'reviewed_at': '2026-12-21',
      'source': '自编草稿（2026-12-20）；核验依据：本地离线词典',
      'license': '自编草稿（随项目自用，不含第三方词典文本）',
    },
    'relations': <dynamic>[
      <String, dynamic>{
        'rel_id': 'probe--result',
        'target': 'result',
        'type': 'synonym',
        'weight': 80,
        'target_gloss': 'n. 结果',
        'sense_scope': '仅名词义',
        'review_status': status,
        'manual_draft': manualDraft,
        'reviewed_by': 'local-review',
        'reviewed_at': '2026-12-21',
        'source': '自编草稿（2026-12-20）；核验依据：本地离线词典',
        'license': '自编草稿（随项目自用，不含第三方词典文本）',
        'note': '测试关系',
      },
    ],
    'distinctions': <dynamic>[
      <String, dynamic>{
        'id': 'distinction--probe',
        'title': 'probe 辨析',
        'words': <String>['probe', 'result'],
        'points': <dynamic>[
          <String, dynamic>{
            'title': '要点一',
            'detail': '说明',
            'example': 'e.g. a probe result.',
          },
          <String, dynamic>{
            'title': '要点二',
            'detail': '说明',
            'example': 'e.g. another probe.',
          },
          <String, dynamic>{
            'title': '要点三',
            'detail': '说明',
            'example': 'e.g. one more.',
          },
        ],
        'status': status,
        'manual_draft': manualDraft,
        'reviewed_by': 'local-review',
        'reviewed_at': '2026-12-21',
        'source': '自编草稿（2026-12-20）；核验依据：本地离线词典',
        'license': '自编草稿（随项目自用，不含第三方词典文本）',
      },
    ],
    'ui_hint': <String, dynamic>{
      'layout': 'fixed_center_ring',
      'default_center': 'probe',
      'max_nodes': 12,
      'show_pending_badge': true,
      'pending_badge_text': '待核验',
    },
  });
}
