import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../ai.dart';
import '../ai_request.dart';
import '../analysis_level.dart';
import '../analysis.dart';
import '../db.dart';
import '../learning.dart';
import '../models.dart';
import '../ondevice_llm.dart' show planOnDeviceOverwrite;
import '../ondevice_llm_service.dart';
import '../settings.dart';
import '../srt.dart';
import '../tts_service.dart';
import '../whole_analysis.dart';
import '../widgets/whole_analysis_sheet.dart';
import '../widgets/whole_analysis_overview_sheet.dart';
import '../widgets/vocab_sheet.dart';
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
  // 当前句容器的 key：用于读取真实几何，取代固定估算行高
  final GlobalKey _activeKey = GlobalKey();

  List<SubtitleLine> _subs = [];
  ValueNotifier<String>? _wholeProgress;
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

  // 缩放与全屏
  final TransformationController _transform = TransformationController();
  double _scale = 1.0;
  bool _fullscreen = false;

  // 字幕偏移（毫秒）：正=字幕提前，负=字幕延后
  int _subOffsetMs = 0;
  bool _showOffsetBar = false;

  // 画面浮层字幕位置：0=上 1=中 2=下；全屏控制条显隐
  int _subPos = 1;
  bool _showFsControls = true;

  // 当前句已居中到第几句：避免同一句反复滚动，也避免抢用户手动翻页
  int _lastCenteredIdx = -1;
  // 竖屏控制键区可收起，给字幕列表让出空间（会话内状态，不写盘）
  bool _controlsHidden = false;
  // 小窗口底部细进度条正在拖动：拖动期间 _tick 不许把 _pos 打回真实播放位置
  bool _miniDragging = false;

  // A-B 区间循环（null=未启用）：A、B 用字幕时间，回跳时换算回播放时间
  AbRange? _ab;
  int _abRepeat = 0; // 0=无限；>0=播满 N 次自动退出
  int _abDone = 0;
  bool _audioOnly = false; // 藏画面只听
  bool _sentenceSaved = false;
  int _lastSaveMs = 0; // 断点节流：每 5 秒写一次

  bool _recording = false;
  String? _recPath;

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  void initState() {
    super.initState();
    _subOffsetMs = widget.item.subOffsetMs;
    _subPos = AppSettings.subtitlePosition;
    _init();
  }

  Future<void> _init() async {
    try {
      await _loadSubs();
      await _loadSavedFlag(); // 字幕加载完成后再读，避免竞态导致 _subs 为空直接 return
      await _initMedia();
      _scrollToCurrent();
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
      // 重开时把已落库的 AI 译文叠加回来：只补 SRT 原本没有中文的行，
      // 双语 SRT 自带译文是原始素材，不被覆盖。
      await _overlaySavedTranslations();
      _lastCenteredIdx = -1;
      _recalcLineHeight();
    }
  }

  /// 三条 AI 译文路径统一在这里落库，避免「重开又要汉化一次」。
  Future<void> _persistTranslations(Map<int, String> items) async {
    final id = widget.item.id;
    if (id == null || items.isEmpty) return;
    try {
      await AppDb.instance.saveTranslationBatch(
        id,
        items,
        lines: _subs.map((s) => s.text).toList(),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('译文保存失败：下次打开可能需要重新翻译')),
        );
      }
    }
  }

  Future<void> _overlaySavedTranslations() async {
    final id = widget.item.id;
    if (id == null || _subs.isEmpty) return;
    try {
      final saved = await AppDb.instance.listTranslations(id);
      if (saved.isEmpty) return;
      final plan = planTranslationOverlay(
        lineCount: _subs.length,
        existing: _subs.map((s) => s.translation).toList(),
        texts: _subs.map((s) => s.text).toList(),
        saved: saved,
      );
      for (final e in plan.entries) {
        _subs[e.key].translation = e.value;
      }
    } catch (_) {
      // 读库失败不阻断字幕显示，保持 SRT 原样。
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
      final resume = resumePositionMs(widget.item.lastPosMs, _dur.inMilliseconds);
      if (resume > 0) {
        await c.seekTo(Duration(milliseconds: resume));
        _pos = Duration(milliseconds: resume);
      }
    } else {
      final a = AudioPlayer();
      await a.setFilePath(widget.item.mediaPath);
      _audio = a;
      _dur = a.duration ?? Duration.zero;
      final resume = resumePositionMs(widget.item.lastPosMs, _dur.inMilliseconds);
      if (resume > 0) {
        await a.seek(Duration(milliseconds: resume));
        _pos = Duration(milliseconds: resume);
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
    _maybeSavePosition(pos);

    // A-B 区间循环：播到 B 回 A；限遍数时到数自动退出。
    // 满遍数时 seekToMs 为 null，绝不执行 _seek，根治 _ab 置空后的空断言崩溃。
    if (_ab != null && _subs.isNotEmpty) {
      final d = abTickDecision(
        posMs: pos.inMilliseconds,
        aMs: _ab!.aMs,
        bMs: _ab!.bMs,
        subOffsetMs: _subOffsetMs,
        repeat: _abRepeat,
        done: _abDone,
      );
      if (d.shouldLoop) {
        if (d.finished) {
          _abDone++;
          _ab = null;
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('A-B 循环已播满设定遍数')));
          }
        } else {
          if (_abRepeat > 0) _abDone++;
        }
        if (d.seekToMs != null) {
          _seek(Duration(milliseconds: d.seekToMs!));
        }
        return;
      }
    }

    // 字幕定位：应用偏移后二分查找（精确，不会错位跳行）
    int cur = _cur;
    if (_subs.isNotEmpty) {
      final shifted = pos + Duration(milliseconds: -_subOffsetMs);
      cur = _findSubIndex(shifted);
    }

    // 循环单句：到句尾且未超出下一句起点太多，回到本句开头（A-B 优先）
    if (_loop && _ab == null && _subs.isNotEmpty) {
      final line = _subs[cur];
      final shifted = pos + Duration(milliseconds: -_subOffsetMs);
      if (shifted > line.end && shifted < line.end + const Duration(seconds: 3)) {
        _seek(line.start + Duration(milliseconds: _subOffsetMs));
        return;
      }
    }

    final curChanged = cur != _cur;
    if (curChanged) {
      _cur = cur;
      _scrollToCurrent();
      _loadSavedFlag(); // 切句后必须重读收藏状态，否则按钮显示的是上一句的标志
    }
    if (curChanged || playing != _playing) {
      _playing = playing;
      if (!_miniDragging) _pos = pos;
      setState(() {});
    } else if (!_miniDragging && pos.inMilliseconds ~/ 200 != _curSec) {
      _curSec = pos.inMilliseconds ~/ 200;
      setState(() => _pos = pos);
    }
  }

  /// 找当前字幕行：二分定位最后一个 start <= t 的行；若 t 超出该行 end 则保持该行
  int _findSubIndex(Duration t) {
    final subs = _subs;
    var lo = 0, hi = subs.length - 1, ans = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (subs[mid].start <= t) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }

  /// 调整字幕偏移并持久化
  Future<void> _adjustOffset(int deltaMs) async {
    final next = (_subOffsetMs + deltaMs).clamp(-60000, 60000);
    setState(() => _subOffsetMs = next);
    if (widget.item.id != null) {
      await AppDb.instance.updateMaterialOffset(widget.item.id!, next);
    }
  }

  /// 字幕位置循环切换：上→中→下，持久化
  Future<void> _cycleSubPos() async {
    final next = (_subPos + 1) % 3;
    setState(() => _subPos = next);
    await AppSettings.setSubtitlePosition(next);
  }

  /// 依据当前播放位置自动对齐：绝对赋值，重复点击不会累加导致越校越偏。
  Future<void> _autoAlign() async {
    if (_subs.isEmpty) return;
    final line = _subs[_cur];
    final now = _currentPosition();
    final next = absoluteAlignOffset(
      posMs: now.inMilliseconds,
      lineStartMs: line.start.inMilliseconds,
    ).clamp(-60000, 60000);
    setState(() => _subOffsetMs = next);
    if (widget.item.id != null) {
      await AppDb.instance.updateMaterialOffset(widget.item.id!, next);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已对齐：字幕偏移 ${(_subOffsetMs / 1000).toStringAsFixed(2)} 秒')),
      );
    }
  }

  /// 取实时播放位置，不用 250ms 前的 _pos 缓存（对齐精度）
  Duration _currentPosition() {
    if (_video != null) return _video!.value.position;
    return _pos;
  }

  /// 断点续学：每 5 秒写一次盘，退出时再写一次（见 dispose）
  void _maybeSavePosition(Duration pos) {
    final ms = pos.inMilliseconds;
    if (!shouldSavePosition(ms, _lastSaveMs)) return;
    _lastSaveMs = ms;
    if (widget.item.id != null) {
      AppDb.instance.updateMaterialPos(widget.item.id!, ms);
    }
  }

  Future<void> _loadSavedFlag() async {
    final id = widget.item.id;
    if (id == null || _subs.isEmpty) return;
    final saved = await AppDb.instance.isSentenceSaved(id, _cur);
    if (mounted) setState(() => _sentenceSaved = saved);
  }

  /// 收藏当前句：同资料同句唯一；再次点取消收藏
  Future<void> _toggleSaveSentence() async {
    final id = widget.item.id;
    if (id == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('资料库条目未入库，无法收藏')));
      }
      return;
    }
    if (_subs.isEmpty) return;
    final line = _subs[_cur];
    final rows = await AppDb.instance.listSentences(materialId: id);
    final decision = toggleSavedDecision(
      saved: _sentenceSaved,
      lineIndexes: rows.map((s) => s.lineIndex),
      curIndex: _cur,
    );
    if (decision.action == SavedToggleAction.delete) {
      for (final s in rows) {
        if (s.lineIndex == _cur) {
          await AppDb.instance.deleteSentence(s.id!);
          break;
        }
      }
    } else if (decision.action == SavedToggleAction.save) {
      await AppDb.instance.saveSentence(SavedSentence(
        materialId: id,
        lineIndex: _cur,
        text: line.text,
        translation: line.translation ?? '',
        timeMs: line.start.inMilliseconds,
      ));
    }
    if (mounted) {
      setState(() => _sentenceSaved = decision.newFlag);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(decision.message)));
    }
  }

  /// 设置 A-B 区间：A=当前句起点，B=当前句后第 3 句结尾（不足则到片尾）
  void _setAbHere() {
    if (_subs.isEmpty) return;
    final a = _subs[_cur].start.inMilliseconds;
    final bIdx = (_cur + 3).clamp(0, _subs.length - 1);
    final range = normalizeAbRange(a, _subs[bIdx].end.inMilliseconds, _dur.inMilliseconds);
    setState(() {
      _ab = range;
      _abDone = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('A-B 循环：${formatSeconds(range.aMs ~/ 1000)} → '
            '${formatSeconds(range.bMs ~/ 1000)}（点「循环×」调遍数）')));
  }

  /// 切换循环遍数：0(无限) → 3 → 5 → 10 → 0
  void _cycleAbRepeat() {
    const options = [0, 3, 5, 10];
    final i = options.indexOf(_abRepeat);
    setState(() => _abRepeat = options[(i + 1) % options.length]);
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
    if (_subs.isEmpty) return;
    // 当前句变化时按真实几何居中；同一句不再重复滚，手动翻页不会被抢
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _subs.isEmpty) return;
      final idx = _cur.clamp(0, _subs.length - 1);
      if (idx == _lastCenteredIdx) return;
      final gap = idx - (_lastCenteredIdx < 0 ? idx : _lastCenteredIdx);
      _lastCenteredIdx = idx;
      _centerByGeometry(idx: idx, gap: gap);
    });
  }

  /// 真实几何居中：RenderAbstractViewport 直接算出变高列表里目标句的偏移，
  /// 固定估算行高不再参与精调，误差不会随句数累积。
  /// 目标句尚未被 ListView.builder 构建（大跨度 seek）时，先用估算把它带进可视范围，
  /// 下一帧再按真实几何纠正，估算只影响中间一步。
  void _centerByGeometry({required int idx, required int gap, bool retried = false}) {
    if (!mounted || !_scroll.hasClients || _subs.isEmpty) return;
    final pos = _scroll.position;
    final ctx = _activeKey.currentContext;
    final needJump = ctx == null ||
        needRoughJump(
          indexGap: gap,
          estimatedItemHeight: _lineHeightEstimate,
          viewportHeight: pos.viewportDimension,
        );
    if (needJump && !retried) {
      _scroll.jumpTo(clampScrollTarget(
        target: centerScrollOffset(
          index: idx,
          itemHeight: _lineHeightEstimate,
          viewportHeight: pos.viewportDimension,
          maxScrollExtent: pos.maxScrollExtent,
        ),
        maxScrollExtent: pos.maxScrollExtent,
      ));
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _centerByGeometry(idx: idx, gap: gap, retried: true));
      return;
    }
    final c = _activeKey.currentContext;
    if (c == null) return;
    final box = c.findRenderObject();
    if (box is! RenderBox) return;
    final revealed = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0.5);
    final target = clampScrollTarget(target: revealed.offset, maxScrollExtent: pos.maxScrollExtent);
    if ((target - _scroll.offset).abs() < 1) return;
    _scroll.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  /// 行高估算：按字幕条数动态更新（导入/换字幕后重算）
  double _lineHeightEstimate = 74.0;

  void _recalcLineHeight() {
    if (_subs.isEmpty) {
      _lineHeightEstimate = 74.0;
      return;
    }
    // 取前 30 条的中位高度估算
    final sample = _subs.take(30).toList();
    var total = 0.0;
    for (final s in sample) {
      final lines = (s.text.length / 34).ceil().clamp(1, 6);
      total += 22 + lines * 25.0 + 16;
    }
    _lineHeightEstimate = (total / sample.length).clamp(48.0, 200.0);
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
        _lastCenteredIdx = -1;
      });
      _recalcLineHeight();
      _scrollToCurrent();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('字幕已导入：${_subs.length} 句')));
    }
  }

  // 全局按钮：解析当前播放句。
  void _explainCurrent() => _explainAt(_cur);

  /// 解析指定句。[idx] 由调用方在打开弹窗时快照，播放继续推进也不会写错句。
  Future<void> _explainAt(int idx) async {
    if (_subs.isEmpty) return;
    if (idx < 0 || idx >= _subs.length) return;
    final line = _subs[idx];
    final saved = await AppDb.instance.getAnalysis(
      widget.item.id!,
      idx,
      currentText: line.text,
    );
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ExplainSheet(
        sentence: line.text,
        lineIndex: idx,
        materialId: widget.item.id!,
        savedPayload: saved,
        onTranslated: (t) {
          final target = stableExplainIndex(
            openIndex: idx,
            currentIndex: _cur,
            length: _subs.length,
          );
          if (mounted) setState(() => _subs[target].translation = t);
          // 落库与弹窗解耦：写库失败由 _persistTranslations 自己如实提示。
          unawaited(_persistTranslations({target: t}));
        },
      ),
    );
  }

  /// 整篇解析一览：列出已解析的句子，点条目跳回该句并打开句解弹窗。
  Future<void> _openAnalysisOverview() async {
    if (_subs.isEmpty || widget.item.id == null) return;
    await showWholeAnalysisOverviewSheet(
      context,
      materialId: widget.item.id!,
      lineCount: _subs.length,
      lines: _subs.map((s) => s.text).toList(),
      onJumpToLine: (idx) async {
        if (!mounted || idx < 0 || idx >= _subs.length) return;
        setState(() => _cur = idx);
        await _seek(_subs[idx].start + Duration(milliseconds: _subOffsetMs));
        if (mounted) await _explainAt(idx);
      },
    );
  }

  /// 全篇语法解析：整篇交 AI（在线/离线）→ 按句回填 analyses + 译文。
  Future<void> _openWholeAnalysis() async {
    if (_subs.isEmpty || widget.item.id == null) return;
    final lines = _subs.map((s) => s.text).toList();
    // A 版给在线 API（只返回 JSON）；B 版给豆包复制（生成可下载 .json 文件 + 自检）。
    final prompt = buildWholePrompt(lines, level: AppSettings.analysisLevel);
    final doubaoPrompt =
        buildWholePrompt(lines, level: AppSettings.analysisLevel, forDoubao: true);

    // 先把全篇提示词拆成 system / user，便于在线发送。
    final systemPart = prompt.substring(0, prompt.indexOf('句子如下：'));
    final userPart = prompt.substring(prompt.indexOf('句子如下：'));
    final picked = await showWholeAnalysisSheet(
      context,
      prompt: prompt,
      doubaoPrompt: doubaoPrompt,
      lineCount: lines.length,
    );
    if (picked == null || !mounted) return;

    final id = widget.item.id!;
    final wholeProgress = ValueNotifier<String>('准备中（首次可能需下载模型）…');
    _wholeProgress = wholeProgress;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ValueListenableBuilder<String>(
        valueListenable: wholeProgress,
        builder: (_, text, _) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('正在解析全篇'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(text),
              ],
            ),
          ),
        ),
      ),
    );

    final sw = Stopwatch()..start();
    int onDeviceSkipped = 0;
    int preservedCount = 0;
    int onDeviceCandidates = -1; // -1=非端侧路径
    try {
      Map<int, AnalysisResult> map;
      if (picked.rawText == '__ONDEVICE__') {
        // 端侧只做离线兜底：先查已有来源，在线/导入结果不许被端侧覆盖。
        final existing = await AppDb.instance.listAnalysisSources(id, texts: lines);
        final writable = planOnDeviceOverwrite(
          {for (var i = 0; i < lines.length; i++) i}, existing);
        preservedCount = lines.length - writable.length;
        final items = <({int index, String english, String? translation})>[
          for (var i = 0; i < lines.length; i++)
            if (writable.contains(i))
              (index: i, english: lines[i], translation: _subs[i].translation),
        ];
        onDeviceCandidates = items.length;
        final llm = await OnDeviceLlmService.grammarBatch(
          items,
          onProgress: (stage, _) => _wholeProgress?.value = stage,
        );
        onDeviceSkipped = llm.skipped;
        map = llm.items.map((k, v) => MapEntry(k, AnalysisResult(
              structure: v.structure,
              phrases: v.phrases.map((e) => AiPhrase(e.phrase, e.meaning)).toList(),
              grammar: v.grammar,
              translation: v.translation,
            )));
      } else {
        final raw = picked.rawText == '__ONLINE__'
            ? await AiService.sendPrompt(
                systemPart,
                userPart,
                // 整篇长 JSON：按句数放宽超时并给输出上限，避免半截结果。
                maxTokens: wholeMaxTokens(lines.length),
                timeoutSeconds: wholeTimeoutSeconds(lines.length),
              )
            : picked.rawText;
        // 导入前校验（契约：条数=N、index 连续不重复、五字段齐、phrases 键合法）。
        // 不通过就整批拒收并指出缺哪条，绝不静默丢行或让后者覆盖前者。
        final check = validateWholeImport(raw, lineCount: lines.length);
        if (!check.ok) {
          throw Exception('导入校验未通过，未写入任何句子：${check.message}');
        }
        map = parseWholeAnalysis(raw, lineCount: lines.length);
      }
      if (map.isEmpty) {
        if (picked.source == 'ondevice' && onDeviceCandidates == 0) {
          throw Exception('这 $preservedCount 句已有在线/导入解析结果，端侧兜底不覆盖；'
              '要重解析请先删除对应句解');
        }
        if (picked.source == 'ondevice' && onDeviceSkipped > 0) {
          throw Exception('端侧模型 $onDeviceSkipped 句都没出有效结果（已拒收示例复读，未入库）；'
              '建议用导入结果或在线 AI');
        }
        throw Exception('没解析出可分配的句子，请确认结果含 index 行号或【句N】标题');
      }

      // 批量写库 + 收集 payload 与译文，一次 setState 回填。
      final payloads = <int, String>{};
      final translations = <int, String>{};
      for (final e in map.entries) {
        payloads[e.key] = json.encode(e.value.toJson());
        if (e.value.translation.isNotEmpty) translations[e.key] = e.value.translation;
      }
      await AppDb.instance.saveAnalysesBatch(id, payloads,
          source: picked.source, lines: lines);
      await _persistTranslations(translations);
      sw.stop();
      if (mounted) {
        setState(() {
          for (final e in translations.entries) {
            if (e.key >= 0 && e.key < _subs.length) _subs[e.key].translation = e.value;
          }
        });
        Navigator.of(context).pop();
        // 来源写清楚：在线整篇一次请求 / 端侧逐句推理 / 导入只是解析回填，三者耗时不可混读。
        final label = switch (picked.source) {
          'online' => '在线·豆包',
          'ondevice' => '端侧模型',
          _ => '导入结果',
        };
        final hint = completionHint(map.length, lines.length);
        final skippedHint = onDeviceSkipped > 0
            ? '；端侧 $onDeviceSkipped 句未出有效结果（未入库、未覆盖）' : '';
        final preservedHint = preservedCount > 0
            ? '；已有 $preservedCount 句在线/导入结果未被覆盖' : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('全篇解析完成（$label）：已回填 ${map.length} 句，'
                '${formatElapsed(sw.elapsedMilliseconds, lines.length)}'
                '${hint == null ? '' : '；$hint'}'
                '$skippedHint$preservedHint'),
            duration: const Duration(seconds: 6),
          ),
        );
      }
    } catch (e) {
      sw.stop();
      if (mounted) {
        Navigator.of(context).pop();
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('全篇解析失败'),
            content: Text('$e'),
            actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('好的'))],
          ),
        );
      }
    }
  }

  /// 端侧英→中翻译：用 Hy-MT2 逐句翻译，回填到字幕下方中文行。
  Future<void> _translateOnDevice() async {
    if (_subs.isEmpty || widget.item.id == null) return;
    final lines = _subs.map((s) => s.text).toList();
    final progress = ValueNotifier<String>('准备中（首次需下载约 1.1GB 模型）…');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ValueListenableBuilder<String>(
        valueListenable: progress,
        builder: (_, text, _) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('端侧翻译成中文'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(text),
                const SizedBox(height: 8),
                const Text('翻译全程在手机本地，不联网、不上传字幕。',
                    style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
    final sw = Stopwatch()..start();
    try {
      final translated = await OnDeviceLlmService.translateBatch(
        lines,
        onProgress: (stage, _) => progress.value = stage,
      );
      sw.stop();
      if (!mounted) return;
      // 端侧只作备用：已有译文（SRT 自带中文、在线/导入豆包、已落库叠加）的行不覆盖。
      final items = planOnDeviceTranslations(
        translated: translated,
        existing: _subs.map((s) => s.translation).toList(),
      );
      await _persistTranslations(items);
      setState(() {
        for (final e in items.entries) _subs[e.key].translation = e.value;
      });
      Navigator.of(context).pop();
      final produced = translated.where((t) => t.isNotEmpty).length;
      final preserved = produced - items.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('端侧翻译完成：写入 ${items.length} 句，'
              '${formatElapsed(sw.elapsedMilliseconds, lines.length)}'
              '${preserved > 0 ? '；$preserved 句已有译文，未覆盖' : ''}'),
          duration: const Duration(seconds: 6),
        ),
      );
    } catch (e) {
      sw.stop();
      if (!mounted) return;
      Navigator.of(context).pop();
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('端侧翻译失败'),
          content: Text('$e'),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('好的'))],
        ),
      );
    }
  }

  /// 全篇词汇表：用当前字幕正文实时分析，点词跳回原句。
  Future<void> _openVocabSheet() async {
    if (_subs.isEmpty) return;
    final cards = await AppDb.instance.listWords();
    if (!mounted) return;
    final saved = cards.map((c) => c.word.toLowerCase()).toSet();
    await showVocabSheet(
      context,
      lines: _subs.map((s) => s.text).toList(),
      savedWords: saved,
      onJumpToLine: (idx) {
        if (!mounted) return;
        if (idx < 0 || idx >= _subs.length) return;
        setState(() => _cur = idx);
        _seek(_subs[idx].start + Duration(milliseconds: _subOffsetMs));
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    TtsService.stop();
    if (_fullscreen) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (widget.item.id != null) {
      AppDb.instance.updateMaterialPos(widget.item.id!, _pos.inMilliseconds);
    }
    _video?.removeListener(_onVideoState);
    _video?.dispose();
    _audio?.dispose();
    _recPlayer?.dispose();
    _recorder?.dispose();
    _transform.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isVideo = widget.item.kind == 'video';
    // 全屏时整页只留视频，不能让 AppBar / 字幕列表 / 控制条再占高度，
    // 否则横屏下视频只露出上半截（大哥 12-16 截图反馈）
    if (_fullscreen && isVideo && _video != null && _video!.value.isInitialized) {
      return Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: _buildVideoStage(),
      );
    }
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
          : LayoutBuilder(
              builder: (context, constraints) => Column(
              children: [
                if (isVideo)
                  // 竖屏视频（ar<1）按屏宽撑满会高过整屏、把字幕/解析挤出屏幕；
                  // 这里按可用高度钳制视频舞台，给字幕列表和控制区留出可操作空间。
                  Container(
                    color: Colors.black,
                    width: double.infinity,
                    alignment: Alignment.center,
                    height: _video != null && _video!.value.isInitialized
                        ? videoStageMaxHeight(
                            aspectRatio: _video!.value.aspectRatio == 0 ? 16 / 9 : _video!.value.aspectRatio,
                            screenWidth: constraints.maxWidth,
                            availableHeight: constraints.maxHeight,
                          )
                        : 200,
                    child: _video != null && _video!.value.isInitialized
                        ? _buildVideoStage()
                        : const Center(child: CircularProgressIndicator(color: Colors.white)),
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
                // 字幕对齐校准面板
                if (_showOffsetBar)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                    child: _buildOffsetPanel(cs),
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
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                tooltip: _controlsHidden ? '展开控制键' : '隐藏控制键',
                                icon: Icon(_controlsHidden ? Icons.expand_less : Icons.expand_more, size: 18),
                                onPressed: () => setState(() => _controlsHidden = !_controlsHidden),
                              ),
                            ],
                          ),
                          if (!_controlsHidden)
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
                          // 用 Wrap 允许窄屏换行，避免 AI 句解按钮被裁掉
                          if (!_controlsHidden)
                          Wrap(
                            spacing: 6,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              FilterChip(
                                avatar: Icon(_recording ? Icons.stop : Icons.mic, size: 18),
                                label: Text(_recording ? '停止录音' : '跟读'),
                                selected: _recording,
                                onSelected: (_) => _toggleRecord(),
                              ),
                              if (_recPath != null)
                                ActionChip(
                                  avatar: const Icon(Icons.play_circle_outline, size: 18),
                                  label: const Text('回放'),
                                  onPressed: _playRecording,
                                ),
                              ActionChip(
                                avatar: Icon(
                                  Icons.tune,
                                  size: 18,
                                  color: _subOffsetMs == 0 ? null : cs.primary,
                                ),
                                label: Text(_subOffsetMs == 0 ? '对齐校准' : '偏移${(_subOffsetMs / 1000).toStringAsFixed(1)}s'),
                                onPressed: () => setState(() => _showOffsetBar = !_showOffsetBar),
                              ),
                              FilterChip(
                                avatar: Icon(_showSubs ? Icons.visibility_off_outlined : Icons.visibility, size: 18),
                                label: Text(_showSubs ? '盲听' : '显示字幕'),
                                selected: !_showSubs,
                                onSelected: (_) {
                                  setState(() => _showSubs = !_showSubs);
                                  if (_showSubs) {
                                    _lastCenteredIdx = -1;
                                    _scrollToCurrent();
                                  }
                                },
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.subtitles, size: 18),
                                label: Text('字幕${AppSettings.subtitlePositionLabel(_subPos)}'),
                                onPressed: _cycleSubPos,
                              ),
                              ActionChip(
                                avatar: Icon(Icons.repeat,
                                    size: 18, color: _ab != null ? cs.primary : null),
                                label: Text(_ab == null
                                    ? 'A-B循环'
                                    : 'A-B ${_abRepeat == 0 ? "∞" : _abRepeat}遍'),
                                onPressed: _subs.isEmpty ? null : _setAbHere,
                              ),
                              if (_ab != null)
                                ActionChip(
                                  avatar: const Icon(Icons.numbers, size: 18),
                                  label: const Text('循环遍数'),
                                  onPressed: _cycleAbRepeat,
                                ),
                              if (isVideo)
                                ActionChip(
                                  avatar: Icon(
                                      _audioOnly ? Icons.visibility_off : Icons.headphones,
                                      size: 18),
                                  label: Text(_audioOnly ? '显示画面' : '只听'),
                                  onPressed: () => setState(() => _audioOnly = !_audioOnly),
                                ),
                              ActionChip(
                                avatar: Icon(
                                    _sentenceSaved ? Icons.bookmark : Icons.bookmark_border,
                                    size: 18,
                                    color: _sentenceSaved ? cs.primary : null),
                                label: Text(_sentenceSaved ? '已收难句' : '收藏难句'),
                                onPressed: _subs.isEmpty ? null : _toggleSaveSentence,
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.auto_awesome, size: 18),
                                label: const Text('AI 句解'),
                                onPressed: _subs.isEmpty ? null : _explainCurrent,
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.spellcheck, size: 18),
                                label: const Text('全篇词汇'),
                                onPressed: _subs.isEmpty ? null : _openVocabSheet,
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.auto_stories, size: 18),
                                label: const Text('全篇解析'),
                                onPressed: _subs.isEmpty ? null : _openWholeAnalysis,
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.list_alt, size: 18),
                                label: const Text('解析一览'),
                                onPressed: _subs.isEmpty ? null : _openAnalysisOverview,
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.translate, size: 18),
                                label: const Text('端侧翻译'),
                                onPressed: _subs.isEmpty ? null : _translateOnDevice,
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
          ),
    );
  }

  /// 画面字幕浮层：按 _subPos 放在上/中/下，避免与视频自带字幕挤在一起
  Widget _subtitleOverlay(double fontSize) {
    final line = _subs.isNotEmpty ? _subs[_cur] : null;
    if (line == null || !_showSubs) return const SizedBox.shrink();
    final txt = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        line.text,
        textAlign: TextAlign.center,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Colors.white,
          fontSize: fontSize,
          height: 1.35,
          fontWeight: FontWeight.w600,
          shadows: const [Shadow(color: Colors.black87, blurRadius: 5)],
        ),
      ),
    );
    // 上/下用 Positioned，中用一个铺满的 Center
    if (_subPos == 0) {
      return Positioned(top: 34, left: 8, right: 8, child: Center(child: txt));
    }
    if (_subPos == 2) {
      return Positioned(bottom: 44, left: 8, right: 8, child: Center(child: txt));
    }
    return Positioned.fill(child: Center(child: txt));
  }

  /// 视频舞台：双指缩放 / 点按播放暂停 / 全屏 / 画面上叠加时间与当前字幕
  Widget _buildVideoStage() {
    final ar = _video!.value.aspectRatio == 0 ? 16 / 9 : _video!.value.aspectRatio;

    final stage = InteractiveViewer(
      transformationController: _transform,
      minScale: 1.0,
      maxScale: 4.0,
      onInteractionUpdate: (d) {
        final s = _transform.value.getMaxScaleOnAxis();
        if ((s - _scale).abs() > 0.01) setState(() => _scale = s);
      },
      child: AspectRatio(
        aspectRatio: ar,
        child: GestureDetector(
          onTap: _togglePlay,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 只听模式：画面完全藏掉，但视频继续解码播声音
              if (_audioOnly)
                const ColoredBox(color: Colors.black)
              else
                VideoPlayer(_video!),
              // 字幕浮层：位置可选上/中/下
              _subtitleOverlay(15),
              // 画面底部渐变 + 时间
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 22, 10, 6),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black.withValues(alpha: 0.65)],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(
                            '${_fmt(_pos)} / ${_fmt(_dur)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Spacer(),
                          if (_scale > 1.02)
                            Text('${(_scale * 100).toStringAsFixed(0)}%',
                                style: const TextStyle(color: Colors.white70, fontSize: 11)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              // 播放/暂停大按钮
              if (!_playing)
                const Center(
                  child: Icon(Icons.play_circle_fill, size: 60, color: Colors.white70),
                ),
              // 右上角：全屏
              Positioned(
                top: 4,
                right: 4,
                child: Material(
                  color: Colors.black38,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _toggleFullscreen,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ),
                ),
              ),
              // 左上角：重置缩放（放大后出现）
              if (_scale > 1.02)
                Positioned(
                  top: 4,
                  left: 4,
                  child: Material(
                    color: Colors.black38,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () {
                        _transform.value = Matrix4.identity();
                        setState(() => _scale = 1.0);
                      },
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.zoom_out_map, color: Colors.white, size: 20),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    // 非全屏：把常显细进度条叠在画面舞台「之外」，避开 InteractiveViewer 双指缩放
    // 与点按播放的手势竞争；字幕列表、底部控制区、全屏逻辑一概不动。
    if (!_fullscreen) {
      return Stack(
        children: [
          stage,
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildMiniProgress(),
          ),
        ],
      );
    }

    // 全屏：视频整帧铺满 + 悬浮控制条（点画面可显隐），不再只显示一行时间
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 视频舞台：FittedBox(contain) 整帧铺满，不被裁掉
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _showFsControls = !_showFsControls),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: 1600,
                    height: 1600 / ar,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        VideoPlayer(_video!),
                        _subtitleOverlay(26),
                        if (!_playing)
                          const Center(
                            child: Icon(Icons.play_circle_fill, size: 72, color: Colors.white70),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 顶部信息栏（可隐藏）
          if (_showFsControls)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 6, 12, 18),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xCC000000), Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _toggleFullscreen,
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                    ),
                    Expanded(
                      child: Text(
                        widget.item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 15),
                      ),
                    ),
                    if (_scale > 1.02)
                      Text('${(_scale * 100).toStringAsFixed(0)}%',
                          style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
            ),
          // 底部悬浮控制条（进度/播放/逐句/速度/字幕位置/退出）
          if (_showFsControls)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _buildFsControls(cs),
            ),
        ],
      ),
    );
  }

  /// 小窗口底部常显细进度条：可点可拖，与底部控制区共用 _pos / _seek，天然同步。
  Widget _buildMiniProgress() {
    final cs = Theme.of(context).colorScheme;
    final f = progressFraction(posMs: _pos.inMilliseconds, durationMs: _dur.inMilliseconds);
    final barH = _miniDragging ? 5.0 : 3.0;
    return SizedBox(
      height: 16, // 手指命中区，细条本身只有 3~5px，不遮画面
      child: LayoutBuilder(
        builder: (_, cons) {
          final w = cons.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 用 onTapUp 而非 onTapDown：拖动胜出时 tap 被取消，不会误触发一次 seek
            onTapUp: (d) {
              _miniPreview(d.localPosition.dx, w);
              _miniCommit();
            },
            onHorizontalDragStart: (_) => setState(() => _miniDragging = true),
            onHorizontalDragUpdate: (d) => _miniPreview(d.localPosition.dx, w),
            onHorizontalDragEnd: (_) => _miniCommit(),
            onHorizontalDragCancel: () => _miniCommit(),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(height: barH, color: cs.primary.withValues(alpha: 0.25)),
                ),
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: f * w,
                  child: Container(height: barH, color: cs.primary),
                ),
                if (_miniDragging)
                  Positioned(
                    left: (f * w - 5).clamp(0.0, (w - 10).clamp(0.0, w)),
                    bottom: 0,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 拖动中只更新预览，不真的 seek（视频 seek 是重操作，频繁调用会卡）。
  void _miniPreview(double dx, double width) {
    final ms = seekMsFromDx(dx: dx, width: width, durationMs: _dur.inMilliseconds);
    if (ms != _pos.inMilliseconds) setState(() => _pos = Duration(milliseconds: ms));
  }

  /// 松手/点击才提交一次 seek，_seek 内部会夹到 _dur。
  void _miniCommit() {
    _miniDragging = false;
    _seek(_pos);
    if (mounted) setState(() {});
  }

  /// 全屏悬浮控制条
  Widget _buildFsControls(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xDD000000)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(_fmt(_pos),
                  style: const TextStyle(color: Colors.white, fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()])),
              Expanded(
                child: Slider(
                  value: (_dur.inMilliseconds > 0
                      ? (_pos.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0)
                      : 0.0),
                  activeColor: cs.primary,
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
              Text(_fmt(_dur),
                  style: const TextStyle(color: Colors.white, fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              _fsIcon(Icons.skip_previous, '上一句',
                  _subs.isEmpty ? null : () => _seek(_subs[(_cur - 1).clamp(0, _subs.length - 1)].start)),
              _fsIcon(Icons.repeat_one, '单句循环', () => setState(() => _loop = !_loop),
                  selected: _loop),
              IconButton.filled(
                tooltip: _playing ? '暂停' : '播放',
                iconSize: 28,
                onPressed: _togglePlay,
                icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
              ),
              _fsIcon(Icons.skip_next, '下一句',
                  _subs.isEmpty ? null : () => _seek(_subs[(_cur + 1).clamp(0, _subs.length - 1)].start)),
              TextButton(
                onPressed: _changeSpeed,
                child: Text('${_speed}x',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
              TextButton.icon(
                onPressed: _cycleSubPos,
                icon: const Icon(Icons.subtitles, size: 18, color: Colors.white),
                label: Text('字幕${AppSettings.subtitlePositionLabel(_subPos)}',
                    style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
              TextButton.icon(
                onPressed: _subs.isEmpty ? null : _setAbHere,
                icon: const Icon(Icons.repeat, size: 18, color: Colors.white),
                label: Text(_ab == null ? 'A-B' : (_abRepeat == 0 ? '∞' : '${_abRepeat}遍'),
                    style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
              TextButton.icon(
                onPressed: _toggleSaveSentence,
                icon: Icon(_sentenceSaved ? Icons.bookmark : Icons.bookmark_border,
                    size: 18, color: Colors.white),
                label: Text(_sentenceSaved ? '已收句' : '收句',
                    style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
              _fsIcon(Icons.fullscreen_exit, '退出全屏', _toggleFullscreen),
            ],
          ),
        ],
      ),
    );
  }

  Widget _fsIcon(IconData icon, String tip, VoidCallback? onPressed, {bool selected = false}) => IconButton(
        tooltip: tip,
        onPressed: onPressed,
        icon: Icon(icon, color: selected ? csAccent : Colors.white),
      );

  Color get csAccent => Theme.of(context).colorScheme.primary;


  Future<void> _toggleFullscreen() async {
    setState(() => _fullscreen = !_fullscreen);
    await SystemChrome.setPreferredOrientations(
      _fullscreen
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [DeviceOrientation.portraitUp],
    );
    // 隐藏状态栏/导航栏，横屏才真的铺满；退出时恢复
    await SystemChrome.setEnabledSystemUIMode(
      _fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  /// 字幕对齐校准面板
  Widget _buildOffsetPanel(ColorScheme cs) {
    final secs = (_subOffsetMs / 1000.0);
    final sign = secs > 0 ? '+' : '';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.tune, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Text('字幕对齐校准',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.primary)),
              const Spacer(),
              Text('偏移 $sign${secs.toStringAsFixed(2)} 秒',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 2),
          Text('字幕比视频早/晚时调这里，画面与字幕就对得上了',
              style: TextStyle(fontSize: 11, color: cs.outline)),
          const SizedBox(height: 8),
          Row(
            children: [
              _offsetBtn('早 0.5s', () => _adjustOffset(500)),
              const SizedBox(width: 6),
              _offsetBtn('早 0.1s', () => _adjustOffset(100)),
              const SizedBox(width: 6),
              _offsetBtn('晚 0.1s', () => _adjustOffset(-100)),
              const SizedBox(width: 6),
              _offsetBtn('晚 0.5s', () => _adjustOffset(-500)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _autoAlign,
                  icon: const Icon(Icons.my_location, size: 16),
                  label: const Text('按当前句自动对齐', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton(
                onPressed: () => _adjustOffset(-_subOffsetMs),
                child: const Text('归零', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _offsetBtn(String label, VoidCallback onTap) => Expanded(
        child: OutlinedButton(
          onPressed: onTap,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(label, style: const TextStyle(fontSize: 11)),
        ),
      );

  Widget _buildLine(int i) {
    final cs = Theme.of(context).colorScheme;
    final line = _subs[i];
    final active = i == _cur;
    final toks = tokenizeLine(line.text);
    return Container(
      key: active ? _activeKey : null,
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
                      const Spacer(),
                      // 每句 AI 解析：显式传本行号 i，与整行 seek / 点词查词分层。
                      GestureDetector(
                        onTap: () => _explainAt(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.auto_awesome, size: 13, color: cs.primary),
                              const SizedBox(width: 2),
                              Text('AI', style: TextStyle(fontSize: 11, color: cs.primary)),
                            ],
                          ),
                        ),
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
                            word: t,
                            sentence: line.text,
                            materialId: widget.item.id,
                            translation: line.translation ?? '',
                            timeMs: line.start.inMilliseconds),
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
  final int lineIndex;
  final int materialId;
  final String? savedPayload;
  const _ExplainSheet({
    required this.sentence,
    required this.onTranslated,
    required this.lineIndex,
    required this.materialId,
    this.savedPayload,
  });

  @override
  State<_ExplainSheet> createState() => _ExplainSheetState();
}

class _ExplainSheetState extends State<_ExplainSheet> with SingleTickerProviderStateMixin {
  // 已有保存结果就直接停在「结果」页，别让用户以为导入完没生效；
  // 没有结果时仍停在「在线解析」，不逼用户多点一次。
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: (widget.savedPayload != null && widget.savedPayload!.isNotEmpty) ? 2 : 0,
  );
  AnalysisResult? _data;
  String? _error;
  bool _loading = false;
  String _source = '';

  // 离线导入
  final TextEditingController _importCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.savedPayload != null && widget.savedPayload!.isNotEmpty) {
      try {
        final m = jsonDecode(widget.savedPayload!) as Map<String, dynamic>;
        _data = AnalysisResult.fromJson(m);
        _source = '已保存的结果';
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _importCtrl.dispose();
    super.dispose();
  }

  /// 让「发出去的提示词」在 App 内可见，不再只存在于代码里。
  Future<void> _showExplainPrompt() async {
    final p = AiService.explainSystemPromptFor(AppSettings.analysisLevel);
    await showDialog<void>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('本次在线解析的提示词'),
        content: SingleChildScrollView(child: Text(p)),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: p));
              if (dctx.mounted) Navigator.pop(dctx);
            },
            child: const Text('复制'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _save(AnalysisResult r, String source) async {
    await AppDb.instance.saveAnalysis(
      widget.materialId,
      widget.lineIndex,
      jsonEncode(r.toJson()),
      source: source,
      sourceText: widget.sentence,
    );
    if (mounted) {
      setState(() {
        _data = r;
        _source = source;
      });
      if (r.translation.isNotEmpty) widget.onTranslated(r.translation);
      // 跳到结果页签，立刻看到导入效果
      if (_tabs.index != 2) _tabs.animateTo(2);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已保存，下次打开直接看')));
    }
  }

  /// 路线一：在线解析（用自己的 AI Key）
  Future<void> _runOnline() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await AnalysisService.analyzeOnline(widget.sentence);
      await _save(r, '在线解析');
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 路线二：离线导入（豆包等外部 AI 的结果，不需要联网）
  Future<void> _runImport() async {
    final text = _importCtrl.text.trim();
    if (text.isEmpty) {
      setState(() => _error = '请先粘贴内容，或从文件导入');
      return;
    }
    try {
      final r = AnalysisService.parseImported(text);
      await _save(r, '离线导入');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _pickFile() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final src = files.first.path;
    if (src == null) return;
    try {
      final txt = await File(src).readAsString();
      if (!mounted) return;
      setState(() => _importCtrl.text = txt);
      await _runImport();
    } catch (e) {
      if (mounted) setState(() => _error = '读取文件失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dt = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('语法分析',
                        style: dt.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                  ),
                  if (_source.isNotEmpty)
                    Text(_source,
                        style: TextStyle(fontSize: 11, color: cs.outline)),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              tabs: const [
                Tab(text: '在线解析'),
                Tab(text: '离线导入'),
                Tab(text: '结果'),
              ],
            ),
            Flexible(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _tabOnline(cs, dt),
                  _tabImport(cs, dt),
                  _tabResult(cs, dt),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabOnline(ColorScheme cs, TextTheme dt) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      children: [
        Text('用你自己的 AI 解析这句（DeepSeek / Groq / Gemini，Key 在设置里）',
            style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
        const SizedBox(height: 10),
        Text(widget.sentence, style: dt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _loading ? null : _runOnline,
          icon: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.auto_awesome),
          label: Text(_loading ? '解析中…' : '在线解析'),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _showExplainPrompt,
            icon: const Icon(Icons.visibility_outlined, size: 16),
            label: const Text('查看本次提示词'),
          ),
        ),
        Text('不联网也能用：切到「离线导入」页，把豆包等 AI 生成的解析结果粘进来。',
            style: dt.bodySmall?.copyWith(color: cs.outline, height: 1.5)),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: dt.bodySmall?.copyWith(color: cs.error)),
        ],
      ],
    );
  }

  Widget _tabImport(ColorScheme cs, TextTheme dt) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      children: [
        Text('把豆包/其他 AI 生成的解析结果粘进来，或从文件导入。会自动识别 JSON 与 Markdown 两种格式。',
            style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
        const SizedBox(height: 10),
        // 一键复制提示词：省得自己编
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.lightbulb_outline, size: 16, color: cs.primary),
                  const SizedBox(width: 6),
                  Text('推荐做法：一键复制提示词 → 粘到豆包 → 把回答复制回来',
                      style: dt.bodySmall?.copyWith(fontWeight: FontWeight.bold, color: cs.primary)),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _importPromptText(),
                style: dt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: _copyPrompt,
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('复制这段提示词'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _importCtrl,
          maxLines: 8,
          minLines: 5,
          decoration: InputDecoration(
            hintText: '把豆包的回答粘贴到这里\n（JSON 或 Markdown 都能认）',
            border: const OutlineInputBorder(),
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _runImport,
                icon: const Icon(Icons.download_done),
                label: const Text('导入并保存'),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _pickFile,
              icon: const Icon(Icons.folder_open, size: 18),
              label: const Text('选文件'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text('支持格式：{"translation":"…","structure":[…],"phrases":[…],"grammar":[…]} 或中文键的 JSON，或 Markdown 小标题分段（## 翻译 / 意群 / 重点词组 / 语法要点）。',
            style: dt.bodySmall?.copyWith(color: cs.outline, height: 1.5)),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: dt.bodySmall?.copyWith(color: cs.error)),
        ],
      ],
    );
  }

  /// 页面展示的模板与复制出去的提示词同源，避免两处口径不一致。
  /// 语法要点清单复用 AiService.grammarChecklist，与在线解析同一套口径。
  String _importPromptText() => withAnalysisLevel(
        '请用英语老师身份讲解这句英文（来自视频字幕），用中文输出，格式如下：\n'
            '翻译：整句中文翻译\n'
            '意群：\n1. 英文片段 | 中文\n2. 英文片段 | 中文\n'
            '重点词组：\n- 词组 — 中文释义\n'
            '语法要点：\n- 一条一句\n'
            '${AiService.grammarChecklist}\n'
            '原句：${widget.sentence}',
        AppSettings.analysisLevel,
      );

  /// 复制提示词模板到剪贴板
  Future<void> _copyPrompt() async {
    final prompt = _importPromptText();
    try {
      await Clipboard.setData(ClipboardData(text: prompt));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('提示词已复制，去豆包粘贴后把回答复制回来')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('复制失败：$e')));
    }
  }

  Widget _tabResult(ColorScheme cs, TextTheme dt) {
    final d = _data;
    if (d == null || d.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('还没有解析结果\n去「在线解析」或「离线导入」生成一份',
              textAlign: TextAlign.center, style: dt.bodyMedium?.copyWith(color: cs.outline, height: 1.6)),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      children: [
        if (d.translation.isNotEmpty) ...[
          _section('翻译', cs),
          Text(d.translation, style: dt.bodyLarge),
        ],
        if (d.structure.isNotEmpty) ...[
          const SizedBox(height: 12),
          _section('意群拆分', cs),
          ...d.structure.map((s) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• $s', style: dt.bodyMedium),
              )),
        ],
        if (d.phrases.isNotEmpty) ...[
          const SizedBox(height: 12),
          _section('重点词组', cs),
          ...d.phrases.map((ph) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  ph.meaning.isEmpty ? '• ${ph.phrase}' : '• ${ph.phrase} — ${ph.meaning}',
                  style: dt.bodyMedium,
                ),
              )),
        ],
        if (d.grammar.isNotEmpty) ...[
          const SizedBox(height: 12),
          _section('语法与要点', cs),
          ...d.grammar.map((g) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• $g', style: dt.bodyMedium),
              )),
        ],
      ],
    );
  }

  Widget _section(String t, ColorScheme cs) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.primary)),
      );
}
