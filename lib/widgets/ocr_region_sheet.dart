/// 硬字幕 OCR 的框选页面：在视频预览帧上拖矩形框，只把框内区域送 OCR。
/// 手势判定走 ocr_logic.dart 的纯函数，本文件只负责绘制与转发。
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../ocr_logic.dart';
import '../ocr_service.dart';

/// 框选结果：区域 + 试识别看到的英文行（便于用户确认）。
typedef OcrRegionResult = ({OcrRegion region, String previewText});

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
  // 默认框在画面下方（字幕区），用户可拖动/缩放。
  OcrRegion _region = const OcrRegion(x: 0.05, y: 0.72, width: 0.90, height: 0.20);
  OcrHandle? _drag;
  String? _previewFrame;
  String? _probeText;
  bool _loading = false;
  String? _error;
  double _aspect = 16 / 9;

  @override
  void initState() {
    super.initState();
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
        timeMs: widget.previewTimeMs,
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

  void _onPanStart(DragStartDetails d, Size size, BuildContext ctx) {
    final rb = ctx.findRenderObject() as RenderBox?;
    final local = rb == null
        ? d.globalPosition
        : rb.globalToLocal(d.globalPosition);
    final pt = (x: local.dx / size.width, y: local.dy / size.height);
    final hit = ocrHitHandle(pt, _region);
    setState(() {
      _drag = hit;
      // 框外起手：从此点重新画框。
      if (hit == OcrHandle.outside) {
        _region = ocrRectFromPoints(pt, pt);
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
          _region = ocrShiftRegion(_region, d.delta.dx / size.width, d.delta.dy / size.height);
        case OcrHandle.topLeft:
        case OcrHandle.topRight:
        case OcrHandle.bottomLeft:
        case OcrHandle.bottomRight:
          _region = ocrResizeCorner(_region, h, pt);
        case OcrHandle.outside:
          break;
      }
    });
  }

  Future<void> _probe() async {
    if (_previewFrame == null) return;
    setState(() {
      _loading = true;
      _error = null;
      _probeText = null;
    });
    try {
      // 用已裁到框内的预览帧试识别；重新按当前框抽一帧。
      final tag = '${widget.title}_probe';
      final frame = await OcrService.extractPreviewFrame(
        widget.mediaPath,
        tag,
        timeMs: widget.previewTimeMs,
        region: _region,
      );
      final text = await OcrService.probeFrame(frame);
      if (!mounted) return;
      setState(() {
        _probeText = text;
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
        title: const Text('框选字幕区域'),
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
                '拖动框选字幕那一行（四角可缩放），先「试识别一帧」确认认得对，再点确定。识别全程离线。',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: Center(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.maxWidth;
                    final h = w / _aspect;
                    final size = Size(w, h > constraints.maxHeight ? constraints.maxHeight : h);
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
            if (_probeText != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text('试识别：$_probeText',
                    style: TextStyle(color: cs.primary, fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _probe,
                    icon: const Icon(Icons.visibility),
                    label: const Text('试识别一帧'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.check),
                      label: const Text('确定，开始识别整段'),
                      onPressed: _loading || _previewFrame == null
                          ? null
                          : () => Navigator.pop(
                                context,
                                (
                                  region: _region,
                                  previewText: _probeText ?? '',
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
            fit: BoxFit.fill,
            errorBuilder: (_, _, _) => Container(color: cs.surfaceContainerHighest),
          );
    return Stack(
      children: [
        Positioned.fill(child: image),
        Positioned.fill(
          child: CustomPaint(
            painter: _RegionPainter(_region, cs.primary, cs.surface),
          ),
        ),
      ],
    );
  }
}

class _RegionPainter extends CustomPainter {
  final OcrRegion region;
  final Color accent;
  final Color handleFill;

  _RegionPainter(this.region, this.accent, this.handleFill);

  @override
  void paint(Canvas canvas, Size size) {
    final x = region.x * size.width;
    final y = region.y * size.height;
    final w = region.width * size.width;
    final h = region.height * size.height;
    final rect = Rect.fromLTWH(x, y, w, h);

    // 框外压暗，突出字幕区。
    final mask = Paint()..color = const Color(0x99000000);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, y), mask);
    canvas.drawRect(Rect.fromLTWH(0, y + h, size.width, size.height - y - h), mask);
    canvas.drawRect(Rect.fromLTWH(0, y, x, h), mask);
    canvas.drawRect(Rect.fromLTWH(x + w, y, size.width - x - w, h), mask);

    final border = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawRect(rect, border);

    final dot = Paint()..color = handleFill;
    final dotBorder = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final c in [
      Offset(x, y),
      Offset(x + w, y),
      Offset(x, y + h),
      Offset(x + w, y + h),
    ]) {
      canvas.drawCircle(c, 9, dot);
      canvas.drawCircle(c, 9, dotBorder);
    }
  }

  @override
  bool shouldRepaint(covariant _RegionPainter old) =>
      old.region != region || old.accent != accent || old.handleFill != handleFill;
}
