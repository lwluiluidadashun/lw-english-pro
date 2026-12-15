import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../ai.dart';
import '../db.dart';
import '../models.dart';
import '../srt.dart';
import '../tts_service.dart';
import '../widgets/word_sheet.dart';

class PlayerScreen extends StatefulWidget {
  final MaterialItem item;
  const PlayerScreen({super.key, required this.item});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  VideoPlayerController? _video;
  AudioPlayer? _audio;
  AudioPlayer? _recPlayer;
  AudioRecorder? _recorder;
  final ScrollController _scroll = ScrollController();

  List<SubtitleLine> _subs = [];
  int _cur = 0;
  bool _loop = false;
  double _speed = 1.0;
  bool _showSubs = true;
  String? _error;
  Timer? _timer;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _playing = false;
  int _curSec = -1;
  int _pendingSec = 0;

  bool _recording = false;
  String? _recPath;

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      await _loadSubs();
      await _initMedia();
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
    } catch (e) {
      if (mounted) setState(() => _error = '打开失败：$e');
    }
  }

  Future<void> _loadSubs() async {
    final sp = widget.item.srtPath;
    if (sp != null && sp.isNotEmpty && File(sp).existsSync()) {
      final text = await File(sp).readAsString();
      _subs = parseSubtitles(text);
    }
  }

  Future<void> _initMedia() async {
    final isVideo = widget.item.kind == 'video';
    if (isVideo) {
      final c = VideoPlayerController.file(File(widget.item.mediaPath));
      await c.initialize();
      c.addListener(_onVideoState);
      _video = c;
      _dur = c.value.duration;
      if (widget.item.lastPosMs > 0 && widget.item.lastPosMs < _dur.inMilliseconds) {
        await c.seekTo(Duration(milliseconds: widget.item.lastPosMs));
        _pos = Duration(milliseconds: widget.item.lastPosMs);
      }
    } else {
      final a = AudioPlayer();
      await a.setFilePath(widget.item.mediaPath);
      _audio = a;
      _dur = a.duration ?? Duration.zero;
      if (widget.item.lastPosMs > 0 && widget.item.lastPosMs < _dur.inMilliseconds) {
        await a.seek(Duration(milliseconds: widget.item.lastPosMs));
        _pos = Duration(milliseconds: widget.item.lastPosMs);
      }
    }
  }

  void _onVideoState() {
    if (!mounted) return;
    final v = _video?.value;
    if (v == null) return;
    if (v.hasError && _error == null) {
      setState(() => _error = '播放出错：${v.errorDescription}');
    }
  }

  Future<void> _togglePlay() async {
    if (_video != null) {
      final v = _video!.value;
      if (v.isPlaying) {
        await _video!.pause();
      } else {
        await _video!.play();
      }
      if (mounted) setState(() => _playing = _video!.value.isPlaying);
    } else if (_audio != null) {
      if (_audio!.playing) {
        await _audio!.pause();
      } else {
        await _audio!.play();
      }
      if (mounted) setState(() => _playing = _audio!.playing);
    }
  }

  Future<void> _seek(Duration d) async {
    final maxMs = _dur.inMilliseconds > 0 ? _dur.inMilliseconds : d.inMilliseconds + 1;
    final ms = d.inMilliseconds.clamp(0, maxMs).toInt();
    final target = Duration(milliseconds: ms);
    if (_video != null) {
      await _video!.seekTo(target);
    } else if (_audio != null) {
      await _audio!.seek(target);
    }
    if (mounted) setState(() => _pos = target);
  }

  void _tick() {
    if (!mounted) return;
    Duration pos;
    bool playing;
    if (_video != null) {
      final v = _video!.value;
      pos = v.position;
      playing = v.isPlaying;
    } else if (_audio != null) {
      pos = _audio!.position;
      playing = _audio!.playing;
    } else {
      return;
    }
    _maybeCountTime(playing);

    // 循环单句
    if (_loop && _subs.isNotEmpty && pos > _subs[_cur].end && pos < _subs[_cur].end + const Duration(seconds: 3)) {
      _seek(_subs[_cur].start);
      return;
    }

    int cur = _cur;
    if (_subs.isNotEmpty) {
      for (var i = 0; i < _subs.length; i++) {
        if (pos >= _subs[i].start && pos <= _subs[i].end + const Duration(milliseconds: 200)) {
          cur = i;
          break;
        }
        if (pos > _subs[i].end && i == _subs.length - 1) cur = i;
        if (i < _subs.length - 1 && pos > _subs[i].end && pos < _subs[i + 1].start) cur = i;
      }
    }
    final curChanged = cur != _cur;
    if (curChanged) {
      _cur = cur;
      _scrollToCurrent();
    }
    if (curChanged || playing != _playing) {
      _playing = playing;
      _pos = pos;
      setState(() {});
    } else if (pos.inSeconds != _curSec) {
      _curSec = pos.inSeconds;
      setState(() => _pos = pos);
    }
  }

  void _maybeCountTime(bool playing) {
    if (!playing) return;
    _pendingSec++;
    if (_pendingSec >= 4) {
      // 4 * 250ms = 1s
      _pendingSec = 0;
      AppDb.instance.addSeconds(1);
    }
  }

  void _scrollToCurrent() {
    if (!_scroll.hasClients) return;
    final target = (_cur * 74.0 - 120).clamp(0.0, _scroll.position.maxScrollExtent).toDouble();
    _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  Future<void> _changeSpeed() async {
    final idx = _speeds.indexOf(_speed);
    final next = _speeds[(idx + 1) % _speeds.length];
    if (_video != null) {
      await _video!.setPlaybackSpeed(next);
    } else if (_audio != null) {
      await _audio!.setSpeed(next);
    }
    if (mounted) setState(() => _speed = next);
  }

  Future<void> _toggleRecord() async {
    try {
      _recorder ??= AudioRecorder();
      if (_recording) {
        final path = await _recorder!.stop();
        if (mounted) setState(() { _recording = false; _recPath = path; });
        return;
      }
      if (!await _recorder!.hasPermission()) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('需要麦克风权限')));
        return;
      }
      final dir = await getTemporaryDirectory();
      final path = p.join(dir.path, 'shadow_${DateTime.now().millisecondsSinceEpoch}.m4a');
      await _recorder!.start(const RecordConfig(), path: path);
      if (mounted) setState(() { _recording = true; _recPath = null; });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('录音失败：$e')));
    }
  }

  Future<void> _playRecording() async {
    if (_recPath == null) return;
    try {
      _recPlayer ??= AudioPlayer();
      await _recPlayer!.stop();
      await _recPlayer!.setFilePath(_recPath!);
      await _recPlayer!.play();
    } catch (_) {}
  }

  Future<void> _changeSubtitle() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final src = files.first.path;
    if (src == null) return;
    final ext = p.extension(src).toLowerCase();
    if (ext != '.srt' && ext != '.vtt') {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请选择 .srt 或 .vtt 字幕文件')));
      return;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'subtitles'));
    await dir.create(recursive: true);
    final dest = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(src).copy(dest);
    await AppDb.instance.updateMaterialSrt(widget.item.id!, dest);
    widget.item.srtPath = dest;
    final text = await File(dest).readAsString();
    if (mounted) {
      setState(() {
        _subs = parseSubtitles(text);
        _cur = 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('字幕已导入：${_subs.length} 句')));
    }
  }

  Future<void> _explainCurrent() async {
    if (_subs.isEmpty) return;
    final line = _subs[_cur];
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ExplainSheet(
        sentence: line.text,
        onTranslated: (t) {
          if (mounted) setState(() => _subs[_cur].translation = t);
        },
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    TtsService.stop();
    if (widget.item.id != null) {
      AppDb.instance.updateMaterialPos(widget.item.id!, _pos.inMilliseconds);
    }
    _video?.removeListener(_onVideoState);
    _video?.dispose();
    _audio?.dispose();
    _recPlayer?.dispose();
    _recorder?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isVideo = widget.item.kind == 'video';
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: '导入/更换字幕',
            onPressed: _changeSubtitle,
            icon: const Icon(Icons.subtitles_outlined),
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
          : Column(
              children: [
                if (isVideo)
                  Container(
                    color: Colors.black,
                    width: double.infinity,
                    child: _video != null && _video!.value.isInitialized
                        ? AspectRatio(
                            aspectRatio: _video!.value.aspectRatio == 0 ? 16 / 9 : _video!.value.aspectRatio,
                            child: GestureDetector(
                              onTap: _togglePlay,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  VideoPlayer(_video!),
                                  if (!_playing)
                                    const Icon(Icons.play_circle_fill, size: 56, color: Colors.white70),
                                ],
                              ),
                            ),
                          )
                        : const SizedBox(height: 200, child: Center(child: CircularProgressIndicator(color: Colors.white))),
                  ),
                // 字幕区
                Expanded(
                  child: _subs.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              '还没有字幕\n点右上角字幕图标导入 SRT / VTT 文件\n导入后可逐句精听、点词查词',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.onSurfaceVariant, height: 1.8),
                            ),
                          ),
                        )
                      : _showSubs
                          ? ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              itemCount: _subs.length,
                              itemBuilder: (_, i) => _buildLine(i),
                            )
                          : Center(
                              child: Text('盲听模式 · 字幕已隐藏',
                                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 16)),
                            ),
                ),
                // 控制区
                Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5))),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Text(_fmt(_pos), style: const TextStyle(fontSize: 12)),
                              Expanded(
                                child: Slider(
                                  value: (_dur.inMilliseconds > 0
                                          ? (_pos.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0)
                                          : 0.0),
                                  onChanged: (v) {
                                    if (_dur.inMilliseconds > 0) {
                                      setState(() => _pos = Duration(milliseconds: (v * _dur.inMilliseconds).round()));
                                    }
                                  },
                                  onChangeEnd: (v) {
                                    if (_dur.inMilliseconds > 0) {
                                      _seek(Duration(milliseconds: (v * _dur.inMilliseconds).round()));
                                    }
                                  },
                                ),
                              ),
                              Text(_fmt(_dur), style: const TextStyle(fontSize: 12)),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              IconButton(
                                tooltip: '上一句',
                                onPressed: _subs.isEmpty ? null : () => _seek(_subs[(_cur - 1).clamp(0, _subs.length - 1)].start),
                                icon: const Icon(Icons.skip_previous),
                              ),
                              IconButton(
                                tooltip: '单句循环',
                                isSelected: _loop,
                                onPressed: () => setState(() => _loop = !_loop),
                                icon: const Icon(Icons.repeat_one),
                                selectedIcon: Icon(Icons.repeat_one, color: cs.primary),
                              ),
                              IconButton.filled(
                                tooltip: _playing ? '暂停' : '播放',
                                iconSize: 32,
                                onPressed: _togglePlay,
                                icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                              ),
                              IconButton(
                                tooltip: '下一句',
                                onPressed: _subs.isEmpty ? null : () => _seek(_subs[(_cur + 1).clamp(0, _subs.length - 1)].start),
                                icon: const Icon(Icons.skip_next),
                              ),
                              TextButton(
                                onPressed: _changeSpeed,
                                child: Text('${_speed}x', style: const TextStyle(fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              FilterChip(
                                avatar: Icon(_recording ? Icons.stop : Icons.mic, size: 18),
                                label: Text(_recording ? '停止录音' : '跟读'),
                                selected: _recording,
                                onSelected: (_) => _toggleRecord(),
                              ),
                              const SizedBox(width: 6),
                              if (_recPath != null) ...[
                                ActionChip(
                                  avatar: const Icon(Icons.play_circle_outline, size: 18),
                                  label: const Text('回放'),
                                  onPressed: _playRecording,
                                ),
                                const SizedBox(width: 6),
                              ],
                              const Spacer(),
                              FilterChip(
                                avatar: Icon(_showSubs ? Icons.visibility_off_outlined : Icons.visibility, size: 18),
                                label: Text(_showSubs ? '盲听' : '显示字幕'),
                                selected: !_showSubs,
                                onSelected: (_) => setState(() => _showSubs = !_showSubs),
                              ),
                              const SizedBox(width: 6),
                              ActionChip(
                                avatar: const Icon(Icons.auto_awesome, size: 18),
                                label: const Text('AI 句解'),
                                onPressed: _subs.isEmpty ? null : _explainCurrent,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildLine(int i) {
    final cs = Theme.of(context).colorScheme;
    final line = _subs[i];
    final active = i == _cur;
    final toks = tokenizeLine(line.text);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: active ? cs.primaryContainer.withValues(alpha: 0.55) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _seek(line.start),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '${i + 1}  ${_fmt(line.start)}',
                        style: TextStyle(fontSize: 11, color: cs.outline),
                      ),
                      if (active)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Icon(Icons.volume_up, size: 14, color: cs.primary),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    children: toks.map((t) {
                      if (!isWordToken(t)) {
                        return Text(t,
                            style: TextStyle(
                                fontSize: active ? 19 : 16,
                                height: 1.45,
                                color: active ? cs.onSurface : cs.onSurfaceVariant));
                      }
                      return GestureDetector(
                        onTap: () => showWordSheet(context,
                            word: t, sentence: line.text, materialId: widget.item.id),
                        child: Text(
                          t,
                          style: TextStyle(
                            fontSize: active ? 19 : 16,
                            height: 1.45,
                            fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                            color: active ? cs.onSurface : cs.onSurfaceVariant,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (line.translation != null && line.translation!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(line.translation!,
                          style: TextStyle(fontSize: 14, color: cs.primary, height: 1.4)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _fmt(Duration d) {
  final m = d.inMinutes.toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

class _ExplainSheet extends StatefulWidget {
  final String sentence;
  final ValueChanged<String> onTranslated;
  const _ExplainSheet({required this.sentence, required this.onTranslated});

  @override
  State<_ExplainSheet> createState() => _ExplainSheetState();
}

class _ExplainSheetState extends State<_ExplainSheet> {
  AiExplain? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final r = await AiService.explain(widget.sentence);
      if (mounted) {
        setState(() {
          _data = r;
          _loading = false;
        });
        if (r.translation.isNotEmpty) widget.onTranslated(r.translation);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('AI 句解', style: dt.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(widget.sentence, style: dt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 14),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_error!, style: TextStyle(color: cs.error)),
                    const SizedBox(height: 8),
                    Text('提示：到「设置」填入 Base URL / API Key / 模型 即可使用 AI。',
                        style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                )
              else if (_data != null) ...[
                _section('翻译', cs),
                Text(_data!.translation, style: dt.bodyLarge),
                if (_data!.structure.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _section('意群拆分', cs),
                  ..._data!.structure.map((s) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $s', style: dt.bodyMedium),
                      )),
                ],
                if (_data!.phrases.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _section('重点词组', cs),
                  ..._data!.phrases.map((ph) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• ${ph.phrase} — ${ph.meaning}', style: dt.bodyMedium),
                      )),
                ],
                if (_data!.grammar.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _section('语法与要点', cs),
                  ..._data!.grammar.map((g) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $g', style: dt.bodyMedium),
                      )),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(String t, ColorScheme cs) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.primary)),
      );
}
