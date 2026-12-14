import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/legacy.dart';

import '../api/jellyfin_api.dart';
import '../display/device_controls.dart';
import '../display/display_matcher.dart';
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

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  bool get _android => Platform.isAndroid;
  bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  late final Player player = Player(
    configuration: PlayerConfiguration(
      // phones have little memory to spare
      bufferSize: (_android ? math.min(settings.bufferMb, 64) : settings.bufferMb) * 1024 * 1024,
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
  Item? _full; // full details: chapters, streams, trickplay, versions
  MediaSourceInfo? _source; // the version being played
  String? _chosenSourceId;
  List<Segment> segments = [];
  List<Item> _episodes = [];
  String? _episodesSeason;

  // Playback state. Time-like values live in notifiers, so only the widgets that show them
  // rebuild, and a video that is just playing costs no interface work at all.
  Duration pos = Duration.zero, dur = Duration.zero, buffered = Duration.zero;
  final ValueNotifier<Duration> _posN = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> _durN = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> _bufN = ValueNotifier(Duration.zero);
  final ValueNotifier<Segment?> _segN = ValueNotifier(null);
  Duration _lastPush = Duration.zero;
  DateTime _lastBufPush = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPoke = DateTime.fromMillisecondsSinceEpoch(0);

  bool playing = false, showControls = true, buffering = true;
  late bool showDiag = settings.showDiagnostics;
  int vw = 0, vh = 0;
  String decode = '', displayNote = '', lastMsg = '';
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
  Timer? _hide, _report, _sleep, _toastT, _hudT, _diagT;

  // volume / brightness swipes
  final ValueNotifier<(String, double)?> _hudN = ValueNotifier<(String, double)?>(null);
  double _vol = 1.0, _bri = 0.5;
  String? _dragKind;
  bool _userSeeked = false;
  String? _defaultHwdec;

  int get _ticks => pos.inMicroseconds * 10;

  String _clean(String s) => s.replaceAll(RegExp(r'api_key=[^&\s"]+'), 'api_key=***');

  void _note(String m) {
    final c = _clean(m);
    debugPrint('[prism] $c');
    lastMsg = c;
    if (mounted && showDiag) setState(() {});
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
    if (_android) {
      SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
    _subs.addAll([
      player.stream.position.listen(_onPos),
      player.stream.duration.listen((v) {
        dur = v;
        _durN.value = v;
      }),
      player.stream.buffer.listen((v) {
        buffered = v;
        final now = DateTime.now();
        if ((showControls || showDiag) && now.difference(_lastBufPush) > const Duration(seconds: 1)) {
          _lastBufPush = now;
          _bufN.value = v;
        }
      }),
      player.stream.playing.listen((v) {
        setState(() => playing = v);
        api.reportProgress(_item.id, _ticks, !v);
        _scheduleHide();
      }),
      player.stream.buffering.listen((v) => setState(() => buffering = v)),
      player.stream.tracks.listen((v) => setState(() => tracks = v)),
      player.stream.width.listen((v) {
        vw = v ?? 0;
        if (showDiag && mounted) setState(() {});
      }),
      player.stream.height.listen((v) {
        vh = v ?? 0;
        if (showDiag && mounted) setState(() {});
      }),
      player.stream.completed.listen((c) {
        if (c) _onCompleted();
      }),
      player.stream.error.listen((e) => _note('ERROR: $e')),
      player.stream.log.listen((l) => _note('${l.level} ${l.prefix}: ${l.text.trim()}')),
    ]);
    _report = Timer.periodic(const Duration(seconds: 10),
        (_) => api.reportProgress(_item.id, _ticks, !playing));
    _diagT = Timer.periodic(const Duration(seconds: 3), (_) {
      if (showDiag && playing) _probe();
    });
    WidgetsBinding.instance.addObserver(this);
    if (_android) {
      deviceControls.volume().then((v) => _vol = v);
      deviceControls.brightness().then((v) => _bri = v);
    }
    _open(widget.start);
  }

  /// Leaving the app (home button, another app): save the place and pause, so "Resume" is right.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      api.reportProgress(_item.id, _ticks, true);
      if (playing) player.pause();
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _report?.cancel();
    _sleep?.cancel();
    _toastT?.cancel();
    _hudT?.cancel();
    _diagT?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    deviceControls.resetBrightness();
    for (final s in _subs) {
      s.cancel();
    }
    api.reportStop(_item.id, _ticks);
    if (_fullscreen) windowManager.setFullScreen(false);
    displayMatcher.restore();
    player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (_android) SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  /// Time moved. Only tell the interface when it can actually show it.
  void _onPos(Duration v) {
    pos = v;
    final seg = _segmentAt(v);
    if (seg != _segN.value) _segN.value = seg;
    if ((showControls || showDiag) && (v - _lastPush).abs() >= const Duration(milliseconds: 250)) {
      _lastPush = v;
      _posN.value = v;
    }
  }

  void _syncNotifiers() {
    _lastPush = pos;
    _posN.value = pos;
    _bufN.value = buffered;
  }

  Segment? _segmentAt(Duration v) {
    if (!settings.skipButtons) return null;
    for (final s in segments) {
      if (s.type != 'Intro' && s.type != 'Recap' && s.type != 'Outro') continue;
      if (v >= s.start && v < s.end - const Duration(seconds: 1)) return s;
    }
    return null;
  }

  // ------------------------------------------------------------------ opening media

  /// Which version of the file to play. Phones take the smallest one that still fills the screen,
  /// so a 1080p phone never has to decode 4K when a 1080p copy exists. No transcoding involved.
  MediaSourceInfo? _chooseSource(Item f) {
    final s = f.sources;
    if (s.isEmpty) return null;
    if (s.length == 1) return s.first;
    if (_chosenSourceId != null) {
      for (final x in s) {
        if (x.id == _chosenSourceId) return x;
      }
    }
    MediaSourceInfo best() {
      final l = [...s]..sort((a, b) {
          final c = (b.width ?? 0).compareTo(a.width ?? 0);
          return c != 0 ? c : (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
        });
      return l.first;
    }

    if (settings.versionPref == 'best' || !_android) return best();
    final size = View.of(context).physicalSize;
    final targetW = math.min(math.max(size.width, size.height), 1920.0);
    final fits = s.where((x) => (x.width ?? 0) >= targetW * 0.9).toList()
      ..sort((a, b) {
        final c = (a.width ?? 0).compareTo(b.width ?? 0);
        return c != 0 ? c : (a.bitrate ?? 0).compareTo(b.bitrate ?? 0);
      });
    return fits.isNotEmpty ? fits.first : best();
  }

  Future<void> _open(Duration start) async {
    final it = _item;
    _note('opening ${it.name}');

    // 1. Full details first: streams, chapters, seek thumbnails, versions.
    Item? full = _full?.id == it.id ? _full : null;
    if (full == null) {
      try {
        full = await api.item(it.id).timeout(const Duration(seconds: 6));
      } catch (_) {}
      if (!mounted || _item.id != it.id) return;
      if (full != null) setState(() => _full = full);
    }
    final f = full ?? it;
    _loadExtras(f, it);
    final src = _chooseSource(f);
    _source = src;

    // 2. Switch the screen to the video's frame rate.
    final video = f.streams.where((s) => s.type == 'Video');
    final fps = src?.fps ?? (video.isEmpty ? null : video.first.fps);
    if (settings.matchRefresh && fps != null) {
      final note = await displayMatcher.match(fps);
      if (mounted && note.isNotEmpty) {
        setState(() => displayNote = note);
        _note(note);
      }
    }
    if (!mounted || _item.id != it.id) return;

    // 3. Decoder options, 4. open paused, jump to where you left off, then play.
    // (Doing the jump ourselves works on phones that ignore the player's own "start" option.)
    await _applySettings(f);
    _userSeeked = false;
    try {
      await player.open(
        Media(
          api.streamUrl(it.id, sourceId: (src != null && src.id != it.id) ? src.id : null),
          httpHeaders: {'User-Agent': 'PR1ME/0.7'},
        ),
        play: false,
      );
      if (start > Duration.zero) {
        await _waitForDuration();
        await player.seek(start);
      }
      await player.play();
    } catch (e) {
      _note('open failed: $e');
      return;
    }
    if (_rate != 1.0) player.setRate(_rate);
    if (start > const Duration(seconds: 10)) _resumeGuard(start);
    api.reportStart(it.id, start.inMicroseconds * 10);
    Future.delayed(const Duration(seconds: 3), _probe);
    _scheduleHide();
  }

  Future<void> _switchTo(Item it) async {
    api.reportStop(_item.id, _ticks);
    setState(() {
      _item = it;
      _full = null;
      _source = null;
      _chosenSourceId = null;
      segments = [];
      _segN.value = null;
      _panel = null;
      pos = Duration.zero;
      dur = Duration.zero;
      buffered = Duration.zero;
      _posN.value = Duration.zero;
      _durN.value = Duration.zero;
      _bufN.value = Duration.zero;
    });
    final r = it.resumePosition;
    await _open(r > const Duration(seconds: 10) ? r : Duration.zero);
  }

  Future<void> _switchSource(String id) async {
    if (_source?.id == id) return;
    final resume = pos;
    _chosenSourceId = id;
    setState(() => _panel = null);
    await _open(resume);
  }

  void _loadExtras(Item f, Item it) {
    final sid = f.seasonId ?? it.seasonId;
    if (f.type == 'Episode' && sid != null && sid != _episodesSeason) {
      _episodesSeason = sid;
      api.children(sid).then((eps) {
        if (mounted) setState(() => _episodes = eps);
      }).catchError((_) {});
    }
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

  Future<void> _prop(dynamic p, String k, String v) async {
    try {
      await p.setProperty(k, v);
    } catch (_) {}
  }

  Future<void> _waitForDuration() async {
    if (player.state.duration > Duration.zero) return;
    try {
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// A moment after starting, if a phone still sits near the beginning, jump again.
  void _resumeGuard(Duration want) {
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (!mounted || _userSeeked) return;
      if (pos < want - const Duration(seconds: 15)) player.seek(want);
    });
  }

  /// Which Android video decoder to ask for, or null to leave the player's own choice alone.
  String? _androidHwdec(Item f) {
    if (!settings.hardwareDecoding) return 'no';
    switch (settings.androidDecoder) {
      case 'direct':
        return 'mediacodec';
      case 'copy':
        return 'mediacodec-copy';
      case 'software':
        return 'no';
    }
    // Automatic: 10-bit video at 1080p or less shows garbled frames on some phones through the
    // direct path, so those use the compatible one. Everything else keeps the player's default.
    final v = f.streams.where((s) => s.type == 'Video');
    if (v.isNotEmpty) {
      final s = v.first;
      if ((s.bitDepth ?? 8) > 8 && (s.width ?? 0) <= 2000) return 'mediacodec-copy';
    }
    return null;
  }

  /// Decoder and language options handed to mpv before the file opens.
  Future<void> _applySettings(Item f) async {
    final p = player.platform as dynamic;
    if (_android) {
      if (_defaultHwdec == null) {
        try {
          _defaultHwdec = '${await p.getProperty('hwdec')}';
        } catch (_) {}
      }
      final hw = _androidHwdec(f) ?? _defaultHwdec;
      if (hw != null && hw.isNotEmpty) await _prop(p, 'hwdec', hw);
    }
    if (settings.audioLang.isNotEmpty) await _prop(p, 'alang', settings.audioLang);
    if (settings.subLang == 'off') {
      await _prop(p, 'sid', 'no');
    } else if (settings.subLang.isNotEmpty) {
      await _prop(p, 'slang', settings.subLang);
    }
  }

  Future<void> _setDelay(String prop, double v) => _prop(player.platform as dynamic, prop, v.toStringAsFixed(2));

  /// Ask mpv which decoder and codecs are really in use.
  Future<void> _probe() async {
    try {
      final p = player.platform as dynamic;
      final hw = await p.getProperty('hwdec-current');
      final vf = await p.getProperty('video-format');
      final ac = await p.getProperty('audio-codec-name');
      final fps = await p.getProperty('container-fps');
      final dropVo = await p.getProperty('frame-drop-count');
      final dropDec = await p.getProperty('decoder-frame-drop-count');
      if (mounted) {
        setState(() => decode =
            'hwdec=$hw  video=$vf  audio=$ac  fps=$fps  dropped=$dropVo/$dropDec');
      }
      debugPrint('[prism] decode: hwdec=$hw video=$vf audio=$ac fps=$fps dropped=$dropVo/$dropDec');
    } catch (_) {}
  }

  // ------------------------------------------------------------------ actions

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

  /// The mouse moved: show the controls and keep them up while it keeps moving.
  void _poke() {
    final now = DateTime.now();
    if (now.difference(_lastPoke) < const Duration(milliseconds: 120)) return;
    _lastPoke = now;
    if (!showControls) {
      _syncNotifiers();
      setState(() => showControls = true);
    }
    _scheduleHide();
  }

  void _toggleControls() {
    if (_panel != null) {
      setState(() => _panel = null);
      _scheduleHide();
      return;
    }
    if (!showControls) _syncNotifiers();
    setState(() => showControls = !showControls);
    if (showControls) _scheduleHide();
  }

  void _togglePanel(String p) {
    if (!showControls) _syncNotifiers();
    setState(() {
      _panel = _panel == p ? null : p;
      showControls = true;
    });
    _scheduleHide();
  }

  void _seekBy(int seconds) {
    _userSeeked = true;
    var t = pos + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (dur > Duration.zero && t > dur) t = dur;
    player.seek(t);
    _syncNotifiers();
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

  /// Leaves fullscreen and restores the screen's refresh rate first, then goes back.
  Future<void> _leave() async {
    if (_fullscreen) {
      await windowManager.setFullScreen(false);
      _fullscreen = false;
      await Future.delayed(const Duration(milliseconds: 250));
    }
    await deviceControls.resetBrightness();
    await displayMatcher.restore();
    if (mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------------ volume and brightness

  void _showHud(String kind, double value) {
    _hudN.value = (kind, value);
    _hudT?.cancel();
    _hudT = Timer(const Duration(milliseconds: 900), () => _hudN.value = null);
  }

  void _setVolumeLevel(double v) {
    _vol = v;
    if (_android) {
      deviceControls.setVolume(v);
    } else {
      player.setVolume(v * 100);
    }
    _showHud('volume', v);
  }

  void _dragStart(DragStartDetails d, double width) {
    final left = d.localPosition.dx < width / 2;
    // left side = brightness (phones only), right side = volume
    _dragKind = left ? (_android ? 'brightness' : null) : 'volume';
  }

  void _dragUpdate(DragUpdateDetails d, double height) {
    final kind = _dragKind;
    if (kind == null) return;
    final delta = -d.delta.dy / (height * 0.6);
    if (kind == 'volume') {
      _setVolumeLevel((_vol + delta).clamp(0.0, 1.0).toDouble());
    } else {
      _bri = (_bri + delta).clamp(0.02, 1.0).toDouble();
      deviceControls.setBrightness(_bri);
      _showHud('brightness', _bri);
    }
  }

  /// PC: the mouse wheel changes the volume.
  void _wheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || _panel != null || _android) return;
    _setVolumeLevel((_vol - e.scrollDelta.dy / 1200).clamp(0.0, 1.0).toDouble());
  }

  Widget _hudWidget() {
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder<(String, double)?>(
          valueListenable: _hudN,
          builder: (context, h, _) {
            if (h == null) return const SizedBox.shrink();
            final volume = h.$1 == 'volume';
            final v = h.$2.clamp(0.0, 1.0).toDouble();
            final icon = volume
                ? (v <= 0.001 ? Icons.volume_off : (v < 0.5 ? Icons.volume_down : Icons.volume_up))
                : (v < 0.34
                    ? Icons.brightness_low
                    : (v < 0.67 ? Icons.brightness_medium : Icons.brightness_high));
            return Align(
              alignment: volume ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 36),
                child: Container(
                  width: 64,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(166),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 26),
                      const SizedBox(height: 10),
                      Container(
                        width: 6,
                        height: 120,
                        clipBehavior: Clip.antiAlias,
                        alignment: Alignment.bottomCenter,
                        decoration: BoxDecoration(
                            color: Colors.white24, borderRadius: BorderRadius.circular(3)),
                        child: FractionallySizedBox(
                          heightFactor: v,
                          widthFactor: 1,
                          child: const ColoredBox(color: Colors.white),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text('${(v * 100).round()}%', style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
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
      if (s.fps != null) '${s.fps!.toStringAsFixed(s.fps! % 1 == 0 ? 0 : 3)} fps',
      if ((s.bitDepth ?? 0) > 8) '${s.bitDepth}-bit',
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 14),
      child: AnimatedBuilder(
        animation: Listenable.merge([_posN, _durN, _bufN]),
        builder: (context, _) {
          final p = _posN.value, d = _durN.value;
          final rem = d > p ? d - p : Duration.zero;
          return Row(
            children: [
              SizedBox(
                  width: 64,
                  child: Text(fmt(p), style: const TextStyle(color: Colors.white70))),
              Expanded(
                child: SeekBar(
                  position: p,
                  duration: d,
                  buffered: _bufN.value,
                  itemId: _item.id,
                  trick: _full?.trickplay,
                  chapterStarts: [for (final c in _full?.chapters ?? const <Chapter>[]) c.start],
                  onSeek: (t) {
                    _userSeeked = true;
                    player.seek(t);
                    _posN.value = t;
                    _scheduleHide();
                  },
                ),
              ),
              SizedBox(
                  width: 64,
                  child: Text('-${fmt(rem)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(color: Colors.white70))),
            ],
          );
        },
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
            _userSeeked = true;
            player.seek(d);
            _syncNotifiers();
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
          displayInfo: displayNote,
          sources: _full?.sources ?? const [],
          sourceId: _source?.id,
          onSource: _switchSource,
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
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([_posN, _durN, _bufN]),
        builder: (context, _) {
          final ahead = (buffered - pos).inSeconds.clamp(0, 99999);
          final state = buffering ? 'BUFFERING' : (playing ? 'playing' : 'paused');
          final lines = [
            'state: $state',
            'time: ${fmt(_posN.value)} / ${fmt(_durN.value)}',
            'buffered ahead: ${ahead}s',
            'video: ${vw}x$vh',
            if (decode.isNotEmpty) decode,
            if (displayNote.isNotEmpty) displayNote,
            if (lastMsg.isNotEmpty) lastMsg,
          ];
          return Container(
            constraints: const BoxConstraints(maxWidth: 440),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: Colors.black.withAlpha(166), borderRadius: BorderRadius.circular(8)),
            child: Text(lines.join('\n'),
                style: const TextStyle(
                    fontSize: 11, fontFamily: 'Consolas', color: Colors.limeAccent, height: 1.3)),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final style = settings.subStyle;
    final panel = _panelWidget();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent) {
              if (event.logicalKey == LogicalKeyboardKey.space) {
                player.playOrPause();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                _seekBy(-10);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                _seekBy(10);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.keyZ) {
                _setFill(!_fill);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.keyF && _desktop) {
                _setFullscreen(!_fullscreen);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.keyD) {
                setState(() => showDiag = !showDiag);
                if (showDiag) _probe();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.escape) {
                if (_panel != null) {
                  setState(() => _panel = null);
                  return KeyEventResult.handled;
                }
                if (_fullscreen) {
                  _setFullscreen(false);
                  return KeyEventResult.handled;
                }
              }
            }
            return KeyEventResult.ignored;
          },
          child: MouseRegion(
            onHover: (_) {
              if (_desktop) _poke();
            },
            child: Listener(
              onPointerSignal: _wheel,
              child: GestureDetector(
                onTap: _toggleControls,
                onDoubleTapDown: (d) => _tapX = d.localPosition.dx,
                onDoubleTap: () {
                  if (_tapX < width * 0.35) {
                    _seekBy(-10);
                  } else if (_tapX > width * 0.65) {
                    _seekBy(10);
                  } else if (_desktop) {
                    _setFullscreen(!_fullscreen);
                  }
                },
                onScaleStart: (d) {
                  _pinch = 1.0;
                  if (d.pointerCount == 1) {
                    _dragStart(DragStartDetails(localPosition: d.localFocalPoint), width);
                  }
                },
                onScaleUpdate: (d) {
                  if (d.pointerCount >= 2) {
                    _pinch = d.scale;
                  } else if (_dragKind != null) {
                    _dragUpdate(
                      DragUpdateDetails(
                        globalPosition: d.focalPoint,
                        localPosition: d.localFocalPoint,
                        delta: d.focalPointDelta,
                      ),
                      MediaQuery.of(context).size.height,
                    );
                  }
                },
                onScaleEnd: (_) {
                  if (_pinch > 1.15) {
                    _setFill(true);
                  } else if (_pinch < 0.85) {
                    _setFill(false);
                  }
                  _pinch = 1.0;
                  _dragKind = null;
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: Video(
                        controller: controller,
                        fit: _fill ? BoxFit.cover : BoxFit.contain,
                        subtitleViewConfiguration: SubtitleViewConfiguration(
                          visible: true,
                          style: style.textStyle(),
                          padding: EdgeInsets.fromLTRB(24, 24, 24, style.bottomPadding),
                        ),
                      ),
                    ),
                    if (buffering)
                      const Center(
                        child: CircularProgressIndicator(),
                      ),
                    _hudWidget(),
                    if (_toast != null)
                      Center(
                        child: IgnorePointer(child: _pill(_toast!)),
                      ),
                    if (showControls)
                      Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.black54, Colors.transparent, Colors.black87],
                            stops: [0.0, 0.35, 1.0],
                          ),
                        ),
                        child: SafeArea(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _topBar(),
                              _centerControls(),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ValueListenableBuilder<Segment?>(
                                    valueListenable: _segN,
                                    builder: (context, seg, _) {
                                      if (seg == null) return const SizedBox.shrink();
                                      return Padding(
                                        padding: const EdgeInsets.only(bottom: 10),
                                        child: FilledButton.tonal(
                                          onPressed: () {
                                            _userSeeked = true;
                                            player.seek(seg.end);
                                            _syncNotifiers();
                                          },
                                          child: Text(_segLabel(seg.type)),
                                        ),
                                      );
                                    },
                                  ),
                                  _bottomBar(),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (panel != null)
                      Align(
                        alignment: Alignment.centerRight,
                        child: SafeArea(child: panel),
                      ),
                    if (showDiag)
                      Positioned(
                        top: 84,
                        left: 28,
                        child: _diagBox(),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}