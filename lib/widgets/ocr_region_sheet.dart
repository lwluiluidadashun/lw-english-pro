/// 双语硬字幕 OCR 的框选页面：在视频预览帧上分别拖英文框和中文框。
/// 对齐小鹦看看的交互：先框英文行、再框中文行，确认两行语种后同时识别。
/// 手势判定走 ocr_logic.dart 纯函数，本文件只负责绘制与转发。
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../ocr_bilingual.dart';
import '../ocr_logic.dart';
import '../ocr_service.dart';

/// 双框试识别结果：两个框各自看到的文字行。
typedef OcrRegionResult = ({
  BilingualRegions regions,
  String enPreview,
  String zhPreview,
});

class OcrRegionSheet extends StatefulWidget {
  final String mediaPath;
  final String title;
  final int previewTimeMs;

  const OcrRegionSheet({
    super.key,
    required this.mediaPath,
    required this.title,
    this.previewTimeMs = 6000,
  });

  @override
  State<OcrRegionSheet> createState() => _OcrRegionSheetState();
}

class _OcrRegionSheetState extends State<OcrRegionSheet> {
  late BilingualRegions _regions;
  OcrLang _active = OcrLang.english;
  OcrHandle? _drag;
  String? _previewFrame;
  String? _enProbe;
  String? _zhProbe;
  bool _loading = false;
  String? _error;
  double _aspect = 16 / 9;
  late int _previewMs;
  int _durationMs = 0;

  @override
  void initState() {
    super.initState();
    _regions = defaultBilingualRegions();
    _previewMs = widget.previewTimeMs;
    _initPreview();
  }

  /// 先探时长再抽帧：默认 6 秒在短视频上会越界，用户还能拖到有字幕的那一帧。
  Future<void> _initPreview() async {
    final d = await OcrService.probeMediaDurationMs(widget.mediaPath);
    if (!mounted) return;
    setState(() {
      _durationMs = d;
      _previewMs = clampPreviewTimeMs(_previewMs, d);
    });
    await _preparePreview();
  }

  /// 时长未知时给 10 分钟的兜底拖动范围，界面如实标注，不假装知道时长。
  int get _sliderMaxMs => _durationMs > 0 ? _durationMs : 600000;

  void _setPreviewMs(int ms) {
    final next = clampPreviewTimeMs(ms, _durationMs);
    if (next == _previewMs) return;
    setState(() {
      _previewMs = next;
      _enProbe = null;
      _zhProbe = null;
    });
    _preparePreview();
  }

  Future<void> _preparePreview() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tag = '${widget.title}_probe';
      final path = await OcrService.extractPreviewFrame(
        widget.mediaPath,
        tag,
        timeMs: _previewMs,
        region: const OcrRegion(x: 0, y: 0, width: 1, height: 1),
      );
      final size = await _imageSize(path);
      if (!mounted) return;
      setState(() {
        _previewFrame = path;
        _aspect = size ?? (16 / 9);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '取预览帧失败：$e';
        _loading = false;
      });
    }
  }

  Future<double?> _imageSize(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final w = frame.image.width;
      final h = frame.image.height;
      codec.dispose();
      return h > 0 ? w / h : null;
    } catch (_) {
      return null;
    }
  }

  OcrRegion get _activeRegion => _active == OcrLang.english
      ? _regions.english
      : _regions.chinese;

  void _setActiveRegion(OcrRegion r) {
    setState(() {
      _regions = _active == OcrLang.english
          ? BilingualRegions(english: r, chinese: _regions.chinese)
          : BilingualRegions(english: _regions.english, chinese: r);
    });
  }

  void _onPanStart(DragStartDetails d, Size size, BuildContext ctx) {
    final rb = ctx.findRenderObject() as RenderBox?;
    final local = rb == null
        ? d.globalPosition
        : rb.globalToLocal(d.globalPosition);
    final pt = (x: local.dx / size.width, y: local.dy / size.height);
    // 点到哪个框就激活哪个框；框外则在当前激活框上重新画。
    final hit = hitBilingualRegion(pt, _regions, active: _active);
    setState(() {
      if (hit != null) _active = hit;
      final region = hit == null ? _activeRegion : _activeRegion;
      final handle = ocrHitHandle(pt, region);
      _drag = handle;
      if (handle == OcrHandle.outside) {
        _setActiveRegion(ocrRectFromPoints(pt, pt));
        _drag = OcrHandle.bottomRight;
      }
    });
  }

  void _onPanUpdate(DragUpdateDetails d, Size size, BuildContext ctx) {
    final h = _drag;
    if (h == null) return;
    final rb = ctx.findRenderObject() as RenderBox?;
    final local = rb == null
        ? d.globalPosition
        : rb.globalToLocal(d.globalPosition);
    final pt = (x: local.dx / size.width, y: local.dy / size.height);
    setState(() {
      switch (h) {
        case OcrHandle.inside:
          _setActiveRegion(
            ocrShiftRegion(_activeRegion, d.delta.dx / size.width, d.delta.dy / size.height),
          );
        case OcrHandle.topLeft:
        case OcrHandle.topRight:
        case OcrHandle.bottomLeft:
        case OcrHandle.bottomRight:
          _setActiveRegion(ocrResizeCorner(_activeRegion, h, pt));
        case OcrHandle.outside:
          break;
      }
    });
  }

  Future<String?> _probeLang(OcrLang lang) async {
    final tag = '${widget.title}_probe_${lang.name}';
    final frame = await OcrService.extractPreviewFrame(
      widget.mediaPath,
      tag,
      timeMs: _previewMs,
      region: lang == OcrLang.english ? _regions.english : _regions.chinese,
    );
    return OcrService.probeFrame(frame, lang: lang);
  }

  Future<void> _probe() async {
    if (_previewFrame == null) return;
    setState(() {
      _loading = true;
      _error = null;
      _enProbe = null;
      _zhProbe = null;
    });
    try {
      final en = await _probeLang(OcrLang.english);
      final zh = await _probeLang(OcrLang.chinese);
      if (!mounted) return;
      setState(() {
        _enProbe = en;
        _zhProbe = zh;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '试识别失败：$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('标记字幕区域'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                '第一步框英文行，第二步框中文行；两框都可拖四角缩放、框内整体移动。'
                '确认后按两行语种同时识别，全程离线。',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('① 英文字幕区域'),
                      selected: _active == OcrLang.english,
                      onSelected: (_) => setState(() => _active = OcrLang.english),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('② 中文字幕区域'),
                      selected: _active == OcrLang.chinese,
                      onSelected: (_) => setState(() => _active = OcrLang.chinese),
                    ),
                  ),
                ],
              ),
            ),
            _previewTimeBar(cs),
            Expanded(
              child: Center(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.maxWidth;
                    final h = w / _aspect;
                    // 等比缩放：超高时连宽度一起收，别只压高度（会把画面拉伸、框选错位）。
                    final size = h > constraints.maxHeight
                        ? Size(constraints.maxHeight * _aspect, constraints.maxHeight)
                        : Size(w, h);
                    return GestureDetector(
                      onPanStart: (d) => _onPanStart(d, size, context),
                      onPanUpdate: (d) => _onPanUpdate(d, size, context),
                      onPanEnd: (_) => setState(() => _drag = null),
                      child: SizedBox(
                        width: size.width,
                        height: size.height,
                        child: _buildCanvas(context, size),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
              ),
            if (_enProbe != null || _zhProbe != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('英文：${_enProbe ?? '（未识别到）'}',
                        style: TextStyle(color: cs.primary, fontSize: 14)),
                    Text('中文：${_zhProbe ?? '（未识别到）'}',
                        style: TextStyle(color: cs.tertiary, fontSize: 14)),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _probe,
                    icon: const Icon(Icons.visibility),
                    label: const Text('试识别两行'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.check),
                      label: const Text('确认，开始识别'),
                      onPressed: _loading || _previewFrame == null
                          ? null
                          : () => Navigator.pop(
                                context,
                                (
                                  regions: _regions,
                                  enPreview: _enProbe ?? '',
                                  zhPreview: _zhProbe ?? '',
                                ),
                              ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 预览帧时间条：滑块 + −5s/−1s/+1s/+5s 微调；拖动结束才抽帧，避免拖动中狂起 ffmpeg。
  Widget _previewTimeBar(ColorScheme cs) {
    final max = _sliderMaxMs.toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text('预览帧 ${formatPreviewTime(_previewMs)}',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cs.primary)),
            const Spacer(),
            Text(_durationMs > 0
                    ? '总时长 ${formatPreviewTime(_durationMs)}'
                    : '时长未知 · 按 10 分钟范围',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ]),
          Row(children: [
            _stepButton('−5s', -5000),
            _stepButton('−1s', -1000),
            Expanded(
              child: Slider(
                value: _previewMs.toDouble().clamp(0.0, max),
                min: 0,
                max: max,
                onChanged: _loading
                    ? null
                    : (v) => setState(() {
                          _previewMs = v.round();
                          _enProbe = null;
                          _zhProbe = null;
                        }),
                onChangeEnd: _loading ? null : (_) => _preparePreview(),
              ),
            ),
            _stepButton('+1s', 1000),
            _stepButton('+5s', 5000),
          ]),
        ],
      ),
    );
  }

  Widget _stepButton(String label, int delta) => TextButton(
        onPressed: _loading ? null : () => _setPreviewMs(_previewMs + delta),
        style: TextButton.styleFrom(
          minimumSize: const Size(40, 30),
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
        child: Text(label, style: const TextStyle(fontSize: 11)),
      );

  Widget _buildCanvas(BuildContext context, Size size) {
    if (_loading && _previewFrame == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final cs = Theme.of(context).colorScheme;
    final image = _previewFrame == null
        ? Container(color: cs.surfaceContainerHighest)
        : Image.file(
            File(_previewFrame!),
            width: size.width,
            height: size.height,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Container(color: cs.surfaceContainerHighest),
          );
    return Stack(
      children: [
        Positioned.fill(child: image),
        Positioned.fill(
          child: CustomPaint(
            painter: _BiRegionPainter(_regions, _active, cs.primary, cs.tertiary),
          ),
        ),
      ],
    );
  }
}

class _BiRegionPainter extends CustomPainter {
  final BilingualRegions regions;
  final OcrLang active;
  final Color enColor;
  final Color zhColor;

  _BiRegionPainter(this.regions, this.active, this.enColor, this.zhColor);

  @override
  void paint(Canvas canvas, Size size) {
    _drawOne(canvas, size, regions.english, enColor, active == OcrLang.english);
    _drawOne(canvas, size, regions.chinese, zhColor, active == OcrLang.chinese);
  }

  void _drawOne(Canvas canvas, Size size, OcrRegion region, Color color, bool isActive) {
    final x = region.x * size.width;
    final y = region.y * size.height;
    final w = region.width * size.width;
    final h = region.height * size.height;
    final rect = Rect.fromLTWH(x, y, w, h);
    final border = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = isActive ? 3 : 1.5;
    canvas.drawRect(rect, border);

    if (!isActive) return;
    final dot = Paint()..color = color;
    for (final c in [
      Offset(x, y),
      Offset(x + w, y),
      Offset(x, y + h),
      Offset(x + w, y + h),
    ]) {
      canvas.drawCircle(c, 8, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _BiRegionPainter old) =>
      old.regions.english != regions.english ||
      old.regions.chinese != regions.chinese ||
      old.active != active;
}
