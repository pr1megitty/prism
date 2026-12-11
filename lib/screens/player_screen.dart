import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/legacy.dart';

import '../api/jellyfin_api.dart';
import '../player/labels.dart';
import '../player/panels.dart';
import '../player/seek_bar.dart';
import '../settings.dart';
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

  // What is playing
  late Item _item = widget.item;
  Item? _full; // full details of the current item: chapters, streams, trickplay
  List<Segment> segments = [];
  List<Item> _episodes = [];
  String? _episodesSeason;

  // Playback state
  Duration pos = Duration.zero, dur = Duration.zero, buffered = Duration.zero;
  bool playing = false, showControls = true, buffering = true;
  late bool showDiag = settings.showDiagnostics;
  int vw = 0, vh = 0;
  String decode = '', lastMsg = '';
  Tracks tracks = const Tracks();

  // UI state
  String? _panel; // chapters | tracks | settings | episodes
  double _rate = 1.0;
  bool _boost = false;
  bool _fill = false;
  int _sleepMin = 0;
  double _subDelay = 0, _audioDelay = 0;
  String? _toast;
  double _pinch = 1.0;
  double _tapX = 0;
  bool _fullscreen = false;
  Timer? _hide, _report, _sleep, _toastT;

  bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  int get _ticks => pos.inMicroseconds * 10;

  String _clean(String s) => s.replaceAll(RegExp(r'api_key=[^&\s"]+'), 'api_key=***');

  void _note(String m) {
    final c = _clean(m);
    debugPrint('[prism] $c');
    if (mounted) setState(() => lastMsg = c);
  }

  void _showToast(String t) {
    _toastT?.cancel();
    setState(() => _toast = t);
    _toastT = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  // ------------------------------------------------------------------ lifecycle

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
        api.reportProgress(_item.id, _ticks, !v);
        _scheduleHide();
      }),
      player.stream.buffering.listen((v) => setState(() => buffering = v)),
      player.stream.tracks.listen((v) => setState(() => tracks = v)),
      player.stream.width.listen((v) => setState(() => vw = v ?? 0)),
      player.stream.height.listen((v) => setState(() => vh = v ?? 0)),
      player.stream.completed.listen((c) {
        if (c) _onCompleted();
      }),
      player.stream.error.listen((e) => _note('ERROR: $e')),
      player.stream.log.listen((l) => _note('${l.level} ${l.prefix}: ${l.text.trim()}')),
    ]);
    _report = Timer.periodic(const Duration(seconds: 10),
        (_) => api.reportProgress(_item.id, _ticks, !playing));
    _open(widget.start);
  }

  @override
  void dispose() {
    _hide?.cancel();
    _report?.cancel();
    _sleep?.cancel();
    _toastT?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    api.reportStop(_item.id, _ticks);
    if (_fullscreen) windowManager.setFullScreen(false);
    player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (Platform.isAndroid) SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  // ------------------------------------------------------------------ opening media

  Future<void> _open(Duration start) async {
    final it = _item;
    _note('opening ${it.name}');
    _loadDetails(it);
    await _applySettings();
    try {
      await player.open(
        Media(api.streamUrl(it.id), start: start, httpHeaders: {'User-Agent': 'Prism/0.1'}),
        play: true,
      );
    } catch (e) {
      _note('open failed: $e');
      return;
    }
    if (_rate != 1.0) player.setRate(_rate);
    api.reportStart(it.id, start.inMicroseconds * 10);
    Future.delayed(const Duration(seconds: 3), _probe);
    _scheduleHide();
  }

  Future<void> _switchTo(Item it) async {
    api.reportStop(_item.id, _ticks);
    setState(() {
      _item = it;
      _full = null;
      segments = [];
      _panel = null;
      pos = Duration.zero;
      dur = Duration.zero;
      buffered = Duration.zero;
    });
    final r = it.resumePosition;
    await _open(r > const Duration(seconds: 10) ? r : Duration.zero);
  }

  void _loadDetails(Item it) {
    api.item(it.id).then((f) {
      if (!mounted || _item.id != it.id) return;
      setState(() => _full = f);
      final sid = f.seasonId ?? it.seasonId;
      if (f.type == 'Episode' && sid != null && sid != _episodesSeason) {
        _episodesSeason = sid;
        api.children(sid).then((eps) {
          if (mounted) setState(() => _episodes = eps);
        }).catchError((_) {});
      }
    }).catchError((_) {});
    api.segments(it.id).then((s) {
      if (mounted && _item.id == it.id) setState(() => segments = s);
    });
  }

  void _onCompleted() {
    final i = _episodes.indexWhere((e) => e.id == _item.id);
    if (i >= 0 && i + 1 < _episodes.length) {
      _showToast('Next: ${_episodes[i + 1].name}');
      _switchTo(_episodes[i + 1]);
    }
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

  Future<void> _setDelay(String prop, double v) async {
    try {
      await (player.platform as dynamic).setProperty(prop, v.toStringAsFixed(2));
    } catch (_) {}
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

  // ------------------------------------------------------------------ actions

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

  void _scheduleHide() {
    _hide?.cancel();
    if (playing && !buffering && _panel == null) {
      _hide = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => showControls = false);
      });
    }
  }

  void _toggleControls() {
    if (_panel != null) {
      setState(() => _panel = null);
      _scheduleHide();
      return;
    }
    setState(() => showControls = !showControls);
    if (showControls) _scheduleHide();
  }

  void _togglePanel(String p) {
    setState(() {
      _panel = _panel == p ? null : p;
      showControls = true;
    });
    _scheduleHide();
  }

  void _seekBy(int seconds) {
    var t = pos + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (dur > Duration.zero && t > dur) t = dur;
    player.seek(t);
    setState(() => showControls = true);
    _scheduleHide();
  }

  void _setBoost(bool on) {
    if (_boost == on) return;
    player.setRate(on ? 2.0 : _rate);
    setState(() => _boost = on);
  }

  void _setRate(double r) {
    setState(() => _rate = r);
    player.setRate(r);
  }

  void _setFill(bool f) {
    if (_fill == f) return;
    setState(() => _fill = f);
    _showToast(f ? 'Fill screen' : 'Original');
  }

  void _setSleep(int m) {
    _sleep?.cancel();
    setState(() => _sleepMin = m);
    if (m > 0) {
      _sleep = Timer(Duration(minutes: m), () {
        player.pause();
        if (mounted) {
          setState(() => _sleepMin = 0);
          _showToast('Sleep timer: paused');
        }
      });
    }
  }

  Future<void> _setFullscreen(bool v) async {
    if (!_desktop) return;
    await windowManager.setFullScreen(v);
    if (mounted) setState(() => _fullscreen = v);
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

  // ------------------------------------------------------------------ UI pieces

  String get _title => _item.type == 'Episode' ? (_item.seriesName ?? _item.name) : _item.name;

  String get _subline {
    final f = _full ?? _item;
    if (_item.type == 'Episode') {
      return [
        if (f.seasonNo != null && f.episodeNo != null) 'S${f.seasonNo}E${f.episodeNo}',
        _item.name,
      ].join('  ·  ');
    }
    return [
      if (f.year != null) '${f.year}',
      if (f.runtimeTicks != null) fmtRuntime(f.runtime),
      if (f.genres.isNotEmpty) f.genres.take(3).join(', '),
    ].join('  ·  ');
  }

  String get _videoInfo {
    final v = (_full?.streams ?? const <StreamInfo>[]).where((s) => s.type == 'Video');
    if (v.isEmpty) return '';
    final s = v.first;
    return [
      codecName(s.codec),
      resolutionLabel(s.width, s.height),
      if ((s.videoRange ?? '').isNotEmpty && s.videoRange != 'SDR') s.videoRange!,
    ].where((e) => e.isNotEmpty).join(' · ');
  }

  Widget _pillBtn(IconData icon, String tip, VoidCallback onTap, {bool active = false}) {
    return IconButton(
      tooltip: tip,
      onPressed: onTap,
      icon: Icon(icon, size: 22),
      style: IconButton.styleFrom(
        backgroundColor: active ? Colors.white24 : Colors.transparent,
        foregroundColor: Colors.white,
        minimumSize: const Size(46, 46),
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 18, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        shadows: [Shadow(color: Colors.black54, blurRadius: 8)])),
                const SizedBox(height: 4),
                Text(_subline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, color: Colors.white70)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: const Color(0xB3202228),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _pillBtn(Icons.video_library_outlined, 'Chapters', () => _togglePanel('chapters'),
                    active: _panel == 'chapters'),
                _pillBtn(Icons.closed_caption_outlined, 'Subtitles and audio',
                    () => _togglePanel('tracks'),
                    active: _panel == 'tracks'),
                _pillBtn(Icons.tune, 'Playback', () => _togglePanel('settings'),
                    active: _panel == 'settings'),
                if (_episodes.length > 1)
                  _pillBtn(Icons.playlist_play, 'Episodes', () => _togglePanel('episodes'),
                      active: _panel == 'episodes'),
                _pillBtn(Icons.aspect_ratio, 'Fill or original (Z)', () => _setFill(!_fill),
                    active: _fill),
                if (_desktop)
                  _pillBtn(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      'Fullscreen (F)', () => _setFullscreen(!_fullscreen)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          IconButton(
            tooltip: 'Close',
            onPressed: _leave,
            icon: const Icon(Icons.close),
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xB3202228),
              foregroundColor: Colors.white,
              minimumSize: const Size(52, 52),
            ),
          ),
        ],
      ),
    );
  }

  Widget _centerControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
            iconSize: 38,
            icon: const Icon(Icons.replay_10),
            onPressed: () => _seekBy(-10)),
        const SizedBox(width: 26),
        IconButton.filled(
          iconSize: 48,
          icon: Icon(playing ? Icons.pause : Icons.play_arrow_rounded),
          onPressed: player.playOrPause,
        ),
        const SizedBox(width: 26),
        IconButton(
            iconSize: 38,
            icon: const Icon(Icons.forward_10),
            onPressed: () => _seekBy(10)),
      ],
    );
  }

  Widget _bottomBar() {
    final rem = dur > pos ? dur - pos : Duration.zero;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 14),
      child: Row(
        children: [
          SizedBox(
              width: 64,
              child: Text(fmt(pos), style: const TextStyle(color: Colors.white70))),
          Expanded(
            child: SeekBar(
              position: pos,
              duration: dur,
              buffered: buffered,
              itemId: _item.id,
              trick: _full?.trickplay,
              chapterStarts: [for (final c in _full?.chapters ?? const <Chapter>[]) c.start],
              onSeek: (d) {
                player.seek(d);
                _scheduleHide();
              },
            ),
          ),
          SizedBox(
              width: 64,
              child: Text('-${fmt(rem)}',
                  textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70))),
        ],
      ),
    );
  }

  Widget? _panelWidget() {
    switch (_panel) {
      case 'chapters':
        return ChaptersPanel(
          key: const ValueKey('chapters'),
          chapters: _full?.chapters ?? const [],
          position: pos,
          trick: _full?.trickplay,
          itemId: _item.id,
          onSeek: (d) {
            player.seek(d);
            setState(() => _panel = null);
            _scheduleHide();
          },
        );
      case 'tracks':
        return TracksPanel(
          key: const ValueKey('tracks'),
          player: player,
          tracks: tracks,
          streams: _full?.streams ?? const [],
          style: settings.subStyle,
          onStyle: (s) async {
            await settings.setSubStyle(s);
            if (mounted) setState(() {});
          },
          subDelay: _subDelay,
          audioDelay: _audioDelay,
          onSubDelay: (v) {
            _subDelay = v;
            _setDelay('sub-delay', v);
          },
          onAudioDelay: (v) {
            _audioDelay = v;
            _setDelay('audio-delay', v);
          },
        );
      case 'settings':
        return SettingsPanel(
          key: const ValueKey('settings'),
          rate: _rate,
          onRate: _setRate,
          fill: _fill,
          onFill: _setFill,
          sleepMin: _sleepMin,
          onSleep: _setSleep,
          videoInfo: _videoInfo,
          decodeInfo: decode,
          diag: showDiag,
          onDiag: (v) => setState(() => showDiag = v),
        );
      case 'episodes':
        return EpisodesPanel(
          key: const ValueKey('episodes'),
          episodes: _episodes,
          currentId: _item.id,
          onPick: _switchTo,
        );
    }
    return null;
  }

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(170),
          borderRadius: BorderRadius.circular(30),
        ),
        child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      );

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
            color: Colors.black.withAlpha(166), borderRadius: BorderRadius.circular(8)),
        child: Text(lines.join('\n'),
            style: const TextStyle(
                fontSize: 11, fontFamily: 'Consolas', color: Colors.limeAccent, height: 1.3)),
      ),
    );
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final style = settings.subStyle;
    final seg = _activeSegment;
    final panel = _panelWidget();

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
          } else if (k == LogicalKeyboardKey.keyZ) {
            _setFill(!_fill);
          } else if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.f11) {
            _setFullscreen(!_fullscreen);
          } else if (k == LogicalKeyboardKey.escape) {
            if (_panel != null) {
              setState(() => _panel = null);
            } else if (_fullscreen) {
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
                fit: _fill ? BoxFit.cover : BoxFit.contain,
                subtitleViewConfiguration: SubtitleViewConfiguration(
                  style: style.textStyle(),
                  padding: EdgeInsets.fromLTRB(24, 0, 24, style.bottomPadding),
                ),
              ),
              // Gestures: tap, double tap, hold for 2x, pinch to fill or original.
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
                onLongPressStart: (_) => _setBoost(true),
                onLongPressEnd: (_) => _setBoost(false),
                onLongPressCancel: () => _setBoost(false),
                onScaleStart: (_) => _pinch = 1.0,
                onScaleUpdate: (d) {
                  if (d.scale != 1.0) _pinch = d.scale;
                },
                onScaleEnd: (_) {
                  if (_pinch > 1.12) {
                    _setFill(true);
                  } else if (_pinch < 0.9) {
                    _setFill(false);
                  }
                  _pinch = 1.0;
                },
              ),
              if (buffering) const Center(child: CircularProgressIndicator()),
              // Controls
              AnimatedOpacity(
                opacity: showControls ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: !showControls,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black87,
                                Colors.transparent,
                                Colors.transparent,
                                Colors.black87
                              ],
                              stops: [0, 0.25, 0.7, 1],
                            ),
                          ),
                        ),
                      ),
                      SafeArea(
                        child: Column(
                          children: [
                            _topBar(),
                            const Spacer(),
                            _centerControls(),
                            const Spacer(),
                            _bottomBar(),
                          ],
                        ),
                      ),
                      if (panel != null)
                        Positioned(
                          top: 88,
                          right: 28,
                          child: SafeArea(child: panel),
                        ),
                    ],
                  ),
                ),
              ),
              if (_boost)
                Align(
                  alignment: const Alignment(0, -0.7),
                  child: IgnorePointer(child: _pill('2×  Fast forward')),
                ),
              if (_toast != null)
                Align(
                  alignment: const Alignment(0, -0.55),
                  child: IgnorePointer(child: _pill(_toast!)),
                ),
              if (seg != null)
                Positioned(
                  right: 28,
                  bottom: 120,
                  child: FilledButton.icon(
                    onPressed: () => player.seek(seg.end),
                    icon: const Icon(Icons.skip_next_rounded),
                    label: Text(_segLabel(seg.type)),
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
      ),
    );
  }
}
