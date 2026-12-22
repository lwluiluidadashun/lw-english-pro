/// 端侧 ASR 模型下载的纯函数层：文件名、期望大小、本地文件状态、进度文案。
/// 只做纯计算，不碰 IO / UI，便于单测。
library;

/// 本地模型文件状态。
enum ModelFileState {
  /// 文件不存在，需要下载
  missing,

  /// 文件存在且大小正确，可直接复用
  complete,

  /// 文件存在但大小不对（下载中断留下的残文件），必须删除后重下
  corrupt,
}

/// 国内可用的模型镜像（README 官方推荐，实测 200 可用）。
const String kModelHost =
    'https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main';

/// q8 量化档的逻辑名（下载 ggml-base-q8_0.bin，落盘成 ggml-base.bin 放独立目录）。
/// 为什么落盘名去掉 -q8_0：whisper_flutter_new 的 WhisperModel 枚举只有 base，
/// 库按 ggml-base.bin 找文件；原生层按文件内容识别量化类型，不认文件名后缀。
const String kQuantizedBaseName = 'base-q8';

/// 是否量化档（需要独立目录 + 特殊下载名）。
bool isQuantizedModel(String name) => name == kQuantizedBaseName;

/// 库枚举名：量化档复用 base，其余原样。传给 Whisper(model:) 用。
String libModelName(String name) => isQuantizedModel(name) ? 'base' : name;

/// 独立目录后缀：量化档单独放，避免覆盖同名的标准 f16 模型；标准档为空。
String modelDirSuffix(String name) => isQuantizedModel(name) ? name : '';

/// 下载用的远端文件名（含 -q8_0 后缀）。
String remoteModelFileName(String name) =>
    isQuantizedModel(name) ? 'ggml-base-q8_0.bin' : 'ggml-$name.bin';

/// 落盘到本地的文件名。量化档落盘成 ggml-base.bin（库按此名加载）。
String modelFileName(String name) => 'ggml-${libModelName(name)}.bin';

/// 模型下载 URL。
String modelDownloadUrl(String host, String modelName) =>
    '${host.replaceAll(RegExp(r'/$'), '')}/${remoteModelFileName(modelName)}';

/// 模型文件精确字节数（2026-12-16 从镜像源 HEAD 实测）。
/// 未知模型返回 0，表示不做大小校验。
int expectedModelBytes(String modelName) {
  switch (modelName) {
    case 'tiny':
      return 77691713;
    case 'base':
      return 147951465;
    case 'small':
      return 487601967;
    case 'medium':
      return 1533763059;
    case 'large-v1':
      return 3094623691;
    case 'large-v2':
      return 3094623691;
    case 'base-q8':
      return 81768585; // 镜像源 HEAD 实测 2026-12-19
    default:
      return 0;
  }
}

/// 可选档位（供「生成字幕」选择列表；顺序从快到准）。
/// medium / large 在手机端慢到不可用（769M / 1.55B 参数），已从选择列表移除，
/// 但保留在 [kCleanableModelNames] 里，让历史已下载的文件仍能被清理。
/// base-q8 插在 tiny 与 base 之间：比 base 快、体积约 55%，精度略降。
const List<String> kAllWhisperModels = [
  'tiny',
  'base-q8',
  'base',
  'small',
];

List<String> allWhisperModels() => List.unmodifiable(kAllWhisperModels);

/// 可清理档位（含已从选择列表移除的 medium / large）。
/// 目的：手机上可能残留历史下载的大模型（合计约 7GB），清理页必须看得见、删得掉。
/// 与选择列表分离是硬口径——删选项 ≠ 断掉清理手段。
const List<String> kCleanableModelNames = [
  'tiny',
  'base-q8',
  'base',
  'small',
  'medium',
  'large-v1',
  'large-v2',
];

/// 模型文件相对 supportDir 的路径（供清理页定位）。
/// 标准档在根目录；量化档在 asr/models/<档位>/ 子目录，两者互不覆盖。
String modelRelativePath(String name) {
  final suffix = modelDirSuffix(name);
  return suffix.isEmpty ? modelFileName(name) : 'asr/models/$suffix/${modelFileName(name)}';
}

/// 体积展示：≥1GB 用 GB，否则 MB；0 显示 0 MB。
String formatModelSize(int bytes) {
  if (bytes <= 0) return '0 MB';
  final mb = bytes / 1024 / 1024;
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
  return '${mb.round()} MB';
}

/// 档位展示文案（名称 + 体积 + 特点）。
String whisperModelLabel(String modelName) {
  final mb = expectedModelBytes(modelName) / 1024 / 1024;
  return switch (modelName) {
    'tiny' => 'tiny · ${mb.toStringAsFixed(0)}MB · 最快',
    'base-q8' => 'base-q8 · ${mb.toStringAsFixed(0)}MB · 量化加速（推荐试）',
    'base' => 'base · ${mb.toStringAsFixed(0)}MB · 均衡',
    'small' => 'small · ${mb.toStringAsFixed(0)}MB · 更准',
    'medium' => 'medium · ${mb.round()}MB · 高精度',
    'large-v1' => 'large-v1 · ${mb.round()}MB · 最高精度/慢',
    'large-v2' => 'large-v2 · ${mb.round()}MB · 最高精度/慢',
    _ => modelName,
  };
}

/// 判定本地模型文件是否可用。大小不吻合一律视为残文件。
ModelFileState modelFileState({
  required bool exists,
  required int size,
  required int expected,
}) {
  if (!exists) return ModelFileState.missing;
  if (expected > 0 && size != expected) return ModelFileState.corrupt;
  if (size <= 0) return ModelFileState.corrupt;
  return ModelFileState.complete;
}

String _mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1);

/// 真实下载进度文案；[total] <= 0 表示总量未知。
String formatDownloadProgress(int received, int total) {
  final got = '${_mb(received)} MB';
  if (total <= 0) return '已下载 $got';
  final pct = (received * 100 ~/ total).clamp(0, 100);
  return '已下载 ${_mb(received)} / ${_mb(total)} MB（$pct%）';
}
