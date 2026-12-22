import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/semantic_graph.dart';

const String kEffectGraphPath = 'assets/semantic_graph/effect_graph.json';

Map<String, dynamic> baseJson() =>
    jsonDecode(File(kEffectGraphPath).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> copyBase() =>
    jsonDecode(jsonEncode(baseJson())) as Map<String, dynamic>;

List<SemanticGraphIssue> issuesOf(Map<String, dynamic> map) =>
    validateSemanticGraphMap(map);

SemanticGraphIssue issueAt(List<SemanticGraphIssue> issues, String path) {
  return issues.firstWhere(
    (SemanticGraphIssue e) => e.path == path,
    orElse: () => throw StateError(
      '未找到路径 $path，实际路径：${issues.map((SemanticGraphIssue e) => e.path).toList()}',
    ),
  );
}

void main() {
  group('真实样例 effect_graph.json（正向）', () {
    test('解析通过，9 条关系 + 1 条辨析，总节点 10 ≤ 12', () {
      final result = parseSemanticGraph(File(kEffectGraphPath).readAsStringSync());
      expect(result.issues, isEmpty);
      expect(result.ok, true);
      final graph = result.graph!;
      expect(graph.schemaVersion, '1.0');
      expect(graph.word.word, 'effect');
      expect(graph.word.phoneticUk, isNotEmpty);
      expect(graph.word.phoneticUs, isNotEmpty);
      expect(graph.word.tags, contains('高考'));
      expect(graph.relations.length, 9);
      expect(graph.distinctions.length, 1);
      expect(graph.uiHint.maxNodes, kSemanticGraphMaxNodes);
      expect(graph.uiHint.layout, 'fixed_center_ring');
      expect(graph.uiHint.showPendingBadge, true);

      final targets = graph.relations
          .map((SemanticRelation r) => r.target.toLowerCase())
          .toSet();
      expect(targets.length, 9);
      expect(1 + targets.length, 10);
      expect(1 + targets.length, lessThanOrEqualTo(kSemanticGraphMaxNodes));
    });

    test('9 条关系类型符合口径：cause=contrast、influence=related、affect=confusable', () {
      final graph = parseSemanticGraph(File(kEffectGraphPath).readAsStringSync()).graph!;
      final byTarget = <String, SemanticRelation>{
        for (final r in graph.relations) r.target: r,
      };
      expect(byTarget['result']!.type, 'synonym');
      expect(byTarget['influence']!.type, 'related');
      expect(byTarget['cause']!.type, 'contrast');
      expect(byTarget['effective']!.type, 'word_family');
      expect(byTarget['effectively']!.type, 'word_family');
      expect(byTarget['affect']!.type, 'confusable');
      expect(byTarget['have an effect on']!.type, 'collocation');
      expect(byTarget['take effect']!.type, 'collocation');
      expect(byTarget['side effect']!.type, 'collocation');
      expect(graph.relations.any((SemanticRelation r) => r.type == 'antonym'), false);
    });

    test('v2.28.0：全部关系已核验（approved + manual_draft=false + 核验留痕），且 source/license/note/sense_scope 非空', () {
      final graph = parseSemanticGraph(File(kEffectGraphPath).readAsStringSync()).graph!;
      for (final r in graph.relations) {
        expect(r.manualDraft, false, reason: r.relId);
        expect(r.reviewStatus, 'approved', reason: r.relId);
        expect(r.reviewedBy.trim(), isNotEmpty, reason: r.relId);
        expect(r.reviewedAt.trim(), isNotEmpty, reason: r.relId);
        expect(r.source.trim(), isNotEmpty, reason: r.relId);
        expect(r.license.trim(), isNotEmpty, reason: r.relId);
        expect(r.note.trim(), isNotEmpty, reason: r.relId);
        expect(r.senseScope.trim(), isNotEmpty, reason: r.relId);
        expect(r.weight, inInclusiveRange(1, 100), reason: r.relId);
        expect(kSemanticRelationTypes, contains(r.type), reason: r.relId);
      }
      expect(graph.word.manualDraft, false);
      expect(graph.word.reviewStatus, 'approved');
      expect(graph.word.reviewedBy.trim(), isNotEmpty);
      expect(graph.word.reviewedAt.trim(), isNotEmpty);
    });

    test('辨析 affect/effect 结构完整且已核验', () {
      final graph = parseSemanticGraph(File(kEffectGraphPath).readAsStringSync()).graph!;
      final d = graph.distinctions.single;
      expect(d.words, ['affect', 'effect']);
      expect(d.status, 'approved');
      expect(d.manualDraft, false);
      expect(d.reviewedBy.trim(), isNotEmpty);
      expect(d.source.trim(), isNotEmpty);
      expect(d.license.trim(), isNotEmpty);
      expect(d.points.length, greaterThanOrEqualTo(3));
      for (final p in d.points) {
        expect(p.title.trim(), isNotEmpty);
        expect(p.detail.trim(), isNotEmpty);
        expect(p.example.trim(), isNotEmpty);
      }
    });

    test('LICENSES.md 存在并写明 manual_draft / pending / 不搬竞品内容', () {
      final license = File('assets/semantic_graph/LICENSES.md').readAsStringSync();
      expect(license, contains('manual_draft'));
      expect(license, contains('pending'));
      expect(license, contains('Word Atlas'));
      expect(license, contains('Open English WordNet'));
      expect(license, contains('欧路'));
    });
  });

  group('负向：故意造错必须被抓出来', () {
    test('非法 JSON：精确到根路径，expected=合法 JSON', () {
      final result = parseSemanticGraph('[{"schema_version":');
      expect(result.ok, false);
      expect(result.graph, isNull);
      expect(result.issues.length, 1);
      expect(result.issues.single.path, r'$');
      expect(result.issues.single.message, contains('JSON 解析失败'));
      expect(result.issues.single.expected, '合法 JSON');
    });

    test('顶层缺必填字段 relations', () {
      final map = copyBase()..remove('relations');
      final issues = issuesOf(map);
      final issue = issueAt(issues, 'relations');
      expect(issue.message, '缺少必填字段');
      expect(issue.expected, '存在');
      expect(issue.actual, '缺失');
    });

    test('关系缺字段 note：精确定位 relations[0].note', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0].remove('note');
      final issue = issueAt(issuesOf(map), 'relations[0].note');
      expect(issue.message, '缺少必填字段');
      expect(issue.expected, '存在');
      expect(issue.actual, '缺失');
    });

    test('关系缺字段 sense_scope 也要抓', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[3].remove('sense_scope');
      final issue = issueAt(issuesOf(map), 'relations[3].sense_scope');
      expect(issue.message, '缺少必填字段');
    });

    test('cause 被标成 antonym：专门报因果对照错误', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      expect(rel[2]['target'], 'cause');
      rel[2]['type'] = 'antonym';
      final issue = issueAt(issuesOf(map), 'relations[2].type');
      expect(issue.message, contains('因果对照'));
      expect(issue.expected, 'contrast');
      expect(issue.actual, '"antonym"');
    });

    test('非 cause 的关系标 antonym 也非法（不使用 antonym）', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0]['type'] = 'antonym';
      final issue = issueAt(issuesOf(map), 'relations[0].type');
      expect(issue.message, contains('不使用 antonym'));
      expect(issue.actual, '"antonym"');
    });

    test('weight=120 超上限被抓：expected 1–100，actual 120', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0]['weight'] = 120;
      final issue = issueAt(issuesOf(map), 'relations[0].weight');
      expect(issue.message, 'weight 超出范围');
      expect(issue.expected, contains('1–100'));
      expect(issue.actual, '120');
    });

    test('weight=0 低于下限被抓', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[1]['weight'] = 0;
      final issue = issueAt(issuesOf(map), 'relations[1].weight');
      expect(issue.message, 'weight 超出范围');
      expect(issue.actual, '0');
    });

    test('weight=50.5 非整数被抓', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0]['weight'] = 50.5;
      final issue = issueAt(issuesOf(map), 'relations[0].weight');
      expect(issue.message, 'weight 必须是整数');
      expect(issue.expected, contains('1–100'));
      expect(issue.actual, '50.5');
    });

    test('rel_id 重复被抓', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[1]['rel_id'] = rel[0]['rel_id'];
      final issue = issueAt(issuesOf(map), 'relations[1].rel_id');
      expect(issue.message, 'rel_id 重复');
      expect(issue.expected, '唯一');
      expect(issue.actual, '"${rel[0]['rel_id']}"');
    });

    test('type 非法被抓并列出允许类型', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0]['type'] = 'synonymm';
      final issue = issueAt(issuesOf(map), 'relations[0].type');
      expect(issue.message, 'type 非法');
      expect(issue.expected, contains('synonym'));
      expect(issue.expected, contains('collocation'));
      expect(issue.actual, '"synonymm"');
    });

    test('节点数超 12：报总节点 14（1 中心 + 13 目标）', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      final template = Map<String, dynamic>.from(rel[0]);
      for (var i = 0; i < 4; i++) {
        rel.add(<String, dynamic>{
          ...template,
          'rel_id': 'effect--extra_$i',
          'target': 'extra_$i',
        });
      }
      final issues = issuesOf(map);
      final issue = issueAt(issues, 'relations');
      expect(issue.message, '节点数超过上限（含中心词）');
      expect(issue.expected, contains('≤ 12'));
      expect(issue.actual, contains('总节点 14'));
      expect(issue.actual, contains('1 中心 + 13 个不同目标'));
      expect(issuesOf(map).any((SemanticGraphIssue e) => e.message.contains('节点数超过上限')), true);
    });

    test('v2.28.0：approved 必须带核验留痕（reviewed_by/reviewed_at），缺则被抓', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0]['review_status'] = 'approved';
      rel[0]['manual_draft'] = false;
      rel[0].remove('reviewed_by');
      final issue = issueAt(issuesOf(map), 'relations[0].reviewed_by');
      expect(issue.message, '缺少必填字段');
    });

    test('缺 manual_draft 字段被抓', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0].remove('manual_draft');
      final issue = issueAt(issuesOf(map), 'relations[0].manual_draft');
      expect(issue.message, '缺少必填字段');
    });

    test('target 重复被抓（同一个词只允许一条一层关系）', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[1]['target'] = rel[0]['target'];
      final issue = issueAt(issuesOf(map), 'relations[1].target');
      expect(issue.message, contains('target 重复'));
      expect(issue.expected, '唯一 target');
    });

    test('target 指向中心词自身被抓', () {
      final map = copyBase();
      final rel = (map['relations'] as List).cast<Map<String, dynamic>>();
      rel[0]['target'] = 'effect';
      final issue = issueAt(issuesOf(map), 'relations[0].target');
      expect(issue.message, contains('不能指向中心词自身'));
      expect(issue.expected, contains('与中心词不同'));
    });

    test('relations 中出现裸数字（非 JSON 对象）被抓到第几条', () {
      final map = copyBase();
      final rel = map['relations'] as List;
      rel.add(20);
      final issue = issueAt(issuesOf(map), 'relations[9]');
      expect(issue.message, contains('第 10 条关系非法'));
      expect(issue.expected, 'JSON 对象');
      expect(issue.actual, '20');
    });

    test('辨析要点缺 example 被抓：精确定位 points[0].example', () {
      final map = copyBase();
      final distinctions = map['distinctions'] as List;
      final first = distinctions[0] as Map<String, dynamic>;
      final points = first['points'] as List;
      (points[0] as Map<String, dynamic>).remove('example');
      final issue = issueAt(issuesOf(map), 'distinctions[0].points[0].example');
      expect(issue.message, '缺少必填字段');
      expect(issue.expected, '存在');
      expect(issue.actual, '缺失');
    });

    test('v2.28.0：辨析 approved 缺核验留痕被抓', () {
      final map = copyBase();
      final distinctions = map['distinctions'] as List;
      final d = distinctions[0] as Map<String, dynamic>;
      d['status'] = 'approved';
      d['manual_draft'] = false;
      d.remove('reviewed_by');
      final issue = issueAt(issuesOf(map), 'distinctions[0].reviewed_by');
      expect(issue.message, '缺少必填字段');
    });

    test('ui_hint.max_nodes 与上限不一致被抓', () {
      final map = copyBase();
      final hint = map['ui_hint'] as Map<String, dynamic>;
      hint['max_nodes'] = 13;
      final issue = issueAt(issuesOf(map), 'ui_hint.max_nodes');
      expect(issue.message, 'max_nodes 与校验上限不一致');
      expect(issue.expected, '12');
      expect(issue.actual, '13');
    });

    test('word 缺 phonetic_uk 被抓', () {
      final map = copyBase();
      (map['word'] as Map<String, dynamic>).remove('phonetic_uk');
      final issue = issueAt(issuesOf(map), 'word.phonetic_uk');
      expect(issue.message, '缺少必填字段');
    });

    test('不支持的 schema_version 被抓', () {
      final map = copyBase()..['schema_version'] = '2.0';
      final issue = issueAt(issuesOf(map), 'schema_version');
      expect(issue.message, contains('不支持的 schema'));
      expect(issue.expected, '1.0');
      expect(issue.actual, '"2.0"');
    });

    test('非法 assets（非法 JSON）时 parse 不抛异常，返回 issues', () {
      expect(() => parseSemanticGraph('not json at all'), returnsNormally);
      final result = parseSemanticGraph('{"schema_version":"1.0"}');
      expect(result.ok, false);
      expect(result.graph, isNull);
      expect(result.issues.map((SemanticGraphIssue e) => e.path), contains('word'));
    });
  });

  group('展示辅助：颜色 / 标签 / 排序 / 截断', () {
    test('关系类型到标签与颜色名一一对应', () {
      expect(semanticRelationLabel('synonym'), '近义');
      expect(semanticRelationLabel('related'), '相关');
      expect(semanticRelationLabel('contrast'), '对照');
      expect(semanticRelationLabel('word_family'), '词族');
      expect(semanticRelationLabel('confusable'), '易混');
      expect(semanticRelationLabel('collocation'), '搭配');
      expect(semanticRelationColorName('synonym'), 'blue');
      expect(semanticRelationColorName('word_family'), 'green');
      expect(semanticRelationColorName('collocation'), 'orange');
      expect(semanticRelationColorName('confusable'), 'red');
      expect(semanticRelationColorName('contrast'), 'purple');
      expect(semanticRelationColorName('related'), 'grey');
      expect(semanticRelationColorName('unknown'), 'grey');
    });

    test('按 weight 降序排序，weight 大在前；同 weight 用 rel_id 稳定排序', () {
      final graph = parseSemanticGraph(File(kEffectGraphPath).readAsStringSync()).graph!;
      final slice = sliceRelationsForDisplay(graph.relations);
      expect(slice.hiddenCount, 0);
      expect(slice.visible.map((SemanticRelation r) => r.target).toList(), [
        'affect',
        'have an effect on',
        'take effect',
        'influence',
        'result',
        'side effect',
        'cause',
        'effective',
        'effectively',
      ]);
      for (var i = 1; i < slice.visible.length; i++) {
        expect(slice.visible[i - 1].weight, greaterThanOrEqualTo(slice.visible[i].weight));
      }
    });

    test('超过总节点上限时截断并给出 hiddenCount（含中心）', () {
      final graph = parseSemanticGraph(File(kEffectGraphPath).readAsStringSync()).graph!;
      final slice = sliceRelationsForDisplay(graph.relations, maxNodes: 5);
      expect(slice.visible.length, 4);
      expect(slice.hiddenCount, 5);
      expect(slice.visible.first.target, 'affect');
      expect(slice.visible.last.target, 'influence');
    });

    test('slice 不改动原列表顺序', () {
      final graph = parseSemanticGraph(File(kEffectGraphPath).readAsStringSync()).graph!;
      final firstBefore = graph.relations.first.relId;
      sliceRelationsForDisplay(graph.relations);
      expect(graph.relations.first.relId, firstBefore);
    });
  });

  group('单一规则源（源码护栏）', () {
    test('lib/semantic_graph.dart 是纯 Dart，不 import Flutter', () {
      final src = File('lib/semantic_graph.dart').readAsStringSync();
      expect(src.contains('package:flutter'), false);
      expect(src.contains('dart:ui'), false);
      expect(src, contains('kSemanticRelationTypes'));
      expect(src, contains('kSemanticGraphMaxNodes'));
    });

    test('CLI 复用 lib/semantic_graph.dart，不自己定义规则常量', () {
      final src = File('tool/semantic_graph/validate_graph.dart').readAsStringSync();
      expect(src, contains("import 'package:engpro/semantic_graph.dart';"));
      expect(src, contains('parseSemanticGraph'));
      expect(src.contains('const List<String> kSemanticRelationTypes'), false);
      expect(src.contains('const int kSemanticRelationMaxWeight'), false);
    });
  });
}
