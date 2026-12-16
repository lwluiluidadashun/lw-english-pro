import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/model_download.dart';

void main() {
  group('模型文件名与下载地址', () {
    test('按模型名推出 ggml 文件名', () {
      expect(modelFileName('tiny'), 'ggml-tiny.bin');
      expect(modelFileName('base'), 'ggml-base.bin');
    });

    test('下载 URL 由镜像 host + 文件名拼成', () {
      expect(modelDownloadUrl('https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main', 'base'),
          'https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main/ggml-base.bin');
    });

    test('已知模型的期望字节数（实测值）', () {
      expect(expectedModelBytes('tiny'), 77691713);
      expect(expectedModelBytes('base'), 147951465);
      expect(expectedModelBytes('unknown'), 0);
    });
  });

  group('本地模型文件状态判定', () {
    test('不存在 → missing', () {
      expect(modelFileState(exists: false, size: 0, expected: 147951465),
          ModelFileState.missing);
    });

    test('存在且字节数吻合 → complete', () {
      expect(modelFileState(exists: true, size: 147951465, expected: 147951465),
          ModelFileState.complete);
    });

    test('存在但字节数不足（下载中断残文件）→ corrupt', () {
      expect(modelFileState(exists: true, size: 31457280, expected: 147951465),
          ModelFileState.corrupt);
      expect(modelFileState(exists: true, size: 0, expected: 77691713),
          ModelFileState.corrupt);
    });

    test('未知模型无期望值时，非空文件视为可用', () {
      expect(modelFileState(exists: true, size: 1234, expected: 0),
          ModelFileState.complete);
      expect(modelFileState(exists: true, size: 0, expected: 0),
          ModelFileState.corrupt);
    });
  });

  group('下载进度文案', () {
    test('正常进度带总量与百分比', () {
      final s = formatDownloadProgress(14680064, 147951465);
      expect(s, contains('14.0'));
      expect(s, contains('141.1'));
      expect(s, contains('%'));
    });

    test('总量未知时不显示百分比', () {
      final s = formatDownloadProgress(4194304, -1);
      expect(s, contains('4.0 MB'));
      expect(s.contains('%'), isFalse);
    });

    test('超出总量时百分比夹到 100', () {
      expect(formatDownloadProgress(200, 100), contains('100%'));
    });
  });

  group('源码护栏：包内下载必须被接管', () {
    final src = File('lib/subtitle_service.dart').readAsStringSync();
    final ui = File('lib/screens/library_screen.dart').readAsStringSync();

    test('Whisper 必须显式传 modelDir，杜绝包自己再下载', () {
      expect(src.contains('modelDir:'), isTrue);
    });

    test('服务层用 .part 临时文件 + 原子改名', () {
      expect(src.contains('.part'), isTrue);
      expect(src.contains('rename'), isTrue);
    });

    test('弹窗不再写死「首次下载模型可能需要几分钟」', () {
      expect(ui.contains('首次下载模型可能需要几分钟'), isFalse);
    });

    test('选模型文案说明首次需联网下模型', () {
      expect(ui.contains('首次需联网下模型'), isTrue);
    });
  });
}
