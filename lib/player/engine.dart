import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flutter/services.dart';

import '../subtitles/sub_style.dart';

/// What the player screen needs from a video engine, whichever one is behind it.
///
/// - [MpvEngine] is mpv (through media_kit). Used on Windows and for files the phone's own
///   decoders can't handle.
/// - [ExoEngine] is Android's ExoPlayer (Media3) drawing onto a real SurfaceView, the same
///   engine YouTube and Netflix use. It decodes in hardware with no copying, and
///   the system tone-maps HDR to the screen correctly.
abstract class PlayEngine {
  String get kind; // 'mpv' | 'exo'

  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<Duration> get buffer;
  Stream<bool> get playing;
  Stream<bool> get buffering;
  Stream<bool> get completed;
  Stream<Tracks> get tracks;
  Stream<int?> get width;
  Stream<int?> get height;
  Stream<String> get error;
  Stream<String> get log;

  Duration get durationNow;
  String get audioId;
  String get subtitleId;

  /// mpv's native handle (for properties), or null when this is not mpv.
  dynamic get mpv;

  /// Loads the file paused, at [start] when the engine can ([opensAtStart]), otherwise at 0.
  /// [bitrate] (bits per second) sizes how much already played video is kept for skipping back.
  Future<void> open(String url,
      {Map<String, String> headers = const {}, Duration start = Duration.zero, int? bitrate});
  bool get opensAtStart;
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  /// [fast] may land up to 2 seconds off when that saves decoding up to the exact frame.
  Future<void> seek(Duration to, {bool fast = false});
  Future<void> setRate(double rate);
  Future<void> setVolume(double percent);
  Future<void> setAudioTrack(AudioTrack t);
  Future<void> setSubtitleTrack(SubtitleTrack t);
  Future<void> dispose();

  /// [lift] raises the subtitles, so they sit above the seek bar while the controls show.
  Widget buildVideo(BuildContext context, {required BoxFit fit, required SubStyle style, double lift = 0});
}

/// Text subtitles that the app downloads and draws itself: all of ExoPlayer's, and for mpv those in
/// a file next to the video.
mixin CueSubtitles implements PlayEngine {
  final ValueNotifier<String> _cueText = ValueNotifier('');
  List<Cue>? _cues;
  Duration _subDelay = Duration.zero;
  Duration _lastPos = Duration.zero;

  /// Fills a subtitle (its place in [subtitleChoices]), or clears it when null. Set by the player
  /// screen, which knows where to download from.
  Future<void> Function(int? ord)? subtitleLoader;

  void setCues(List<Cue>? cues) {
    _cues = cues;
    _refreshCue();
  }

  void setSubtitleDelay(double seconds) {
    _subDelay = Duration(milliseconds: (seconds * 1000).round());
    _refreshCue();
  }

  void _refreshCue() {
    final cues = _cues;
    _cueText.value = (cues == null || cues.isEmpty) ? '' : cueAt(cues, _lastPos, _subDelay);
  }

  Widget _cueOverlay(SubStyle style, double lift) => ValueListenableBuilder<String>(
        valueListenable: _cueText,
        builder: (context, text, _) => subtitleOverlay(text, style, lift),
      );
}

// ---------------------------------------------------------------------------- mpv

class MpvEngine with CueSubtitles {
  MpvEngine({required int bufferBytes, required bool hardware}) {
    player = Player(
      configuration: PlayerConfiguration(bufferSize: bufferBytes, logLevel: MPVLogLevel.warn),
    );
    controller = VideoController(
      player,
      configuration: VideoControllerConfiguration(enableHardwareAcceleration: hardware),
    );
    if (Platform.isWindows || Platform.isIOS) {
      _capSub = player.stream.videoParams.listen(_capToScreen);
    }
    _posSub = player.stream.position.listen((p) {
      _lastPos = p;
      if (_cues != null) _refreshCue();
    });
  }

  late final Player player;
  late final VideoController controller;
  StreamSubscription<VideoParams>? _capSub;
  StreamSubscription<Duration>? _posSub;
  String? _fileSub; // a subtitle from a file next to the video, see [fileSubId]

  /// How such a subtitle is told apart from mpv's own numbers: its place in [subtitleChoices].
  static String fileSubId(int ord) => 'file$ord';
  static int? fileSubOrd(String id) => id.startsWith('file') ? int.tryParse(id.substring(4)) : null;

  /// media_kit renders into a texture as big as the video, so a 4K film on a 768p laptop has
  /// mpv tone-map and draw 8 million pixels a frame only for the screen to shrink them again.
  /// Weak laptop GPUs drop frames doing that. Render at most at the monitor's size instead.
  Future<void> _capToScreen(VideoParams v) async {
    final w = v.dw ?? 0, h = v.dh ?? 0;
    final screen = WidgetsBinding.instance.platformDispatcher.displays.firstOrNull?.size;
    if (w <= 0 || h <= 0 || screen == null) return;
    final s = math.min(1.0, math.min(screen.width / w, screen.height / h));
    if (s >= 1) return;
    // shortcut: media_kit's own listener resets the size to the video's on the same event and
    // its setSize() skips "unchanged" sizes, so set it after that, straight on its channel.
    await Future.delayed(const Duration(milliseconds: 400));
    try {
      await const MethodChannel('com.alexmercerind/media_kit_video').invokeMethod(
        'VideoOutputManager.SetSize',
        {
          'handle': (await player.handle).toString(),
          'width': (w * s).round().toString(),
          'height': (h * s).round().toString(),
        },
      );
    } catch (_) {}
  }

  @override
  String get kind => 'mpv';
  @override
  Stream<Duration> get position => player.stream.position;
  @override
  Stream<Duration> get duration => player.stream.duration;
  @override
  Stream<Duration> get buffer => player.stream.buffer;
  @override
  Stream<bool> get playing => player.stream.playing;
  @override
  Stream<bool> get buffering => player.stream.buffering;
  @override
  Stream<bool> get completed => player.stream.completed;
  @override
  Stream<Tracks> get tracks => player.stream.tracks;
  @override
  Stream<int?> get width => player.stream.width;
  @override
  Stream<int?> get height => player.stream.height;
  @override
  Stream<String> get error => player.stream.error;
  @override
  Stream<String> get log =>
      player.stream.log.map((l) => '${l.level} ${l.prefix}: ${l.text.trim()}');

  @override
  Duration get durationNow => player.state.duration;
  @override
  String get audioId => player.state.track.audio.id;
  @override
  String get subtitleId => _fileSub ?? player.state.track.subtitle.id;
  @override
  dynamic get mpv => player.platform;

  @override
  bool get opensAtStart => false; // phones exist that ignore mpv's start option
  @override
  Future<void> open(String url,
          {Map<String, String> headers = const {}, Duration start = Duration.zero, int? bitrate}) {
    _fileSub = null;
    setCues(null);
    return player.open(Media(url, httpHeaders: headers), play: false);
  }
  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> playOrPause() => player.playOrPause();
  @override
  Future<void> seek(Duration to, {bool fast = false}) => player.seek(to);
  @override
  Future<void> setRate(double rate) => player.setRate(rate);
  @override
  Future<void> setVolume(double percent) => player.setVolume(percent);
  @override
  Future<void> setAudioTrack(AudioTrack t) => player.setAudioTrack(t);
  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) async {
    final ord = fileSubOrd(t.id);
    _fileSub = ord == null ? null : t.id;
    setCues(null);
    await player.setSubtitleTrack(ord == null ? t : SubtitleTrack.no());
    if (ord != null) await subtitleLoader?.call(ord);
  }
  @override
  Future<void> dispose() {
    _capSub?.cancel();
    _posSub?.cancel();
    return player.dispose();
  }

  @override
  Widget buildVideo(BuildContext context, {required BoxFit fit, required SubStyle style, double lift = 0}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Video(
          controller: controller,
          // our own controls only: media_kit would otherwise draw a second interface underneath
          controls: NoVideoControls,
          fit: fit,
          // media_kit's subtitle view keeps the padding it was built with (position changes never
          // reached it) and shrinks text by sqrt(area / 1920x1080): we draw the text ourselves
          subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
        ),
        StreamBuilder<List<String>>(
          stream: player.stream.subtitle,
          initialData: player.state.subtitle,
          builder: (context, snap) => subtitleOverlay(
              [for (final l in snap.data ?? const <String>[]) if (l.trim().isNotEmpty) l.trim()].join('\n'),
              style,
              lift),
        ),
        _cueOverlay(style, lift),
        if (Platform.isWindows)
          StreamBuilder<bool>(
            stream: player.stream.playing,
            initialData: player.state.playing,
            builder: (context, snap) => snap.data == true ? const _SteadyFrames() : const SizedBox.shrink(),
          ),
      ],
    );
  }
}

/// Windows: redraws the app at every screen refresh while a video plays. media_kit hands each
/// picture over with a copy the graphics card may not have finished when Flutter draws, and Flutter
/// then draws nothing until the next picture: about ten a half minute were never seen. The next
/// refresh now picks them up. Costs about 0.2 ms a refresh, as nothing is rebuilt.
class _SteadyFrames extends StatefulWidget {
  const _SteadyFrames();
  @override
  State<_SteadyFrames> createState() => _SteadyFramesState();
}

class _SteadyFramesState extends State<_SteadyFrames> with SingleTickerProviderStateMixin {
  late final _ticker = createTicker((_) {});

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

// ---------------------------------------------------------------------------- subtitles for ExoPlayer

/// Text subtitles over the video, for both engines: sized from the screen height and placed
/// [SubStyle.lift] of it above the bottom, plus [lift] while the controls show.
Widget subtitleOverlay(String text, SubStyle style, double lift) {
  if (text.isEmpty) return const SizedBox.shrink();
  return IgnorePointer(
    child: LayoutBuilder(
      builder: (context, screen) => Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 24, 24, style.bottomFor(screen.maxHeight) + lift),
          child: Text(text,
              textAlign: TextAlign.center,
              // the subtitle size setting decides, not the app-wide text scale
              textScaler: TextScaler.noScaling,
              style: style.textStyleFor(screen.maxHeight)),
        ),
      ),
    ),
  );
}

class Cue {
  final Duration start, end;
  final String text;
  const Cue(this.start, this.end, this.text);
}

Duration _srtTime(String s) {
  final m = RegExp(r'(\d+):(\d{2}):(\d{2})[,.](\d{1,3})').firstMatch(s);
  if (m == null) return Duration.zero;
  var ms = m.group(4)!;
  while (ms.length < 3) {
    ms = '${ms}0';
  }
  return Duration(
    hours: int.parse(m.group(1)!),
    minutes: int.parse(m.group(2)!),
    seconds: int.parse(m.group(3)!),
    milliseconds: int.parse(ms),
  );
}

/// SubRip (.srt) and WebVTT text into cues. Styling tags and positions are dropped.
List<Cue> parseSubtitles(String raw) {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll('\uFEFF', '');
  final cues = <Cue>[];
  for (final block in text.split(RegExp(r'\n\s*\n'))) {
    final lines = block.split('\n').where((l) => l.trim().isNotEmpty).toList();
    final ti = lines.indexWhere((l) => l.contains('-->'));
    if (ti < 0) continue;
    final parts = lines[ti].split('-->');
    if (parts.length < 2) continue;
    final start = _srtTime(parts[0]);
    final end = _srtTime(parts[1]);
    final body = lines
        .skip(ti + 1)
        .join('\n')
        .replaceAll(RegExp(r'\{\\[^}]*\}'), '') // {\an8} style codes
        .replaceAll(RegExp(r'<[^>]+>'), '') // <i>, <b>, <font ...>
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll(r'\N', '\n')
        .trim();
    if (body.isEmpty || end <= start) continue;
    cues.add(Cue(start, end, body));
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

// the last few, so switching back to a language is instant
final _cueCache = <String, List<Cue>>{};

Future<List<Cue>> fetchSubtitleCues(String url) async {
  final hit = _cueCache[url];
  if (hit != null) return hit;
  final r = await http.get(Uri.parse(url));
  if (r.statusCode >= 300) throw Exception('subtitle download failed (${r.statusCode})');
  final cues = parseSubtitles(utf8.decode(r.bodyBytes, allowMalformed: true));
  if (_cueCache.length >= 6) _cueCache.remove(_cueCache.keys.first);
  return _cueCache[url] = cues;
}

/// The text to show at [t] (after applying [delay]), or '' for none.
String cueAt(List<Cue> cues, Duration t, Duration delay) {
  final at = t - delay;
  // binary search for the last cue starting at or before [at]
  var lo = 0, hi = cues.length - 1, found = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (cues[mid].start <= at) {
      found = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  // overlapping cues are rare; look back a few to be safe
  final lines = <String>[];
  for (var i = found; i >= 0 && i > found - 4; i--) {
    if (cues[i].end > at) lines.insert(0, cues[i].text);
  }
  return lines.join('\n');
}

// ---------------------------------------------------------------------------- ExoPlayer

/// Android's ExoPlayer (Media3), run natively by MainActivity/NativePlayer.kt. The video is a
/// SurfaceView *behind* the Flutter UI, the way a native player app works: this widget only
/// leaves a transparent hole for it and draws the subtitles. Unsupported sound formats (EAC3,
/// AC3, DTS, TrueHD) are decoded by the FFmpeg audio extension, so the video stays in hardware.
class ExoEngine with CueSubtitles {
  ExoEngine() {
    _sub = _events.receiveBroadcastStream().listen(_onEvent, onError: (e) => _error.add('$e'));
  }

  static const _ch = MethodChannel('prism/exo');

  /// Video MIME types the phone decodes in hardware, asked once.
  static Future<Set<String>> hardwareVideo() async {
    try {
      return ((await _ch.invokeMethod<List>('hardwareVideo')) ?? const []).cast<String>().toSet();
    } catch (_) {
      return const {};
    }
  }
  static const _events = EventChannel('prism/exo/events');

  StreamSubscription? _sub;
  bool _disposed = false;

  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _buffer = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _tracks = StreamController<Tracks>.broadcast();
  final _width = StreamController<int?>.broadcast();
  final _height = StreamController<int?>.broadcast();
  final _error = StreamController<String>.broadcast();
  final _log = StreamController<String>.broadcast();

  // last values sent, so listeners only hear about changes
  bool _lastPlaying = false, _lastBuffering = false, _lastCompleted = false, _ready = false;
  Duration _lastDuration = Duration.zero, _lastBuffer = Duration.zero;

  /// Black until the first frame is on screen, then a transparent hole over the video.
  final ValueNotifier<bool> _shown = ValueNotifier(false);
  bool? _cover;
  Completer<void>? _opening; // done when the file is probed and its tracks are known

  String _audioSel = '0';
  String _subSel = 'no';

  /// For the diagnostics: decoders in use and frames the renderer had to drop.
  String videoDecoder = '', audioDecoder = '';
  int dropped = 0;
  int _w = 0, _h = 0;

  @override
  String get kind => 'exo';
  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<Duration> get buffer => _buffer.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<Tracks> get tracks => _tracks.stream;
  @override
  Stream<int?> get width => _width.stream;
  @override
  Stream<int?> get height => _height.stream;
  @override
  Stream<String> get error => _error.stream;
  @override
  Stream<String> get log => _log.stream;

  @override
  Duration get durationNow => _lastDuration;
  @override
  String get audioId => _audioSel;
  @override
  String get subtitleId => _subSel;
  @override
  dynamic get mpv => null;

  String get stats =>
      'video=${_w}x$_h decoder=${videoDecoder.isEmpty ? '?' : videoDecoder} '
      'audio=${audioDecoder.isEmpty ? '?' : audioDecoder} dropped=$dropped';

  void note(String m) {
    if (!_disposed) _log.add(m);
  }

  Duration _ms(Object? v) => Duration(milliseconds: (v as num?)?.toInt() ?? 0);

  void _onEvent(dynamic raw) {
    if (_disposed || raw is! Map) return;
    switch (raw['t']) {
      case 'pos':
        _lastPos = _ms(raw['pos']);
        _position.add(_lastPos);
        _refreshCue();
        final buf = _ms(raw['buf']);
        if (buf != _lastBuffer) _buffer.add(_lastBuffer = buf);
        _setDuration(_ms(raw['dur']));
        dropped = (raw['dropped'] as num?)?.toInt() ?? dropped;
      case 'state':
        final p = raw['playing'] == true, b = raw['buffering'] == true, c = raw['completed'] == true;
        _ready = raw['ready'] == true || _ready;
        if (_ready && !(_opening?.isCompleted ?? true)) _opening!.complete();
        if (p != _lastPlaying) _playing.add(_lastPlaying = p);
        if (b != _lastBuffering) _buffering.add(_lastBuffering = b);
        if (c != _lastCompleted) _completed.add(_lastCompleted = c);
        _setDuration(_ms(raw['dur']));
      case 'size':
        _w = (raw['w'] as num).toInt();
        _h = (raw['h'] as num).toInt();
        _width.add(_w);
        _height.add(_h);
      case 'firstFrame':
        _shown.value = true;
      case 'decoder':
        videoDecoder = '${raw['video'] ?? ''}';
        audioDecoder = '${raw['audio'] ?? ''}';
        note('decoders: video=$videoDecoder audio=$audioDecoder');
      case 'error':
        final o = _opening;
        if (o != null && !o.isCompleted) {
          o.completeError(Exception('${raw['msg']}')); // open() throws: the screen falls back to mpv
        } else {
          _error.add('${raw['msg']}');
        }
    }
  }

  void _setDuration(Duration d) {
    if (d > Duration.zero && d != _lastDuration) _duration.add(_lastDuration = d);
  }

  /// Tells the track menu what the file contains (names come from the server's stream list).
  void provideTracks({required List<AudioTrack> audio, required List<SubtitleTrack> subtitles}) {
    if (_disposed) return;
    _tracks.add(Tracks(
      audio: [AudioTrack.auto(), AudioTrack.no(), ...audio],
      subtitle: [SubtitleTrack.auto(), SubtitleTrack.no(), ...subtitles],
    ));
  }

  @override
  bool get opensAtStart => true;
  @override
  Future<void> open(String url,
      {Map<String, String> headers = const {}, Duration start = Duration.zero, int? bitrate}) async {
    _lastPlaying = _lastBuffering = _lastCompleted = _ready = false;
    _lastDuration = _lastBuffer = _lastPos = Duration.zero;
    _cues = null;
    _cueText.value = '';
    _shown.value = false;
    _subSel = 'no';
    _audioSel = '0';
    dropped = 0;
    _cover = null;
    final o = _opening = Completer<void>();
    await _ch.invokeMethod('open', {
      'url': url,
      'headers': headers,
      'ms': start.inMilliseconds,
      'bitrate': bitrate ?? 0,
    });
    await o.future.timeout(const Duration(seconds: 30));
    await _readAudioSelection();
    note('ExoPlayer ready');
  }

  Future<List<Map>> _audioList() async =>
      ((await _ch.invokeMethod<List>('audioTracks')) ?? const []).cast<Map>();

  Future<void> _readAudioSelection() async {
    try {
      final list = await _audioList();
      for (var i = 0; i < list.length; i++) {
        if (list[i]['selected'] == true) _audioSel = '$i';
      }
    } catch (_) {}
  }

  /// How many sound tracks ExoPlayer can use, and whether one is playing. A track with no
  /// decoder, not even FFmpeg, shows up as "none selected".
  Future<({int count, bool selected})> audioInfo() async {
    try {
      final list = await _audioList();
      return (count: list.length, selected: list.any((t) => t['selected'] == true));
    } catch (_) {
      return (count: 0, selected: true); // can't tell: assume fine
    }
  }

  @override
  Future<void> play() => _ch.invokeMethod('play');
  @override
  Future<void> pause() => _ch.invokeMethod('pause');
  @override
  Future<void> playOrPause() => _lastPlaying ? pause() : play();

  @override
  Future<void> seek(Duration to, {bool fast = false}) async {
    _lastPos = to;
    _position.add(to);
    _refreshCue();
    await _ch.invokeMethod('seek', {'ms': to.inMilliseconds, 'fast': fast});
  }

  @override
  Future<void> setRate(double rate) => _ch.invokeMethod('rate', {'rate': rate});
  @override
  Future<void> setVolume(double percent) =>
      _ch.invokeMethod('volume', {'v': (percent / 100).clamp(0.0, 1.0)});

  @override
  Future<void> setAudioTrack(AudioTrack t) async {
    final ord = int.tryParse(t.id);
    if (ord == null) return;
    try {
      if (await _ch.invokeMethod<bool>('selectAudio', {'index': ord}) == true) _audioSel = '$ord';
    } catch (e) {
      note('audio track change failed: $e');
    }
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) async {
    final ord = int.tryParse(t.id);
    _subSel = ord == null ? 'no' : '$ord';
    try {
      await subtitleLoader?.call(ord);
    } catch (e) {
      note('subtitle failed: $e');
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _sub?.cancel();
    try {
      await _ch.invokeMethod('release');
    } catch (_) {}
    for (final s in [_position, _duration, _buffer, _playing, _buffering, _completed, _tracks, _width, _height, _error, _log]) {
      await s.close();
    }
    _shown.dispose();
    _cueText.dispose();
  }

  @override
  Widget buildVideo(BuildContext context, {required BoxFit fit, required SubStyle style, double lift = 0}) {
    final cover = fit == BoxFit.cover;
    if (cover != _cover) {
      _cover = cover;
      _ch.invokeMethod('fit', {'cover': cover});
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // the video itself is below the Flutter surface: keep this spot see-through
        ValueListenableBuilder<bool>(
          valueListenable: _shown,
          builder: (_, shown, __) => shown ? const SizedBox.expand() : const ColoredBox(color: Colors.black),
        ),
        _cueOverlay(style, lift),
      ],
    );
  }
}
