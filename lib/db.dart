import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'ai_request.dart';
import 'models.dart';

/// 备份载荷组装（纯函数，便于断言 analyses 与 version 必存在）。
Map<String, dynamic> buildBackupPayload({
  required Iterable materials,
  required Iterable words,
  required Iterable stats,
  required Iterable sentences,
  required Iterable analyses,
  required Iterable subTranslations,
  required DateTime now,
}) => {
  'app': 'engpro',
  // v4：备份带上已持久化的 AI 译文，否则「重开还在」但备份恢复后仍然丢。
  'version': 4,
  'exported_at': now.toIso8601String(),
  'materials': materials.toList(),
  'words': words.toList(),
  'daily_stats': stats.toList(),
  'saved_sentences': sentences.toList(),
  'analyses': analyses.toList(),
  'sub_translations': subTranslations.toList(),
};

/// 导入材料计划：按 media_path 去重，返回真正要插入的行与报告数。
/// 关键是 idMap：备份材料的旧 id → 恢复后库里的真实 id。
/// 备份若有 id 空洞（删过资料）或合并进已有库，子表必须按此映射改写，
/// 否则生词/句解/收藏会张冠李戴或变成孤儿。
typedef MaterialImportPlan = ({
  List<Map<String, dynamic>> inserted,
  List<Map<String, dynamic>> skipped,
  Map<int, int> idMap,
  int reportedCount,
});

MaterialImportPlan planMaterialImport({
  required Map<String, int> existing,
  required Iterable<Map<String, dynamic>> incoming,
  int nextId = 1,
}) {
  final inserted = <Map<String, dynamic>>[];
  final skipped = <Map<String, dynamic>>[];
  final idMap = <int, int>{};
  var cursor = nextId;
  for (final m in incoming) {
    final key = (m['media_path'] ?? '').toString();
    final oldId = (m['id'] as num?)?.toInt();
    if (key.isNotEmpty && existing.containsKey(key)) {
      skipped.add(m);
      if (oldId != null) idMap[oldId] = existing[key]!;
      continue;
    }
    final row = Map<String, dynamic>.from(m);
    final newId = cursor++;
    row['id'] = newId; // 显式写入新 id，保证 idMap 与库中实际 id 一致
    inserted.add(row);
    if (oldId != null) idMap[oldId] = newId;
  }
  return (
    inserted: inserted,
    skipped: skipped,
    idMap: idMap,
    reportedCount: inserted.length,
  );
}

/// 子表记录的 material_id 按 idMap 改写。
/// 映射不到（原资料已不在备份里）则返回 null，让调用方跳过，
/// 绝不保留可能指向别人资料的旧 id。
Map<String, dynamic>? remapBackupChildRow(
  Map<String, dynamic> row,
  Map<int, int> idMap,
) {
  final raw = row['material_id'];
  if (raw == null) return row; // 非资料关联记录（如通用生词）原样保留
  final oldId = (raw as num).toInt();
  final newId = idMap[oldId];
  if (newId == null) return null;
  final out = Map<String, dynamic>.from(row)..['material_id'] = newId;
  return out;
}

/// 删除资料时必须级联清理的子表。
List<String> cascadeDeleteTablesFor(int materialId) => materialId > 0
    ? ['words', 'analyses', 'saved_sentences', 'sub_translations']
    : const [];

List<int> cascadeDeleteWhereArgs(int materialId) =>
    materialId > 0 ? [materialId] : const [];

String todayStr([DateTime? d]) {
  final t = d ?? DateTime.now();
  final m = t.month.toString().padLeft(2, '0');
  final dd = t.day.toString().padLeft(2, '0');
  return '${t.year}-$m-$dd';
}

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();
  static Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dir, 'engpro.db'),
      version: 6,
      onCreate: (d, v) async {
        await d.execute('''CREATE TABLE materials(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          title TEXT, kind TEXT, media_path TEXT, srt_path TEXT,
          last_pos_ms INTEGER DEFAULT 0, created_at INTEGER,
          sub_offset_ms INTEGER DEFAULT 0)''');
        await d.execute('''CREATE TABLE words(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          word TEXT, phonetic TEXT, meaning TEXT, context TEXT,
          context_translation TEXT DEFAULT '', time_ms INTEGER DEFAULT 0,
          material_id INTEGER, created_at INTEGER, due_ms INTEGER,
          stability REAL DEFAULT 0, difficulty REAL DEFAULT 5,
          reps INTEGER DEFAULT 0, lapses INTEGER DEFAULT 0)''');
        await d.execute('''CREATE TABLE daily_stats(
          date TEXT PRIMARY KEY, seconds INTEGER DEFAULT 0,
          reviews INTEGER DEFAULT 0, new_words INTEGER DEFAULT 0)''');
        await d.execute('''CREATE TABLE analyses(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          material_id INTEGER, line_index INTEGER, payload TEXT,
          source TEXT, source_text TEXT NOT NULL DEFAULT '', updated_at INTEGER,
          UNIQUE(material_id, line_index))''');
        await d.execute('''CREATE TABLE saved_sentences(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          material_id INTEGER, line_index INTEGER, text TEXT,
          translation TEXT DEFAULT '', time_ms INTEGER DEFAULT 0,
          created_at INTEGER,
          UNIQUE(material_id, line_index))''');
        await d.execute('''CREATE TABLE sub_translations(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          material_id INTEGER, line_index INTEGER,
          translation TEXT NOT NULL, source_text TEXT NOT NULL DEFAULT '',
          updated_at INTEGER,
          UNIQUE(material_id, line_index))''');
      },
      onUpgrade: (d, from, to) async {
        if (from < 2) {
          try {
            await d.execute('ALTER TABLE materials ADD COLUMN sub_offset_ms INTEGER DEFAULT 0');
          } catch (_) {}
        }
        if (from < 3) {
          try {
            await d.execute('''CREATE TABLE analyses(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              material_id INTEGER, line_index INTEGER, payload TEXT,
              source TEXT, source_text TEXT NOT NULL DEFAULT '', updated_at INTEGER,
              UNIQUE(material_id, line_index))''');
          } catch (_) {}
        }
        if (from < 4) {
          for (final sql in [
            "ALTER TABLE words ADD COLUMN context_translation TEXT DEFAULT ''",
            'ALTER TABLE words ADD COLUMN time_ms INTEGER DEFAULT 0',
            '''CREATE TABLE saved_sentences(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              material_id INTEGER, line_index INTEGER, text TEXT,
              translation TEXT DEFAULT '', time_ms INTEGER DEFAULT 0,
              created_at INTEGER,
              UNIQUE(material_id, line_index))''',
          ]) {
            try {
              await d.execute(sql);
            } catch (_) {}
          }
        }
        if (from < 5) {
          try {
            await d.execute('''CREATE TABLE sub_translations(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              material_id INTEGER, line_index INTEGER,
              translation TEXT NOT NULL, source_text TEXT NOT NULL DEFAULT '',
              updated_at INTEGER,
              UNIQUE(material_id, line_index))''');
          } catch (_) {}
        }
        if (from < 6) {
          // 只加列、不重建表、不迁数据：存量老行的 source_text 为 DEFAULT ''，
          // 按口径 A「空指纹＝信任旧行为」放行，不丢已有句解。
          try {
            await d.execute(
                "ALTER TABLE analyses ADD COLUMN source_text TEXT NOT NULL DEFAULT ''");
          } catch (_) {}
        }
      },
    );
    return _db!;
  }

  // ---------- materials ----------
  Future<List<MaterialItem>> listMaterials() async {
    final d = await db;
    final rows = await d.query('materials', orderBy: 'created_at DESC');
    return rows.map(MaterialItem.fromMap).toList();
  }

  Future<int> insertMaterial(MaterialItem m) async {
    final d = await db;
    return d.insert('materials', m.toMap());
  }

  Future<void> deleteMaterial(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      for (final table in cascadeDeleteTablesFor(id)) {
        await txn.delete(table, where: 'material_id = ?', whereArgs: cascadeDeleteWhereArgs(id));
      }
      await txn.delete('materials', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> updateMaterialPos(int id, int ms) async {
    final d = await db;
    await d.update('materials', {'last_pos_ms': ms}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateMaterialSrt(int id, String? srtPath) async {
    final d = await db;
    await d.update('materials', {'srt_path': srtPath}, where: 'id = ?', whereArgs: [id]);
  }

  /// 重命名资料库条目
  Future<void> renameMaterial(int id, String title) async {
    final d = await db;
    await d.update('materials', {'title': title}, where: 'id = ?', whereArgs: [id]);
  }

  /// 保存字幕时间偏移（毫秒，正数=字幕往后）
  Future<void> updateMaterialOffset(int id, int offsetMs) async {
    final d = await db;
    await d.update('materials', {'sub_offset_ms': offsetMs}, where: 'id = ?', whereArgs: [id]);
  }

  // ---------- analyses（句解结果，在线与离线统一存这里） ----------

  /// 读取某条字幕的句解结果。[currentText] 是当前字幕该行英文；
  /// 传了才做指纹比对（口径 A：空指纹放行、非空且对不上判失效，不串句）。
  Future<String?> getAnalysis(int materialId, int lineIndex,
      {String? currentText}) async {
    final d = await db;
    final rows = await d.query('analyses',
        where: 'material_id = ? AND line_index = ?',
        whereArgs: [materialId, lineIndex],
        limit: 1);
    if (rows.isEmpty) return null;
    if (!analysisSourceMatches(
        (rows.first['source_text'] ?? '').toString(), currentText ?? '')) {
      return null;
    }
    return rows.first['payload'] as String?;
  }

  /// 读取整份资料的所有句解；[texts] 为当前字幕英文，按同一判定过滤过期行。
  /// 不传时行为与旧版一致（备份/无字幕场景零回归）。
  Future<Map<int, String>> listAnalyses(int materialId,
      {List<String>? texts}) async {
    final d = await db;
    final rows = await d.query('analyses', where: 'material_id = ?', whereArgs: [materialId]);
    final out = <int, String>{};
    for (final r in rows) {
      final i = (r['line_index'] ?? 0) as int;
      final cur = texts != null && i >= 0 && i < texts.length ? texts[i] : '';
      if (!analysisSourceMatches((r['source_text'] ?? '').toString(), cur)) continue;
      out[i] = (r['payload'] ?? '') as String;
    }
    return out;
  }

  /// 每个已解析句子的来源（online / import / whole / ondevice），
  /// 供端侧解析前判「哪些行可以写」，避免差结果覆盖已有的在线/导入结果。
  /// 同样按指纹过滤：换字幕后的过期来源不能挡住重新解析。
  Future<Map<int, String>> listAnalysisSources(int materialId,
      {List<String>? texts}) async {
    final d = await db;
    final rows = await d.query('analyses',
        columns: ['line_index', 'source', 'source_text'],
        where: 'material_id = ?', whereArgs: [materialId]);
    final out = <int, String>{};
    for (final r in rows) {
      final i = (r['line_index'] ?? 0) as int;
      final cur = texts != null && i >= 0 && i < texts.length ? texts[i] : '';
      if (!analysisSourceMatches((r['source_text'] ?? '').toString(), cur)) continue;
      out[i] = (r['source'] ?? '') as String;
    }
    return out;
  }

  /// 保存句解结果；[sourceText] 是保存时的英文原句，换字幕后靠它防串句。
  Future<void> saveAnalysis(
    int materialId,
    int lineIndex,
    String payload, {
    String source = 'online',
    String sourceText = '',
  }) async {
    final d = await db;
    await d.insert(
      'analyses',
      {
        'material_id': materialId,
        'line_index': lineIndex,
        'payload': payload,
        'source': source,
        'source_text': sourceText,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 批量写入全篇句解（单事务，避免逐条写盘）。[items] 为 行号→payload，
  /// [lines] 为当前字幕英文，按行号一起存内容指纹。
  Future<void> saveAnalysesBatch(
    int materialId,
    Map<int, String> items, {
    String source = 'whole',
    List<String>? lines,
  }) async {
    if (items.isEmpty) return;
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await d.transaction((txn) async {
      final batch = txn.batch();
      for (final e in items.entries) {
        batch.insert(
          'analyses',
          {
            'material_id': materialId,
            'line_index': e.key,
            'payload': e.value,
            'source': source,
            'source_text':
                lines != null && e.key >= 0 && e.key < lines.length ? lines[e.key] : '',
            'updated_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// 删除某条字幕的句解
  Future<void> deleteAnalysis(int materialId, int lineIndex) async {
    final d = await db;
    await d.delete('analyses',
        where: 'material_id = ? AND line_index = ?', whereArgs: [materialId, lineIndex]);
  }

  // ---------- sub_translations（AI 生成的中文译文，重开不再重做） ----------

  /// 读取整份资料已持久化的 AI 译文：行号 → (保存时英文原句, 中文)。
  Future<Map<int, SavedTranslation>> listTranslations(int materialId) async {
    final d = await db;
    final rows = await d.query('sub_translations',
        where: 'material_id = ?', whereArgs: [materialId]);
    final out = <int, SavedTranslation>{};
    for (final r in rows) {
      final t = (r['translation'] ?? '').toString();
      if (t.trim().isEmpty) continue;
      out[(r['line_index'] ?? 0) as int] =
          SavedTranslation((r['source_text'] ?? '').toString(), t);
    }
    return out;
  }

  /// 批量 upsert 译文（单事务）。[lines] 是当前字幕英文原文，按行号一起存，
  /// 换字幕后 `planTranslationOverlay` 才能判出「旧译文不该串到新句子上」。
  /// 空译文不写，避免把已有译文清掉。
  Future<void> saveTranslationBatch(
    int materialId,
    Map<int, String> items, {
    required List<String> lines,
  }) async {
    final clean = {
      for (final e in items.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    };
    if (clean.isEmpty) return;
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await d.transaction((txn) async {
      final batch = txn.batch();
      for (final e in clean.entries) {
        batch.insert(
          'sub_translations',
          {
            'material_id': materialId,
            'line_index': e.key,
            'translation': e.value,
            'source_text': e.key >= 0 && e.key < lines.length ? lines[e.key] : '',
            'updated_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  // ---------- words ----------
  Future<List<WordCard>> listWords() async {
    final d = await db;
    final rows = await d.query('words', orderBy: 'created_at DESC');
    return rows.map(WordCard.fromMap).toList();
  }

  Future<List<WordCard>> dueWords(int nowMs) async {
    final d = await db;
    final rows = await d.query('words',
        where: 'due_ms <= ?', whereArgs: [nowMs], orderBy: 'due_ms ASC');
    return rows.map(WordCard.fromMap).toList();
  }

  Future<int> countWords() async {
    final d = await db;
    return Sqflite.firstIntValue(await d.rawQuery('SELECT COUNT(*) FROM words')) ?? 0;
  }

  Future<int> countDue(int nowMs) async {
    final d = await db;
    return Sqflite.firstIntValue(
            await d.rawQuery('SELECT COUNT(*) FROM words WHERE due_ms <= ?', [nowMs])) ??
        0;
  }

  Future<WordCard?> findWord(String word) async {
    final d = await db;
    final rows = await d.query('words', where: 'word = ?', whereArgs: [word], limit: 1);
    if (rows.isEmpty) return null;
    return WordCard.fromMap(rows.first);
  }

  Future<int> insertWord(WordCard w) async {
    final d = await db;
    return d.insert('words', w.toMap());
  }

  Future<void> updateWord(WordCard w) async {
    final d = await db;
    await d.update('words', w.toMap(), where: 'id = ?', whereArgs: [w.id]);
  }

  Future<void> deleteWord(int id) async {
    final d = await db;
    await d.delete('words', where: 'id = ?', whereArgs: [id]);
  }

  // ---------- saved sentences（难句收藏） ----------
  Future<List<SavedSentence>> listSentences({int? materialId}) async {
    final d = await db;
    final rows = await d.query('saved_sentences',
        where: materialId == null ? null : 'material_id = ?',
        whereArgs: materialId == null ? null : [materialId],
        orderBy: 'created_at DESC');
    return rows.map(SavedSentence.fromMap).toList();
  }

  Future<bool> isSentenceSaved(int materialId, int lineIndex) async {
    final d = await db;
    final rows = await d.query('saved_sentences',
        where: 'material_id = ? AND line_index = ?',
        whereArgs: [materialId, lineIndex], limit: 1);
    return rows.isNotEmpty;
  }

  /// 收藏难句；同资料同句只保留一条，重复调用只更新文本与翻译
  Future<void> saveSentence(SavedSentence s) async {
    final d = await db;
    await d.insert('saved_sentences', s.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteSentence(int id) async {
    final d = await db;
    await d.delete('saved_sentences', where: 'id = ?', whereArgs: [id]);
  }

  /// 把词的语境补上翻译与时间点（查词时可能先存词、后加载翻译）
  Future<void> updateWordContext(int id, String translation, int timeMs) async {
    final d = await db;
    await d.update('words',
        {'context_translation': translation, 'time_ms': timeMs},
        where: 'id = ?', whereArgs: [id]);
  }

  // ---------- daily stats ----------
  Future<DailyStat> getStat(String date) async {
    final d = await db;
    final rows = await d.query('daily_stats', where: 'date = ?', whereArgs: [date], limit: 1);
    if (rows.isEmpty) return DailyStat(date: date);
    return DailyStat.fromMap(rows.first);
  }

  Future<void> _bump(String date, String col, int delta) async {
    final d = await db;
    await d.execute(
        'INSERT INTO daily_stats(date,$col) VALUES(?,?) ON CONFLICT(date) DO UPDATE SET $col = $col + ?',
        [date, delta, delta]);
  }

  Future<void> addSeconds(int sec) => _bump(todayStr(), 'seconds', sec);
  Future<void> addReview() => _bump(todayStr(), 'reviews', 1);
  Future<void> addNewWord() => _bump(todayStr(), 'new_words', 1);

  Future<Map<String, DailyStat>> allStats() async {
    final d = await db;
    final rows = await d.query('daily_stats');
    final out = <String, DailyStat>{};
    for (final r in rows) {
      final s = DailyStat.fromMap(r);
      out[s.date] = s;
    }
    return out;
  }

  // ---------- backup ----------
  Future<Map<String, dynamic>> exportAll() async {
    final d = await db;
    return buildBackupPayload(
      materials: await d.query('materials'),
      words: await d.query('words'),
      stats: await d.query('daily_stats'),
      sentences: await d.query('saved_sentences'),
      analyses: await d.query('analyses'),
      subTranslations: await d.query('sub_translations'),
      now: DateTime.now(),
    );
  }

  Future<Map<String, int>> importAll(Map<String, dynamic> data, {bool merge = true}) async {
    final d = await db;
    var words = 0, stats = 0, materials = 0;
    await d.transaction((txn) async {
      if (!merge) {
        await txn.delete('words');
        await txn.delete('daily_stats');
      }
      // ① 先建立材料 idMap：备份旧 id → 库中真实 id
      final ms = (data['materials'] as List?) ?? [];
      final existingRows = await txn.query('materials');
      final existingKeys = <String, int>{
        for (final r in existingRows) (r['media_path'] ?? '').toString(): (r['id'] as int?) ?? 0,
      };
      var maxId = 0;
      for (final r in existingRows) {
        final id = (r['id'] as num?)?.toInt() ?? 0;
        if (id > maxId) maxId = id;
      }
      final plan = planMaterialImport(
        existing: existingKeys,
        incoming: ms.map((m) => (m as Map).cast<String, dynamic>()),
        nextId: maxId + 1,
      );
      for (final m in plan.inserted) {
        await txn.insert('materials', m); // 已带新 id，不再 remove
      }
      materials = plan.reportedCount;
      final idMap = plan.idMap;

      // ② 子表按 idMap 改写 material_id；映射不到的记录跳过，避免挂到别人资料上
      final ws = (data['words'] as List?) ?? [];
      for (final w in ws) {
        final raw = (w as Map).cast<String, dynamic>();
        final m = remapBackupChildRow(raw, idMap);
        if (m == null) continue;
        final existing = await txn.query('words', where: 'word = ?', whereArgs: [m['word']]);
        if (existing.isEmpty) {
          final row = Map<String, dynamic>.from(m)..remove('id');
          await txn.insert('words', row);
          words++;
        }
      }
      final ss = (data['daily_stats'] as List?) ?? [];
      for (final s in ss) {
        final m = (s as Map).cast<String, dynamic>();
        final ex = await txn.query('daily_stats', where: 'date = ?', whereArgs: [m['date']]);
        if (ex.isEmpty) {
          await txn.insert('daily_stats', m);
        } else {
          await txn.update('daily_stats', {
            'seconds': ((ex.first['seconds'] ?? 0) as int) + ((m['seconds'] ?? 0) as int),
            'reviews': ((ex.first['reviews'] ?? 0) as int) + ((m['reviews'] ?? 0) as int),
            'new_words':
                ((ex.first['new_words'] ?? 0) as int) + ((m['new_words'] ?? 0) as int),
          }, where: 'date = ?', whereArgs: [m['date']]);
        }
        stats++;
      }
      for (final key in ['saved_sentences', 'analyses', 'sub_translations']) {
        final rows = (data[key] as List?) ?? [];
        for (final raw in rows) {
          final m = remapBackupChildRow((raw as Map).cast<String, dynamic>(), idMap);
          if (m == null) continue;
          final ex = await txn.query(key,
              where: 'material_id = ? AND line_index = ?',
              whereArgs: [m['material_id'], m['line_index']]);
          if (ex.isEmpty) {
            final row = Map<String, dynamic>.from(m)..remove('id');
            await txn.insert(key, row);
          }
        }
      }
    });
    return {'words': words, 'stats': stats, 'materials': materials};
  }
}
