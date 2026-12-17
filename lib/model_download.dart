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

/// ggml 模型文件名。
String modelFileName(String modelName) => 'ggml-$modelName.bin';

/// 模型下载 URL。
String modelDownloadUrl(String host, String modelName) =>
    '${host.replaceAll(RegExp(r'/$'), '')}/${modelFileName(modelName)}';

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
    default:
      return 0;
  }
}

/// 全部可选档位（供 UI 列表；顺序从快到准）。
const List<String> kAllWhisperModels = [
  'tiny',
  'base',
  'small',
  'medium',
  'large-v1',
  'large-v2',
];

List<String> allWhisperModels() => List.unmodifiable(kAllWhisperModels);

/// 档位展示文案（名称 + 体积 + 特点）。
String whisperModelLabel(String modelName) {
  final mb = expectedModelBytes(modelName) / 1024 / 1024;
  return switch (modelName) {
    'tiny' => 'tiny · ${mb.toStringAsFixed(0)}MB · 最快',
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
