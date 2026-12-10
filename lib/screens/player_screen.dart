import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/legacy.dart';

import '../api/jellyfin_api.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

class PlayerScreen extends StatefulWidget {
  final Item item;
  final Duration start;
  const PlayerScreen({super.key, required this.item, this.start = Duration.zero});
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player player = Player(
    configuration: PlayerConfiguration(
      bufferSize: settings.bufferMb * 1024 * 1024,
      logLevel: MPVLogLevel.warn,
    ),
  );
  late final VideoController controller = VideoController(
    player,
    configuration: VideoControllerConfiguration(
      enableHardwareAcceleration: settings.hardwareDecoding,
    ),
  );
  final List<StreamSubscription> _subs = [];

  Duration pos = Duration.zero, dur = Duration.zero, buffered = Duration.zero;
  bool playing = false, showControls = true, buffering = true;
  late bool showDiag = settings.showDiagnostics;
  List<Segment> segments = [];
  int vw = 0, vh = 0;
  String decode = '', lastMsg = '';
  double? _drag;
  double _tapX = 0;
  Tracks tracks = const Tracks();
  Timer? _hide, _report;

  bool _fullscreen = false;
  bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<void> _setFullscreen(bool v) async {
    if (!_desktop) return;
    await windowManager.setFullScreen(v);
    if (mounted) setState(() => _fullscreen = v);
  }

  int get _ticks => pos.inMicroseconds * 10;

  String _clean(String s) => s.replaceAll(RegExp(r'api_key=[^&\s"]+'), 'api_key=***');

  void _note(String m) {
    final c = _clean(m);
    debugPrint('[prism] $c');
    if (mounted) setState(() => lastMsg = c);
  }

  /// Leaves fullscreen first, then goes back, so the page behind is never left half-sized.
  Future<void> _leave() async {
    if (_fullscreen) {
      await windowManager.setFullScreen(false);
      _fullscreen = false;
      await Future.delayed(const Duration(milliseconds: 250));
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (Platform.isAndroid) {
      SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
    _subs.addAll([
      player.stream.position.listen((v) => setState(() => pos = v)),
      player.stream.duration.listen((v) => setState(() => dur = v)),
      player.stream.buffer.listen((v) => setState(() => buffered = v)),
      player.stream.playing.listen((v) {
        setState(() => playing = v);
        api.reportProgress(widget.item.id, _ticks, !v);
        _scheduleHide();
      }),
      player.stream.buffering.listen((v) => setState(() => buffering = v)),
      player.stream.tracks.listen((v) => setState(() => tracks = v)),
      player.stream.width.listen((v) => setState(() => vw = v ?? 0)),
      player.stream.height.listen((v) => setState(() => vh = v ?? 0)),
      player.stream.error.listen((e) => _note('ERROR: $e')),
      player.stream.log.listen((l) => _note('${l.level} ${l.prefix}: ${l.text.trim()}')),
    ]);
    _open();
  }

  Future<void> _open() async {
    final url = api.streamUrl(widget.item.id);
    _note('opening ${widget.item.name}');
    await _applySettings();
    try {
      await player.open(
        Media(url, start: widget.start, httpHeaders: {'User-Agent': 'Prism/0.1'}),
        play: true,
      );
    } catch (e) {
      _note('open failed: $e');
      return;
    }
    api.reportStart(widget.item.id, widget.start.inMicroseconds * 10);
    _report = Timer.periodic(const Duration(seconds: 10),
        (_) => api.reportProgress(widget.item.id, _ticks, !playing));
    Future.delayed(const Duration(seconds: 3), _probe);
    api.segments(widget.item.id).then((s) {
      if (mounted) setState(() => segments = s);
    });
    _scheduleHide();
  }

  /// Preferred languages from Settings, handed to mpv before the file opens.
  Future<void> _applySettings() async {
    try {
      final p = player.platform as dynamic;
      if (settings.audioLang.isNotEmpty) {
        await p.setProperty('alang', settings.audioLang);
      }
      if (settings.subLang == 'off') {
        await p.setProperty('sid', 'no');
      } else if (settings.subLang.isNotEmpty) {
        await p.setProperty('slang', settings.subLang);
      }
    } catch (e) {
      debugPrint('[prism] settings not applied: $e');
    }
  }

  /// The intro / recap / credits marker we are currently inside, if any.
  Segment? get _activeSegment {
    if (!settings.skipButtons) return null;
    for (final s in segments) {
      if (s.type != 'Intro' && s.type != 'Recap' && s.type != 'Outro') continue;
      if (pos >= s.start && pos < s.end - const Duration(seconds: 1)) return s;
    }
    return null;
  }

  String _segLabel(String type) {
    switch (type) {
      case 'Intro':
        return 'Skip intro';
      case 'Recap':
        return 'Skip recap';
      case 'Outro':
        return 'Skip credits';
      default:
        return 'Skip';
    }
  }

  /// Ask mpv which decoder and codecs are really in use.
  Future<void> _probe() async {
    try {
      final p = player.platform as dynamic;
      final hw = await p.getProperty('hwdec-current');
      final vf = await p.getProperty('video-format');
      final ac = await p.getProperty('audio-codec-name');
      if (mounted) setState(() => decode = 'hwdec=$hw  video=$vf  audio=$ac');
      debugPrint('[prism] decode: hwdec=$hw video=$vf audio=$ac');
    } catch (_) {}
  }

  void _scheduleHide() {
    _hide?.cancel();
    if (playing && !buffering) {
      _hide = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => showControls = false);
      });
    }
  }

  void _toggleControls() {
    setState(() => showControls = !showControls);
    if (showControls) _scheduleHide();
  }

  void _seekBy(int seconds) {
    var t = pos + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (dur > Duration.zero && t > dur) t = dur;
    player.seek(t);
    setState(() => showControls = true);
    _scheduleHide();
  }

  String _label(String? title, String? lang, String id) {
    final parts = [if (lang != null && lang != 'auto') lang, if (title != null) title];
    return parts.isEmpty ? 'Track $id' : parts.join(' · ');
  }

  void _pickTracks(bool audio) {
    final entries = <({String id, String label, VoidCallback pick})>[];
    if (audio) {
      for (final t in tracks.audio) {
        if (t.id == 'auto' || t.id == 'no') continue;
        entries.add((
          id: t.id,
          label: _label(t.title, t.language, t.id),
          pick: () => player.setAudioTrack(t)
        ));
      }
    } else {
      for (final t in tracks.subtitle) {
        if (t.id == 'auto') continue;
        entries.add((
          id: t.id,
          label: t.id == 'no' ? 'Off' : _label(t.title, t.language, t.id),
          pick: () => player.setSubtitleTrack(t)
        ));
      }
    }
    final curId = audio ? player.state.track.audio.id : player.state.track.subtitle.id;
    showModalBottomSheet(
      context: context,
      backgroundColor: kSurface,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(audio ? 'Audio' : 'Subtitles',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            for (final e in entries)
              ListTile(
                title: Text(e.label),
                selected: e.id == curId,
                trailing: e.id == curId ? const Icon(Icons.check) : null,
                onTap: () {
                  e.pick();
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hide?.cancel();
    _report?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    api.reportStop(widget.item.id, _ticks);
    if (_fullscreen) windowManager.setFullScreen(false);
    player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (Platform.isAndroid) SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  Widget _diagBox() {
    final ahead = (buffered - pos).inSeconds.clamp(0, 99999);
    final state = buffering ? 'BUFFERING' : (playing ? 'playing' : 'paused');
    final lines = [
      'state: $state',
      'time: ${fmt(pos)} / ${fmt(dur)}',
      'buffered ahead: ${ahead}s',
      'video: ${vw}x$vh',
      if (decode.isNotEmpty) decode,
      if (lastMsg.isNotEmpty) lastMsg,
    ];
    return IgnorePointer(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.65), borderRadius: BorderRadius.circular(8)),
        child: Text(lines.join('\n'),
            style: const TextStyle(
                fontSize: 11, fontFamily: 'Consolas', color: Colors.limeAccent, height: 1.3)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final maxMs = dur.inMilliseconds.toDouble();
    final value = (_drag ?? pos.inMilliseconds.toDouble()).clamp(0.0, maxMs <= 0 ? 1.0 : maxMs);
    final title = widget.item.subtitle.isEmpty
        ? widget.item.name
        : '${widget.item.subtitle}  ·  ${widget.item.name}';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _leave();
      },
      child: Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        final k = e.logicalKey;
        if (k == LogicalKeyboardKey.space) {
          player.playOrPause();
        } else if (k == LogicalKeyboardKey.arrowRight) {
          _seekBy(10);
        } else if (k == LogicalKeyboardKey.arrowLeft) {
          _seekBy(-10);
        } else if (k == LogicalKeyboardKey.keyD) {
          setState(() => showDiag = !showDiag);
        } else if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.f11) {
          _setFullscreen(!_fullscreen);
        } else if (k == LogicalKeyboardKey.escape) {
          if (_fullscreen) {
            _setFullscreen(false);
          } else {
            _leave();
          }
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Video(
              controller: controller,
              controls: NoVideoControls,
              fit: BoxFit.contain,
              subtitleViewConfiguration: SubtitleViewConfiguration(
                style: TextStyle(
                  fontSize: 32 * settings.subScale,
                  height: 1.4,
                  color: Colors.white,
                  backgroundColor: const Color(0xAA000000),
                ),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 48),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              onDoubleTapDown: (d) => _tapX = d.localPosition.dx,
              onDoubleTap: () {
                if (_desktop) {
                  _setFullscreen(!_fullscreen);
                } else {
                  _seekBy(_tapX < width / 2 ? -10 : 10);
                }
              },
            ),
            if (buffering) const Center(child: CircularProgressIndicator()),
            IgnorePointer(
              ignoring: !showControls,
              child: AnimatedOpacity(
                opacity: showControls ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black87, Colors.transparent, Colors.transparent, Colors.black87],
                      stops: [0, 0.25, 0.7, 1],
                    ),
                  ),
                  child: SafeArea(
                    child: Column(
                      children: [
                        Row(children: [
                          IconButton(
                              icon: const Icon(Icons.arrow_back),
                              onPressed: _leave),
                          Expanded(
                            child: Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.w600)),
                          ),
                          IconButton(
                              tooltip: 'Diagnostics (D)',
                              icon: const Icon(Icons.bug_report_outlined),
                              onPressed: () => setState(() => showDiag = !showDiag)),
                        ]),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                                iconSize: 38,
                                icon: const Icon(Icons.replay_10),
                                onPressed: () => _seekBy(-10)),
                            const SizedBox(width: 24),
                            IconButton.filled(
                              iconSize: 48,
                              icon: Icon(playing ? Icons.pause : Icons.play_arrow_rounded),
                              onPressed: player.playOrPause,
                            ),
                            const SizedBox(width: 24),
                            IconButton(
                                iconSize: 38,
                                icon: const Icon(Icons.forward_10),
                                onPressed: () => _seekBy(10)),
                          ],
                        ),
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(children: [
                            Text(fmt(Duration(milliseconds: value.round()))),
                            Expanded(
                              child: Slider(
                                value: value,
                                max: maxMs <= 0 ? 1 : maxMs,
                                onChanged: (v) => setState(() => _drag = v),
                                onChangeEnd: (v) {
                                  player.seek(Duration(milliseconds: v.round()));
                                  setState(() => _drag = null);
                                },
                              ),
                            ),
                            Text(fmt(dur)),
                            const SizedBox(width: 8),
                            IconButton(
                                tooltip: 'Audio',
                                icon: const Icon(Icons.audiotrack),
                                onPressed: () => _pickTracks(true)),
                            IconButton(
                                tooltip: 'Subtitles',
                                icon: const Icon(Icons.subtitles),
                                onPressed: () => _pickTracks(false)),
                            if (_desktop)
                              IconButton(
                                  tooltip: 'Fullscreen (F)',
                                  icon: Icon(_fullscreen
                                      ? Icons.fullscreen_exit
                                      : Icons.fullscreen),
                                  onPressed: () => _setFullscreen(!_fullscreen)),
                          ]),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_activeSegment != null)
              Positioned(
                right: 28,
                bottom: 120,
                child: FilledButton.icon(
                  onPressed: () => player.seek(_activeSegment!.end),
                  icon: const Icon(Icons.skip_next_rounded),
                  label: Text(_segLabel(_activeSegment!.type)),
                  style: FilledButton.styleFrom(minimumSize: const Size(150, 46)),
                ),
              ),
            if (showDiag)
              SafeArea(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12, bottom: 90),
                    child: _diagBox(),
                  ),
                ),
              ),
          ],
        ),
      ),
    ));
  }
}
