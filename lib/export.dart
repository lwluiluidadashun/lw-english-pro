import 'dart:io';

import 'db.dart';
import 'learning.dart';
import 'models.dart';

/// 导出文件名：带日期，避免覆盖以前的导出
String exportFileName(String kind, DateTime now) {
  final y = now.year.toString();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return '李武英语进阶_${kind}_$y$m$d.csv';
}

/// 生词本 CSV：词/音标/释义/原句/翻译/时间点。带 UTF-8 BOM，Excel 直接打开不乱码。
String wordsCsv(List<WordCard> cards) {
  final buf = StringBuffer('\uFEFF');
  buf.writeln(csvLine(['单词', '音标', '释义', '原句', '原句翻译', '时间点', '复习次数']));
  for (final w in cards) {
    buf.writeln(csvLine([
      w.word,
      w.phonetic,
      w.meaning,
      w.context,
      w.contextTranslation,
      w.timeMs > 0 ? _stamp(w.timeMs) : '',
      w.reps,
    ]));
  }
  return buf.toString();
}

/// 难句 CSV：原句/翻译/时间点。
String sentencesCsv(List<SavedSentence> rows) {
  final buf = StringBuffer('\uFEFF');
  buf.writeln(csvLine(['原句', '中文翻译', '时间点', '句序号']));
  for (final s in rows) {
    buf.writeln(csvLine([
      s.text,
      s.translation,
      s.timeMs > 0 ? _stamp(s.timeMs) : '',
      s.lineIndex,
    ]));
  }
  return buf.toString();
}

String _stamp(int ms) {
  final total = ms ~/ 1000;
  return '${(total ~/ 60).toString().padLeft(2, '0')}:${(total % 60).toString().padLeft(2, '0')}';
}

/// 写导出文件到用户选的目录，返回完整路径
Future<String> writeExport(String path, String csv) async {
  final f = File(path);
  await f.writeAsString(csv, mode: FileMode.write, flush: true);
  return f.path;
}

/// 便捷：从数据库直接生成两份 CSV 文本
Future<String> buildWordsCsv() async =>
    wordsCsv(await AppDb.instance.listWords());
Future<String> buildSentencesCsv() async =>
    sentencesCsv(await AppDb.instance.listSentences());
