import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../download_service.dart';

/// 链接导入页：粘贴视频链接 → 下载到 App → 可选一并下载字幕
class LinkImportSheet extends StatefulWidget {
  /// 可选的预填链接（从资源导航页带入）。
  final String? initialUrl;
  const LinkImportSheet({super.key, this.initialUrl});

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

  /// 输入框里是否是抖音链接（整段分享文字也能识别）
  bool get _isDouyin {
    final u = DownloadService.extractUrlFromText(_ctrl.text);
    return u.isNotEmpty && DownloadService.isDouyin(u);
  }

  Future<void> _openInBrowser() async {
    final u = DownloadService.extractUrlFromText(_ctrl.text);
    if (u.isEmpty) return;
    try {
      final ok = await launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        setState(() => _error = '打不开浏览器，请手动复制网址到浏览器打开');
      }
    } catch (e) {
      if (mounted) setState(() => _error = '打不开浏览器：$e');
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
      _ctrl.text = widget.initialUrl!;
    }
  }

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
            Text('支持 YouTube、B站（链接/b23.tv 短链/BV 号，多 P 请用 ?p= 指定分集）、带内嵌视频的网页（og:video 等），以及 .mp4 / .mp3 / .m3u8 直链。抖音可粘贴整段分享文字，会自动抠出网址；但抖音视频需在浏览器下载后从资料库本地导入。\n\n注意：YouTube 需要 App 本身能访问外网。若只有某个浏览器能上，App 仍会解析失败——请用该浏览器下载视频和字幕，再从资料库本地导入。',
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
            if (_isDouyin) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.errorContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('已识别抖音链接。抖音视频需要登录会话，App 内直连不稳定，请按下面三步操作：',
                        style: dt.bodySmall?.copyWith(color: cs.onErrorContainer, height: 1.5)),
                    const SizedBox(height: 4),
                    Text('① 点「在浏览器打开」→ ② 播放后点分享/保存本地（或在浏览器长按视频保存）→ ③ 回 App 资料库点「导入本地视频」选这个文件',
                        style: dt.bodySmall?.copyWith(color: cs.onErrorContainer, height: 1.5)),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _openInBrowser,
                      icon: const Icon(Icons.open_in_browser, size: 16),
                      label: const Text('在浏览器打开', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            CheckboxListTile(
              value: _wantSub,
              onChanged: _busy ? null : (v) => setState(() => _wantSub = v ?? true),
              title: const Text('一并下载字幕（YouTube / B站 CC / TED 官方字幕）', style: TextStyle(fontSize: 13)),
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
