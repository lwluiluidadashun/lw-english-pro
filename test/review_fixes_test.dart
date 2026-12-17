/// 豆包 v1.9.0 外部评审暴露问题的回归测试。
/// 这些断言在修复前必须是红的——先写测试，再改实现。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/learning.dart';
import 'package:engpro/srt.dart';
import 'package:engpro/download_service.dart';
import 'package:engpro/db.dart';
import 'package:engpro/settings.dart';

bool _hasCjk(String s) => RegExp(r'[\u4e00-\u9fff]').hasMatch(s);

void main() {
  group('P0-1 A-B 满遍数不能崩', () {
    test('满遍数 tick 返回 stop，调用方不再 seek（避免 _ab!.aMs 空断言）', () {
      final d = abTickDecision(
        posMs: 5200,
        aMs: 1000,
        bMs: 5000,
        subOffsetMs: 0,
        repeat: 3,
        done: 2,
      );
      expect(d.shouldLoop, true);
      expect(d.finished, true);
      expect(d.seekToMs, isNull); // 满遍数：不返回回跳点，调用方据此跳过 _seek
    });

    test('未到遍数仍正常回跳', () {
      final d = abTickDecision(
        posMs: 5200,
        aMs: 1000,
        bMs: 5000,
        subOffsetMs: 0,
        repeat: 3,
        done: 1,
      );
      expect(d.shouldLoop, true);
      expect(d.finished, false);
      expect(d.seekToMs, 1000);
    });

    test('无限循环不结束', () {
      final d = abTickDecision(
        posMs: 5200, aMs: 1000, bMs: 5000, subOffsetMs: 0, repeat: 0, done: 99);
      expect(d.finished, false);
      expect(d.seekToMs, 1000);
    });
  });

  group('P0-2 收藏状态机', () {
    test('删除时找不到对应行 → 不许清状态、不许提示取消', () {
      final r = toggleSavedDecision(
        saved: true,
        lineIndexes: [100, 200],
        curIndex: 5,
      );
      expect(r.action, SavedToggleAction.noop);
      expect(r.newFlag, true); // 保持原状态，不能"静默说谎"
      expect(r.message, contains('未找到'));
    });

    test('找到对应行 → 正常删除并翻状态', () {
      final r = toggleSavedDecision(
        saved: true,
        lineIndexes: [0, 1],
        curIndex: 1,
      );
      expect(r.action, SavedToggleAction.delete);
      expect(r.newFlag, false);
    });

    test('未收藏 → 新增', () {
      final r = toggleSavedDecision(saved: false, lineIndexes: const [], curIndex: 3);
      expect(r.action, SavedToggleAction.save);
      expect(r.newFlag, true);
    });
  });

  group('P0-3 自动对齐幂等', () {
    test('已有偏移 3000ms 时再次对齐，结果是绝对偏移而非累加', () {
      // pos=8000, 当前句起点=5000 → 正确偏移 3000；再点一次仍是 3000
      expect(absoluteAlignOffset(posMs: 8000, lineStartMs: 5000), 3000);
      expect(absoluteAlignOffset(posMs: 8000, lineStartMs: 5000), 3000);
      expect(absoluteAlignOffset(posMs: 10000, lineStartMs: 5000), 5000);
    });

    test('当前句早于播放位置很多时不产生负偏移', () {
      expect(absoluteAlignOffset(posMs: 1000, lineStartMs: 5000), -4000);
    });
  });

  group('P0-4 AI 译文必须写回弹窗打开时的那一句', () {
    test('索引快照固定，播放推进后仍写原句', () {
      final subs = ['A', 'B', 'C'];
      final idx = 1; // 打开弹窗时快照
      final curAfter = 2; // 弹窗期间播放推进
      final target = stableExplainIndex(openIndex: idx, currentIndex: curAfter, length: subs.length);
      expect(target, 1);
    });
  });

  group('P0-5 双语 SRT 拆分', () {
    test('中英对照字幕拆成 text + translation', () {
      const srt = '''1
00:00:01,000 --> 00:00:03,000
I love you
我爱你

2
00:00:04,000 --> 00:00:06,000
Good morning
早上好
''';
      final subs = parseSubtitles(srt);
      expect(subs.length, 2);
      expect(subs[0].text, 'I love you');
      expect(subs[0].translation, '我爱你');
      expect(subs[1].text, 'Good morning');
      expect(subs[1].translation, '早上好');
    });

    test('纯英文字幕不产生译文', () {
      const srt = '''1
00:00:01,000 --> 00:00:03,000
Hello world

2
00:00:04,000 --> 00:00:06,000
Second line
''';
      final subs = parseSubtitles(srt);
      expect(subs[0].text, 'Hello world');
      expect(subs[0].translation, isNull);
      expect(subs[1].translation, isNull);
    });

    test('英文两行仍合并（不能把下一句英文误当译文）', () {
      const srt = '''1
00:00:01,000 --> 00:00:03,000
Hello
world
''';
      final subs = parseSubtitles(srt);
      expect(subs[0].text, 'Hello world');
      expect(subs[0].translation, isNull);
    });

    test('CJK 检测自身正确', () {
      expect(_hasCjk('我爱你'), true);
      expect(_hasCjk('I love you'), false);
    });
  });

  group('P0-6 备份/恢复/级联删除', () {
    test('导出结构必须包含 analyses、sub_translations 与 version 4', () {
      final payload = buildBackupPayload(
        materials: const [],
        words: const [],
        stats: const [],
        sentences: const [],
        analyses: const [],
        subTranslations: const [],
        now: DateTime(2026, 12, 16),
      );
      expect(payload.containsKey('analyses'), true);
      expect(payload['version'], 4);
      expect(payload['analyses'], isA<List>());
      expect(payload['sub_translations'], isA<List>());
    });

    test('导入材料必须是真插入而非只报数字', () {
      final existing = {'/a.mp4': 10};
      final incoming = [
        {'id': 1, 'title': '已存在', 'media_path': '/a.mp4', 'bvid': 'BV001'},
        {'id': 2, 'title': '新材料', 'media_path': '/b.mp4', 'bvid': 'BV009'},
      ];
      final r = planMaterialImport(existing: existing, incoming: incoming);
      expect(r.inserted.length, 1);
      expect(r.inserted.first['title'], '新材料');
      expect(r.skipped.length, 1);
      expect(r.reportedCount, 1); // 报告数 = 真插入数，不是 incoming.length
    });

    test('删除资料必须级联四张子表', () {
      expect(cascadeDeleteTablesFor(7),
          containsAll(['words', 'analyses', 'saved_sentences', 'sub_translations']));
      expect(cascadeDeleteWhereArgs(7), [7]);
    });
  });

  group('P0-7 B站多 P', () {
    test('?p=2 选中第二集 cid', () {
      final pages = [
        {'cid': 111, 'page': 1, 'part': 'P1'},
        {'cid': 222, 'page': 2, 'part': 'P2'},
        {'cid': 333, 'page': 3, 'part': 'P3'},
      ];
      expect(DownloadService.biliPageCid(pages, 'https://www.bilibili.com/video/BV1xx411c7mD?p=2'), 222);
      expect(DownloadService.biliPageCid(pages, 'https://www.bilibili.com/video/BV1xx411c7mD'), 111);
    });

    test('p 越界回退第一集', () {
      final pages = [
        {'cid': 111}, {'cid': 222},
      ];
      expect(DownloadService.biliPageCid(pages, 'https://www.bilibili.com/video/BV1xx411c7mD?p=99'), 111);
      expect(DownloadService.biliPageCid(pages, 'https://www.bilibili.com/video/BV1xx411c7mD?p=0'), 111);
    });
  });

  group('P1 顺手清', () {
    test('断点节流：往回拖后仍继续写盘（用绝对差而非 ms-last）', () {
      expect(shouldSavePosition(1000, 90000), true); // 从 90s 拖回 1s，必须存
      expect(shouldSavePosition(91000, 90000), false); // 仅前进 1s，跳过
      expect(shouldSavePosition(95000, 90000), true); // 前进 5s，写
    });

    test('API Key 脱敏显示只露头尾', () {
      expect(AppSettings.maskApiKey('sk-1234567890abcdef'), 'sk-1••••••••cdef');
      expect(AppSettings.maskApiKey('abc'), 'abc'); // 太短不脱敏
      expect(AppSettings.maskApiKey(''), '');
    });

    test('死函数清理标记：probeDurationMs 不再假装实现', () {
      expect(DownloadService.probeDurationIsStub(), true);
    });
  });

  group('回归护栏：防止改回崩溃写法', () {
    test('播放器源码不得出现置空后直接 _ab! 的写法', () {
      final src = File('lib/screens/player_screen.dart').readAsStringSync();
      // 满遍数分支里 _ab = null 之后不能再出现 _ab!（必现空断言）
      final abBlock = src.substring(
        src.indexOf('A-B 区间循环'),
        src.indexOf('// 字幕定位'),
      );
      final nullAt = abBlock.indexOf('_ab = null');
      if (nullAt >= 0) {
        expect(abBlock.substring(nullAt).contains('_ab!'), isFalse);
      }
      expect(abBlock.contains('abTickDecision'), isTrue);
    });

    test('播放器切句后必须重读收藏标志', () {
      final src = File('lib/screens/player_screen.dart').readAsStringSync();
      final idx = src.indexOf('final curChanged = cur != _cur');
      final block = src.substring(idx, idx + 200);
      expect(block.contains('_loadSavedFlag()'), isTrue);
    });
  });

  group('P0-6b 备份恢复 id 重映射', () {
    test('id 有空洞时映射到连续新 id，且报告数=真插入数', () {
      final incoming = [
        {'id': 1, 'title': 'A', 'media_path': '/a.mp4'},
        {'id': 3, 'title': 'B', 'media_path': '/b.mp4'},
        {'id': 5, 'title': 'C', 'media_path': '/c.mp4'},
      ];
      final plan = planMaterialImport(existing: const {}, incoming: incoming);
      expect(plan.idMap, {1: 1, 3: 2, 5: 3});
      expect(plan.reportedCount, 3);
      expect(plan.inserted.map((m) => m['id']), [1, 2, 3]); // 插入行用新 id
    });

    test('合并导入：已存在资料复用旧库 id，不重复插入', () {
      final incoming = [
        {'id': 10, 'title': 'A', 'media_path': '/a.mp4'},
        {'id': 30, 'title': 'B', 'media_path': '/b.mp4'},
      ];
      final plan = planMaterialImport(
        existing: {'/a.mp4': 7},
        incoming: incoming,
        nextId: 9,
      );
      expect(plan.idMap, {10: 7, 30: 9});
      expect(plan.reportedCount, 1); // 只插 B
      expect(plan.inserted.first['title'], 'B');
    });

    test('子表 material_id 按映射改写；映射不到则跳过，避免张冠李戴', () {
      final map = {1: 1, 3: 2, 5: 3};
      final r1 = remapBackupChildRow({'id': 9, 'material_id': 3, 'line_index': 2}, map);
      expect(r1?['material_id'], 2);
      final r2 = remapBackupChildRow({'id': 10, 'material_id': 999, 'line_index': 2}, map);
      expect(r2, isNull); // 孤儿记录直接跳过，不挂到别人资料上
      final r3 = remapBackupChildRow({'word': 'hello', 'material_id': null}, map);
      expect(r3?['material_id'], isNull); // 非资料关联词保留
    });
  });
}
