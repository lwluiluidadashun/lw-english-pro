class MaterialItem {
  int? id;
  String title;
  String kind; // video | audio
  String mediaPath;
  String? srtPath;
  int lastPosMs;
  int createdAt;
  int subOffsetMs; // 字幕时间偏移（毫秒）

  MaterialItem({
    this.id,
    required this.title,
    required this.kind,
    required this.mediaPath,
    this.srtPath,
    this.lastPosMs = 0,
    this.createdAt = 0,
    this.subOffsetMs = 0,
  });

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'title': title,
        'kind': kind,
        'media_path': mediaPath,
        'srt_path': srtPath,
        'last_pos_ms': lastPosMs,
        'created_at': createdAt,
        'sub_offset_ms': subOffsetMs,
      };

  factory MaterialItem.fromMap(Map<String, dynamic> m) => MaterialItem(
        id: m['id'] as int?,
        title: (m['title'] ?? '') as String,
        kind: (m['kind'] ?? 'video') as String,
        mediaPath: (m['media_path'] ?? '') as String,
        srtPath: m['srt_path'] as String?,
        lastPosMs: (m['last_pos_ms'] ?? 0) as int,
        createdAt: (m['created_at'] ?? 0) as int,
        subOffsetMs: (m['sub_offset_ms'] ?? 0) as int,
      );
}

class SubtitleLine {
  final int index;
  final Duration start;
  final Duration end;
  String text;
  String? translation;

  SubtitleLine({
    required this.index,
    required this.start,
    required this.end,
    required this.text,
    this.translation,
  });
}

class WordCard {
  int? id;
  String word;
  String phonetic;
  String meaning;
  String context;
  String contextTranslation; // 原句中文翻译（语境化复习）
  int timeMs; // 原句在资料中的位置（回原片听）
  int? materialId;
  int createdAt;
  int dueMs;
  double stability;
  double difficulty;
  int reps;
  int lapses;

  WordCard({
    this.id,
    required this.word,
    this.phonetic = '',
    this.meaning = '',
    this.context = '',
    this.contextTranslation = '',
    this.timeMs = 0,
    this.materialId,
    this.createdAt = 0,
    this.dueMs = 0,
    this.stability = 0,
    this.difficulty = 5,
    this.reps = 0,
    this.lapses = 0,
  });

  bool get isNew => reps == 0;

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'word': word,
        'phonetic': phonetic,
        'meaning': meaning,
        'context': context,
        'context_translation': contextTranslation,
        'time_ms': timeMs,
        'material_id': materialId,
        'created_at': createdAt,
        'due_ms': dueMs,
        'stability': stability,
        'difficulty': difficulty,
        'reps': reps,
        'lapses': lapses,
      };

  factory WordCard.fromMap(Map<String, dynamic> m) => WordCard(
        id: m['id'] as int?,
        word: (m['word'] ?? '') as String,
        phonetic: (m['phonetic'] ?? '') as String,
        meaning: (m['meaning'] ?? '') as String,
        context: (m['context'] ?? '') as String,
        contextTranslation: (m['context_translation'] ?? '') as String,
        timeMs: (m['time_ms'] ?? 0) as int,
        materialId: m['material_id'] as int?,
        createdAt: (m['created_at'] ?? 0) as int,
        dueMs: (m['due_ms'] ?? 0) as int,
        stability: ((m['stability'] ?? 0) as num).toDouble(),
        difficulty: ((m['difficulty'] ?? 5) as num).toDouble(),
        reps: (m['reps'] ?? 0) as int,
        lapses: (m['lapses'] ?? 0) as int,
      );
}

/// 难句收藏：保留原句、翻译与时间，可跳回原句反复练
class SavedSentence {
  int? id;
  int materialId;
  int lineIndex;
  String text;
  String translation;
  int timeMs;
  int createdAt;

  SavedSentence({
    this.id,
    required this.materialId,
    required this.lineIndex,
    required this.text,
    this.translation = '',
    this.timeMs = 0,
    int? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'material_id': materialId,
        'line_index': lineIndex,
        'text': text,
        'translation': translation,
        'time_ms': timeMs,
        'created_at': createdAt,
      };

  factory SavedSentence.fromMap(Map<String, dynamic> m) => SavedSentence(
        id: m['id'] as int?,
        materialId: (m['material_id'] ?? 0) as int,
        lineIndex: (m['line_index'] ?? 0) as int,
        text: (m['text'] ?? '') as String,
        translation: (m['translation'] ?? '') as String,
        timeMs: (m['time_ms'] ?? 0) as int,
        createdAt: (m['created_at'] ?? 0) as int,
      );
}

class DailyStat {
  String date; // yyyy-MM-dd
  int seconds;
  int reviews;
  int newWords;

  DailyStat({
    required this.date,
    this.seconds = 0,
    this.reviews = 0,
    this.newWords = 0,
  });

  Map<String, dynamic> toMap() =>
      {'date': date, 'seconds': seconds, 'reviews': reviews, 'new_words': newWords};

  factory DailyStat.fromMap(Map<String, dynamic> m) => DailyStat(
        date: (m['date'] ?? '') as String,
        seconds: (m['seconds'] ?? 0) as int,
        reviews: (m['reviews'] ?? 0) as int,
        newWords: (m['new_words'] ?? 0) as int,
      );
}
