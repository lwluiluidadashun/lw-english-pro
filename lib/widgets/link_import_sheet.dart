import 'package:material_ui/material_ui.dart';

import '../download_service.dart';

/// 链接导入页：粘贴视频链接 → 下载到 App → 可选一并下载字幕
class LinkImportSheet extends StatefulWidget {
  const LinkImportSheet({super.key});

  @override
  State<LinkImportSheet> createState() => _LinkImportSheetState();
}

class _LinkImportSheetState extends State<LinkImportSheet> {
  final TextEditingController _ctrl = TextEditingController();
  bool _busy = false;
  bool _wantSub = true;
  double _progress = 0;
  String _stage = '';
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final url = _ctrl.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请先粘贴链接');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _progress = 0;
      _stage = '准备中…';
    });
    try {
      final r = await DownloadService.download(
        url,
        wantSubtitle: _wantSub,
        onStage: (stage, prog, msg) {
          if (mounted) setState(() {
            _progress = prog;
            _stage = msg;
          });
        },
      );
      if (!mounted) return;
      Navigator.pop(context, r);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('链接导入视频', style: dt.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('支持 YouTube、B站（链接/b23.tv 短链/BV 号）、带内嵌视频的网页（og:video 等），以及 .mp4 / .mp3 / .m3u8 直链。抖音可粘贴整段分享文字，会自动抠出网址；但抖音视频需在浏览器下载后从资料库本地导入。',
                style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
            const SizedBox(height: 14),
            TextField(
              controller: _ctrl,
              enabled: !_busy,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: '视频链接',
                hintText: 'YouTube / B站 / 网页视频 / .mp4 直链',
                border: const OutlineInputBorder(),
                errorText: _error,
              ),
              onSubmitted: (_) => _start(),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              value: _wantSub,
              onChanged: _busy ? null : (v) => setState(() => _wantSub = v ?? true),
              title: const Text('一并下载字幕（YouTube 字幕 / B站 CC 字幕）', style: TextStyle(fontSize: 13)),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
            ),
            if (_busy) ...[
              const SizedBox(height: 4),
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              const SizedBox(height: 6),
              Text(_stage, style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _start,
                    icon: const Icon(Icons.download),
                    label: const Text('开始下载'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
