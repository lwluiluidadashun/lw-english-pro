import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'models.dart';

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
      version: 4,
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
          source TEXT, updated_at INTEGER,
          UNIQUE(material_id, line_index))''');
        await d.execute('''CREATE TABLE saved_sentences(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          material_id INTEGER, line_index INTEGER, text TEXT,
          translation TEXT DEFAULT '', time_ms INTEGER DEFAULT 0,
          created_at INTEGER,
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
              source TEXT, updated_at INTEGER,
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
    await d.delete('materials', where: 'id = ?', whereArgs: [id]);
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

  /// 读取某条字幕的句解结果
  Future<String?> getAnalysis(int materialId, int lineIndex) async {
    final d = await db;
    final rows = await d.query('analyses',
        where: 'material_id = ? AND line_index = ?',
        whereArgs: [materialId, lineIndex],
        limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['payload'] as String?;
  }

  /// 读取整份资料的所有句解
  Future<Map<int, String>> listAnalyses(int materialId) async {
    final d = await db;
    final rows = await d.query('analyses', where: 'material_id = ?', whereArgs: [materialId]);
    final out = <int, String>{};
    for (final r in rows) {
      out[(r['line_index'] ?? 0) as int] = (r['payload'] ?? '') as String;
    }
    return out;
  }

  /// 保存句解结果
  Future<void> saveAnalysis(
    int materialId,
    int lineIndex,
    String payload, {
    String source = 'online',
  }) async {
    final d = await db;
    await d.insert(
      'analyses',
      {
        'material_id': materialId,
        'line_index': lineIndex,
        'payload': payload,
        'source': source,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 删除某条字幕的句解
  Future<void> deleteAnalysis(int materialId, int lineIndex) async {
    final d = await db;
    await d.delete('analyses',
        where: 'material_id = ? AND line_index = ?', whereArgs: [materialId, lineIndex]);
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
    final materials = await d.query('materials');
    final words = await d.query('words');
    final stats = await d.query('daily_stats');
    final sentences = await d.query('saved_sentences');
    return {
      'app': 'engpro',
      'version': 2,
      'exported_at': DateTime.now().toIso8601String(),
      'materials': materials,
      'words': words,
      'daily_stats': stats,
      'saved_sentences': sentences,
    };
  }

  Future<Map<String, int>> importAll(Map<String, dynamic> data, {bool merge = true}) async {
    final d = await db;
    var words = 0, stats = 0, materials = 0;
    await d.transaction((txn) async {
      if (!merge) {
        await txn.delete('words');
        await txn.delete('daily_stats');
      }
      final ws = (data['words'] as List?) ?? [];
      for (final w in ws) {
        final m = (w as Map).cast<String, dynamic>();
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
      final ss2 = (data['saved_sentences'] as List?) ?? [];
      for (final s in ss2) {
        final m = (s as Map).cast<String, dynamic>();
        final ex = await txn.query('saved_sentences',
            where: 'material_id = ? AND line_index = ?',
            whereArgs: [m['material_id'], m['line_index']]);
        if (ex.isEmpty) {
          final row = Map<String, dynamic>.from(m)..remove('id');
          await txn.insert('saved_sentences', row);
        }
      }
      final ms = (data['materials'] as List?) ?? [];
      materials = ms.length;
    });
    return {'words': words, 'stats': stats, 'materials': materials};
  }
}
