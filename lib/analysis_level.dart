/// 语法分析目标档位：只向提示词追加「讲解深度」的约束文字，不改输出 schema。
///
/// 口径：解析结果仍是 translation / structure / phrases / grammar 四块，档位不改变字段、
/// 不新增栏目；默认档 instruction 为空 ⇒ 覆盖安装后老用户行为零回归。
/// 纯函数层，不碰 IO / UI，便于单测；端侧 0.5B 小模型刻意不接档位（见 ondevice_llm.dart 注释）。
library;

class AnalysisLevel {
  final String id;
  final String label;
  final String instruction;
  const AnalysisLevel(this.id, this.label, this.instruction);
}

const List<AnalysisLevel> kAnalysisLevels = [
  AnalysisLevel('general', '通用精读', ''),
  AnalysisLevel(
      'middle', '中学基础', '讲解面向中学生：用中学语法术语说明句子成分、时态与常见从句，不使用大学以上术语。'),
  AnalysisLevel(
      'gaokao', '高中 / 高考', '讲解面向高中生与高考：标出高考常考句型、长难句主干、非谓语、从句、虚拟语气等考点及易错点。'),
  AnalysisLevel(
      'cet4', '大学英语四级', '讲解面向大学英语四级考生：标出 CET-4 高频词汇搭配、长难句结构与语法考点，并给出易错提示。'),
];

const String kDefaultAnalysisLevel = 'general';

bool isValidAnalysisLevel(String? id) => kAnalysisLevels.any((e) => e.id == id);

/// 未知档位一律回落空约束（＝通用精读），绝不把脏值拼进提示词。
String analysisLevelInstruction(String? id) {
  for (final l in kAnalysisLevels) {
    if (l.id == id) return l.instruction;
  }
  return '';
}

String analysisLevelLabel(String? id) {
  for (final l in kAnalysisLevels) {
    if (l.id == id) return l.label;
  }
  return kAnalysisLevels.first.label;
}

/// 约束文字拼在提示词最前面：全篇提示词按「句子如下：」切 system/user，
/// 放末尾会污染 user 部分的句子列表。空约束原样返回。
String withAnalysisLevel(String prompt, String? level) {
  final s = analysisLevelInstruction(level);
  return s.isEmpty ? prompt : '$s\n$prompt';
}
