import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart' as vp;

import '../subtitles/sub_style.dart';

/// What the player screen needs from a video engine, whichever one is behind it.
///
/// - [MpvEngine] is mpv (through media_kit). Used on Windows and for files the phone's own
///   decoders can't handle.
/// - [ExoEngine] is Android's ExoPlayer (Media3) drawing onto a real SurfaceView, the same
///   engine Swiftly, YouTube and Netflix use. It decodes in hardware with no copying, and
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

  /// Loads the file paused at the start.
  Future<void> open(String url, {Map<String, String> headers = const {}});
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> seek(Duration to);
  Future<void> setRate(double rate);
  Future<void> setVolume(double percent);
  Future<void> setAudioTrack(AudioTrack t);
  Future<void> setSubtitleTrack(SubtitleTrack t);
  Future<void> dispose();

  Widget buildVideo(BuildContext context, {required BoxFit fit, required SubStyle style});
}

// ---------------------------------------------------------------------------- mpv

class MpvEngine implements PlayEngine {
  MpvEngine({required int bufferBytes, required bool hardware}) {
    player = Player(
      configuration: PlayerConfiguration(bufferSize: bufferBytes, logLevel: MPVLogLevel.warn),
    );
    controller = VideoController(
      player,
      configuration: VideoControllerConfiguration(enableHardwareAcceleration: hardware),
    );
  }

  late final Player player;
  late final VideoController controller;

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
  String get subtitleId => player.state.track.subtitle.id;
  @override
  dynamic get mpv => player.platform;

  @override
  Future<void> open(String url, {Map<String, String> headers = const {}}) =>
      player.open(Media(url, httpHeaders: headers), play: false);
  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> playOrPause() => player.playOrPause();
  @override
  Future<void> seek(Duration to) => player.seek(to);
  @override
  Future<void> setRate(double rate) => player.setRate(rate);
  @override
  Future<void> setVolume(double percent) => player.setVolume(percent);
  @override
  Future<void> setAudioTrack(AudioTrack t) => player.setAudioTrack(t);
  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) => player.setSubtitleTrack(t);
  @override
  Future<void> dispose() => player.dispose();

  @override
  Widget buildVideo(BuildContext context, {required BoxFit fit, required SubStyle style}) {
    return LayoutBuilder(
      builder: (context, box) => Video(
        controller: controller,
        // our own controls only: media_kit would otherwise draw a second interface underneath
        controls: NoVideoControls,
        fit: fit,
        subtitleViewConfiguration: SubtitleViewConfiguration(
          visible: true,
          style: style.textStyleFor(box.maxHeight),
          padding: EdgeInsets.fromLTRB(24, 24, 24, style.bottomFor(box.maxHeight)),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------- subtitles for ExoPlayer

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

Future<List<Cue>> fetchSubtitleCues(String url) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await c.getUrl(Uri.parse(url));
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode >= 300) throw Exception('subtitle download failed (${res.statusCode})');
    final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 30));
    return parseSubtitles(body);
  } finally {
    c.close();
  }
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

class _ViewNotifier extends ChangeNotifier {
  void ping() => notifyListeners();
}

class ExoEngine implements PlayEngine {
  ExoEngine();

  vp.VideoPlayerController? _c;
  Timer? _tick;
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
  bool _lastPlaying = false, _lastBuffering = false, _lastCompleted = false;
  Duration _lastDuration = Duration.zero, _lastBuffer = Duration.zero;
  int _lastW = 0, _lastH = 0;
  String? _lastError;

  final _ViewNotifier _view = _ViewNotifier();
  final ValueNotifier<String> _cueText = ValueNotifier('');
  List<Cue>? _cues;
  Duration _subDelay = Duration.zero;
  Duration _lastPos = Duration.zero;

  String _audioSel = '0';
  String _subSel = 'no';

  /// Fills a subtitle track (position among the file's embedded text subtitles), or clears
  /// it when null. Set by the player screen, which knows where to download from.
  Future<void> Function(int? ord)? subtitleLoader;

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
  Duration get durationNow => _c?.value.duration ?? Duration.zero;
  @override
  String get audioId => _audioSel;
  @override
  String get subtitleId => _subSel;
  @override
  dynamic get mpv => null;

  void note(String m) {
    if (!_disposed) _log.add(m);
  }

  /// Tells the track menu what the file contains (names come from the server's stream list).
  void provideTracks({required List<AudioTrack> audio, required List<SubtitleTrack> subtitles}) {
    if (_disposed) return;
    _tracks.add(Tracks(
      audio: [AudioTrack.auto(), AudioTrack.no(), ...audio],
      subtitle: [SubtitleTrack.auto(), SubtitleTrack.no(), ...subtitles],
    ));
  }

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

  @override
  Future<void> open(String url, {Map<String, String> headers = const {}}) async {
    _tick?.cancel();
    final old = _c;
    _c = null;
    old?.removeListener(_onValue);
    _resetLast();
    _view.ping();
    await old?.dispose();

    final c = vp.VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: headers,
      // a real SurfaceView: frames go from the decoder to the screen untouched, and
      // Android itself tone-maps HDR. This is what makes the picture match other apps.
      viewType: vp.VideoViewType.platformView,
      videoPlayerOptions: vp.VideoPlayerOptions(mixWithOthers: false, allowBackgroundPlayback: false),
    );
    _c = c;
    c.addListener(_onValue);
    await c.initialize();
    if (_disposed) return;
    _view.ping();
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) => _pump());
    await _readAudioSelection();
    note('ExoPlayer ready ${c.value.size.width.toInt()}x${c.value.size.height.toInt()}');
  }

  void _resetLast() {
    _lastPlaying = false;
    _lastBuffering = false;
    _lastCompleted = false;
    _lastDuration = Duration.zero;
    _lastBuffer = Duration.zero;
    _lastW = 0;
    _lastH = 0;
    _lastError = null;
    _lastPos = Duration.zero;
    _cues = null;
    _cueText.value = '';
    _subSel = 'no';
    _audioSel = '0';
  }

  Future<void> _readAudioSelection() async {
    try {
      final c = _c;
      if (c == null || !c.isAudioTrackSupportAvailable()) return;
      final list = await c.getAudioTracks();
      for (var i = 0; i < list.length; i++) {
        if (list[i].isSelected) _audioSel = '$i';
      }
    } catch (_) {}
  }

  /// How many sound tracks ExoPlayer could use, and whether one is playing. A file whose sound
  /// ExoPlayer has no decoder for shows up as "none selected".
  Future<({int count, bool selected})> audioInfo() async {
    try {
      final c = _c;
      if (c == null || !c.isAudioTrackSupportAvailable()) return (count: 0, selected: true);
      final list = await c.getAudioTracks();
      return (count: list.length, selected: list.any((t) => t.isSelected));
    } catch (_) {
      return (count: 0, selected: true); // can't tell: assume fine
    }
  }

  void _onValue() {
    if (_disposed) return;
    final v = _c?.value;
    if (v == null) return;
    if (v.isPlaying != _lastPlaying) {
      _lastPlaying = v.isPlaying;
      _playing.add(v.isPlaying);
    }
    if (v.isBuffering != _lastBuffering) {
      _lastBuffering = v.isBuffering;
      _buffering.add(v.isBuffering);
    }
    if (v.duration != _lastDuration) {
      _lastDuration = v.duration;
      _duration.add(v.duration);
    }
    final w = v.size.width.round(), h = v.size.height.round();
    if (w != _lastW || h != _lastH) {
      _lastW = w;
      _lastH = h;
      _width.add(w);
      _height.add(h);
      _view.ping();
    }
    var buf = Duration.zero;
    for (final r in v.buffered) {
      if (r.end > buf) buf = r.end;
    }
    if (buf != _lastBuffer) {
      _lastBuffer = buf;
      _buffer.add(buf);
    }
    if (v.isCompleted != _lastCompleted) {
      _lastCompleted = v.isCompleted;
      _completed.add(v.isCompleted);
    }
    if (v.hasError && v.errorDescription != _lastError) {
      _lastError = v.errorDescription;
      _error.add(v.errorDescription ?? 'playback error');
    }
  }

  bool _pumping = false;

  /// The plugin reports time twice a second. Asking directly gives smooth time for the seek
  /// bar and exact timing for subtitles.
  Future<void> _pump() async {
    final c = _c;
    if (_disposed || c == null || _pumping || !c.value.isInitialized) return;
    _pumping = true;
    try {
      final p = await c.position;
      if (p != null && !_disposed && c == _c) {
        _lastPos = p;
        _position.add(p);
        _refreshCue();
      }
    } catch (_) {
    } finally {
      _pumping = false;
    }
  }

  @override
  Future<void> play() async => _c?.play();
  @override
  Future<void> pause() async => _c?.pause();
  @override
  Future<void> playOrPause() async {
    final c = _c;
    if (c == null) return;
    c.value.isPlaying ? await c.pause() : await c.play();
  }

  @override
  Future<void> seek(Duration to) async {
    final c = _c;
    if (c == null) return;
    _lastPos = to;
    _position.add(to);
    _refreshCue();
    await c.seekTo(to);
  }

  @override
  Future<void> setRate(double rate) async => _c?.setPlaybackSpeed(rate);
  @override
  Future<void> setVolume(double percent) async => _c?.setVolume((percent / 100).clamp(0.0, 1.0));

  @override
  Future<void> setAudioTrack(AudioTrack t) async {
    final c = _c;
    if (c == null) return;
    final ord = int.tryParse(t.id);
    if (ord == null) return;
    try {
      final list = await c.getAudioTracks();
      if (ord >= 0 && ord < list.length) {
        await c.selectAudioTrack(list[ord].id);
        _audioSel = '$ord';
      }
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
    _tick?.cancel();
    final c = _c;
    _c = null;
    c?.removeListener(_onValue);
    await c?.dispose();
    for (final s in [_position, _duration, _buffer, _playing, _buffering, _completed, _tracks, _width, _height, _error, _log]) {
      await s.close();
    }
    _view.dispose();
    _cueText.dispose();
  }

  @override
  Widget buildVideo(BuildContext context, {required BoxFit fit, required SubStyle style}) {
    return ListenableBuilder(
      listenable: _view,
      builder: (context, _) {
        final c = _c;
        if (c == null || !c.value.isInitialized || c.value.size.isEmpty) {
          return const ColoredBox(color: Colors.black);
        }
        final size = c.value.size;
        return Stack(
          fit: StackFit.expand,
          children: [
            // A native video surface takes touches for itself and never gives them back, which
            // left the screen dead once the controls hid. Ignore them here: the player screen's
            // own gesture layer handles taps, swipes and the volume/brightness gestures.
            IgnorePointer(
              child: LayoutBuilder(
              builder: (context, box) {
                final ar = size.width / size.height;
                final cw = box.maxWidth, ch = box.maxHeight;
                late double w, h;
                final cover = fit == BoxFit.cover;
                if ((cw / ch > ar) != cover) {
                  h = ch;
                  w = h * ar;
                } else {
                  w = cw;
                  h = w / ar;
                }
                // sized directly (no scaling transform), as platform views need
                final view = SizedBox(width: w, height: h, child: vp.VideoPlayer(c));
                // Fit: the picture already lies inside the screen, so no clip layer over the
                // native surface. Fill: crop what spills over.
                if (!cover) return Center(child: view);
                return ClipRect(
                  child: OverflowBox(
                    minWidth: w,
                    maxWidth: w,
                    minHeight: h,
                    maxHeight: h,
                    child: view,
                  ),
                );
              },
            ),
            ),
            IgnorePointer(
              child: LayoutBuilder(
                builder: (context, screen) => ValueListenableBuilder<String>(
                  valueListenable: _cueText,
                  builder: (context, text, _) {
                    if (text.isEmpty) return const SizedBox.shrink();
                    return Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(24, 24, 24, style.bottomFor(screen.maxHeight)),
                        child: Text(text,
                            textAlign: TextAlign.center,
                            style: style.textStyleFor(screen.maxHeight)),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
