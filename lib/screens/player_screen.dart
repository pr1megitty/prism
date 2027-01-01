import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/legacy.dart';

import '../api/episodes.dart';
import '../disk_cache.dart';
import '../api/jellyfin_api.dart';
import '../display/device_controls.dart';
import '../display/display_matcher.dart';
import '../player/engine.dart';
import '../player/labels.dart';
import '../player/panels.dart';
import '../player/seek_bar.dart';
import '../player/track_memory.dart';
import '../cast/cast_panel.dart';
import '../cast/cast_service.dart';
import '../server_config.dart';
import '../settings.dart';
import '../team/team_widgets.dart';
import '../team/watch_team.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

class _TrackPlan {
  final int? audio; // position among the file's audio tracks, or null for automatic
  final int? sub; // position among its [subtitleChoices], or null
  final bool subOff;
  const _TrackPlan(this.audio, this.sub, this.subOff);
}

class PlayerScreen extends StatefulWidget {
  final Item item;
  final Duration start;

  /// The team whose owner this player follows, or null when it is in charge itself.
  final String? team;
  const PlayerScreen({super.key, required this.item, this.start = Duration.zero, this.team});

  /// Tests play through this instead of a real video engine.
  @visibleForTesting
  static PlayEngine? testEngine;

  /// Tests run on a computer: true gives them the phone's tap rules.
  @visibleForTesting
  static bool testPhone = false;
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  bool get _android => Platform.isAndroid;
  bool get _desktop =>
      !PlayerScreen.testPhone && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// The video engine in use: ExoPlayer on Android when the phone can play the file,
  /// otherwise mpv. Created when the file's details are known.
  PlayEngine? _eng;
  String? _forceMpvFor; // an item that ExoPlayer could not play: use mpv for it
  final List<StreamSubscription> _subs = [];

  // What is playing
  late Item _item = widget.item;
  Item? _full; // full details: chapters, streams, trickplay, versions
  MediaSourceInfo? _source; // the version being played
  String? _chosenSourceId;
  List<Segment> segments = [];
  List<Item>? _episodes; // the whole show, null until loaded
  bool _episodesFailed = false;
  int _episodesSeq = 0;
  String? _upNextHidden; // "item@start" of the credits whose Next episode card was closed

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
  String? _panel; // tracks | settings | episodes
  double _rate = 1.0;
  bool _boost = false;
  bool _fill = false;
  int _sleepMin = 0;
  double _subDelay = 0, _audioDelay = 0;
  String? _toast;
  double _pinch = 1.0;
  bool _fullscreen = false;
  Timer? _hide, _report, _sleep, _toastT, _hudT, _diagT, _freezeT;
  final CastSession _cast = CastSession();

  // Video freeze watchdog (picture stuck while the clock keeps running)
  int _freezeHits = 0, _recoveries = 0;
  DateTime _lastRecover = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);

  // volume / brightness swipes
  final ValueNotifier<(String, double)?> _hudN = ValueNotifier<(String, double)?>(null);
  double _vol = 1.0, _bri = 0.5;
  String? _dragKind;
  bool _userSeeked = false;
  String? _defaultHwdec;

  /// Where this video is. While it still loads the player says 0:00, and passing that on would
  /// wipe the place the person had reached.
  Duration get _place => _openId == _item.id ? pos : _openStart;
  int get _ticks => _place.inMicroseconds * 10;
  bool _started = false; // the server was told that this video plays

  void _tellProgress(bool paused) {
    if (_started) api.reportProgress(_item.id, _ticks, paused);
  }

  void _tellStop() {
    if (_started) api.reportStop(_item.id, _ticks);
    _started = false;
  }

  String _clean(String s) => s.replaceAll(RegExp(r'ApiKey=[^&\s"]+'), 'ApiKey=***');

  static final _videoTrouble = RegExp(r'^(error|fatal) (vd|vo|vf|ffmpeg/video|libmpv_render|cplayer)\b');
  String _videoError = '';
  int _pictureTries = 0; // for this file, see [_lostPicture]

  void _note(String m) {
    final c = _clean(m);
    debugPrint('[prism] $c');
    lastMsg = c;
    // kept apart: the sound's harmless messages would push it off the diagnostics
    if (_videoTrouble.hasMatch(c)) _videoError = c;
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
    if (isPhone) {
      SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
    _report = Timer.periodic(const Duration(seconds: 10),
        (_) => _tellProgress(!playing));
    _diagT = Timer.periodic(const Duration(seconds: 3), (_) {
      if (showDiag && playing) _probe();
      _dropCheck();
    });
    _freezeT = Timer.periodic(const Duration(seconds: 2), (_) {
      _freezeCheck();
      _stallCheck();
    });
    WidgetsBinding.instance.addObserver(this);
    if (isPhone) {
      deviceControls.volume().then((v) => _vol = v);
      deviceControls.brightness().then((v) => _bri = v);
    }
    // after this frame: the popup above the pages listens to these too
    WidgetsBinding.instance.addPostFrameCallback((_) {
      watchTeam.players.value++;
      if (_member) watchTeam.watch(widget.team);
    });
    watchTeam.addListener(_onTeam);
    _commands = watchTeam.commands.listen((play) {
      if (!_member && play != playing) _togglePlay();
    });
    _teamT = _member
        ? Timer.periodic(const Duration(milliseconds: 500), (_) => _follow())
        : Timer.periodic(const Duration(seconds: 10), (_) => _share());
    _heard = _shownTeam?.chat.lastOrNull?.id ?? 0;
    _open(widget.start);
  }

  /// Listens to everything the engine reports.
  void _attach(PlayEngine e) {
    _subs.addAll([
      e.position.listen(_onPos),
      e.duration.listen((v) {
        dur = v;
        _durN.value = v;
      }),
      e.buffer.listen((v) {
        buffered = v;
        final now = DateTime.now();
        if ((showControls || showDiag) && now.difference(_lastBufPush) > const Duration(seconds: 1)) {
          _lastBufPush = now;
          _bufN.value = v;
        }
      }),
      e.playing.listen((v) {
        setState(() => playing = v);
        _tellProgress(!v);
        _scheduleHide();
        _share();
      }),
      e.buffering.listen((v) {
        setState(() => buffering = v);
        _share();
        _scheduleHide(); // a seek that buffers cancelled the countdown: start it again
      }),
      e.tracks.listen((v) => setState(() => tracks = v)),
      e.width.listen((v) {
        vw = v ?? 0;
        if (showDiag && mounted) setState(() {});
      }),
      e.height.listen((v) {
        vh = v ?? 0;
        if (showDiag && mounted) setState(() {});
      }),
      e.completed.listen((c) {
        if (c) _onCompleted();
      }),
      e.error.listen(_onEngineError),
      e.log.listen(_note),
    ]);
  }

  /// ExoPlayer hit a problem it can't fix: continue the same file in mpv, at the same place.
  void _onEngineError(String err) {
    _note('ERROR: $err');
    final e = _eng;
    if (e == null) return;
    if (e.kind == 'mpv') {
      // mpv also reports what it gets over by itself; this one is final when nothing was loaded
      if (e.durationNow == Duration.zero && err.startsWith('Failed to open')) _lost();
      return;
    }
    if (_connectionError(err)) {
      _lost();
    } else if (_mayUseMpv) {
      _fallBackToMpv('ExoPlayer error');
    } else {
      _giveUp();
    }
  }

  bool get _mayUseMpv =>
      _eng?.kind == 'exo' && settings.androidEngine == 'auto' && _forceMpvFor != _item.id;

  /// The network or the server, not the file: another player would not help.
  static bool _connectionError(Object e) => e is TimeoutException || '$e'.contains('ERROR_CODE_IO_');

  // ------------------------------------------------------------------ lost connection

  /// Shown over the video when it can't go on. [retry]: nothing more is tried without the person.
  ({String title, String text, bool retry})? _problem;
  int _tries = 0; // reopened since it last really played, while the server did answer
  int _openSeq = 0; // a newer open, or a lost connection, makes older ones stop
  bool _openPlay = true; // play once open, or stay paused
  bool _reconnecting = false;
  Duration? _earlyEnd; // the video ended here, long before its end
  int _stuck = -1; // checks (2 s each) without anything loaded, -1 while it plays
  Duration _stuckAt = Duration.zero; // how far it was loaded then
  bool _checking = false;

  /// Waits for the server and goes on at the same place.
  Future<void> _lost() async {
    if (!mounted || _reconnecting) return;
    _reconnecting = true;
    _openStart = _place;
    if (_openId == _item.id) _openPlay = playing || _earlyEnd != null;
    _openId = null;
    final my = ++_openSeq;
    _note('connection lost at $_openStart');
    setState(() {
      playing = false;
      _problem = (title: 'Connection lost', text: 'Waiting for your server…', retry: false);
    });
    while (!await api.reachable()) {
      if (!mounted || my != _openSeq) return;
      _tries = 0; // the server was away: what failed so far says nothing about the video
      await Future.delayed(const Duration(seconds: 3));
    }
    if (_tries > 0) await Future.delayed(Duration(seconds: _tries));
    if (!mounted || my != _openSeq) return;
    if (++_tries <= 2) {
      _open(_openStart, play: _openPlay);
    } else if (_mayUseMpv) {
      _tries = 0;
      _fallBackToMpv('it does not load in ExoPlayer');
    } else {
      _giveUp();
    }
  }

  void _giveUp() {
    if (!mounted) return;
    _reconnecting = false;
    _openStart = _place;
    _openId = null;
    _openSeq++;
    setState(() {
      playing = false;
      _problem = (
        title: 'This video didn’t load',
        text: 'Your server answers, but the video can’t be played right now.',
        retry: true,
      );
    });
  }

  void _tryAgain() {
    _tries = 0;
    setState(() => _problem = null);
    _open(_openStart);
  }

  /// Every 2 s: loading that gets nowhere. A slow connection still loads a little at a time and is
  /// left alone, as starting over would only make it slower.
  Future<void> _stallCheck() async {
    if (_checking || _problem != null || _cast.active || _openId != _item.id) return;
    if (!playing || !(buffering || dur == Duration.zero)) {
      _stuck = -1;
      if (playing && pos > _openStart + const Duration(seconds: 3)) _tries = 0; // it really plays
      return;
    }
    if (_stuck < 0 || buffered != _stuckAt) {
      _stuck = 0;
      _stuckAt = buffered;
      return;
    }
    final my = _openSeq;
    if (++_stuck < 6) return;
    _checking = true;
    final there = _stuck < 15 && await api.reachable();
    _checking = false;
    if (there || !mounted || my != _openSeq || !buffering && dur > Duration.zero || buffered != _stuckAt) return;
    _stuck = -1;
    _lost();
  }

  Widget _problemCard(({String title, String text, bool retry}) p) => Center(
        child: SingleChildScrollView(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 340),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: kSurface.withValues(alpha: 0.97),
              borderRadius: BorderRadius.circular(kRadius),
              border: Border.all(color: kLine),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              p.retry
                  ? const Icon(Icons.error_outline_rounded, size: 28, color: kText2)
                  : const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
              const SizedBox(height: 14),
              Text(p.title, textAlign: TextAlign.center, style: T.section),
              const SizedBox(height: 6),
              Text(p.text, textAlign: TextAlign.center, style: T.body.copyWith(fontSize: 14)),
              const SizedBox(height: 16),
              Wrap(spacing: 12, runSpacing: 8, alignment: WrapAlignment.center, children: [
                OutlinedButton(onPressed: _leave, child: const Text('Close')),
                if (p.retry) FilledButton(onPressed: _tryAgain, child: const Text('Try again')),
              ]),
            ]),
          ),
        ),
      );

  void _fallBackToMpv(String why) {
    if (!mounted) return;
    _forceMpvFor = _item.id;
    _note('switching to mpv: $why');
    _showToast('Using the compatible player');
    _open(_place, play: _openId == _item.id ? playing : _openPlay);
  }

  static const _exoVideo = {'h264', 'hevc', 'vp9', 'av1'};

  /// Hardware video decoders of this phone. AV1 goes to ExoPlayer only with a hardware one:
  /// phones without (Galaxy A51 and similar) decode it faster in mpv's dav1d than in Android's.
  static Set<String>? _hwVideo;
  // AC3, EAC3, DTS and TrueHD play through the bundled FFmpeg audio decoder when the phone has none
  static const _exoAudio = {
    'aac', 'mp3', 'mp2', 'ac3', 'eac3', 'dts', 'dca', 'truehd', 'mlp', 'opus', 'vorbis', 'flac', 'alac',
  };

  /// Can ExoPlayer handle this file? Sound is always covered (phone decoder or FFmpeg). Video
  /// must be one the phone decodes in hardware; 10-bit H.264 and picture subtitles go to mpv.
  bool _exoCapable(Item f, _TrackPlan plan) {
    if (!_android || !settings.hardwareDecoding) return false;
    if (_forceMpvFor == f.id) return false;
    switch (settings.androidEngine) {
      case 'mpv':
        return false;
      case 'exo':
        return true;
    }
    // a remembered picture subtitle means mpv plays the file (ExoPlayer can't draw it)
    if (plan.sub != null) {
      final subs = subtitleChoices(f.streams);
      if (plan.sub! < subs.length && isPictureSub(subs[plan.sub!].codec)) return false;
    }
    final v = f.streams.where((s) => s.type == 'Video');
    if (v.isNotEmpty) {
      final s = v.first;
      final c = (s.codec ?? '').toLowerCase();
      if (!_exoVideo.contains(c)) return false;
      if (c == 'av1' && !(_hwVideo ?? const {}).contains('video/av01')) return false;
      if (c == 'h264' && (s.bitDepth ?? 8) > 8) return false;
    }
    final a = f.streams.where((s) => s.type == 'Audio').toList();
    if (a.isNotEmpty) {
      var ord = plan.audio ?? a.indexWhere((s) => s.isDefault);
      if (ord < 0 || ord >= a.length) ord = 0;
      final c = (a[ord].codec ?? '').toLowerCase();
      if (!_exoAudio.contains(c) && !c.startsWith('pcm')) return false;
    }
    return true;
  }

  Future<PlayEngine> _useEngine(Item f, _TrackPlan plan) async {
    if (_android) _hwVideo ??= await ExoEngine.hardwareVideo();
    final wantExo = _exoCapable(f, plan);
    final cur = _eng;
    if (cur != null && ((cur.kind == 'exo') == wantExo || cur == PlayerScreen.testEngine)) return cur;
    if (cur != null) {
      for (final s in _subs) {
        s.cancel();
      }
      _subs.clear();
      _eng = null;
      await cur.dispose();
    }
    final PlayEngine e = PlayerScreen.testEngine ?? (wantExo
        ? ExoEngine()
        : MpvEngine(
            // phones have little memory to spare
            bufferBytes: (isPhone ? math.min(settings.bufferMb, 64) : settings.bufferMb) * 1024 * 1024,
            hardware: settings.hardwareDecoding,
          ));
    _eng = e;
    if (e is CueSubtitles) e.subtitleLoader = (ord) => _loadSubtitle(e, ord);
    _attach(e);
    _note('engine: ${e.kind}');
    if (mounted) setState(() {});
    return e;
  }

  /// Leaving the app (home button, another app): save the place and pause, so "Resume" is right.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _tellProgress(true);
      _away = true; // following a team must not start it again behind the lock screen
      if (playing) _eng?.pause();
      if (Platform.isIOS) deviceControls.resetBrightness(); // system-wide there, unlike Android
    } else if (state == AppLifecycleState.resumed) {
      _away = false;
      if (Platform.isIOS) {
        deviceControls.brightness().then((v) => _bri = v);
        _afterLock();
      }
    }
  }

  /// iPhone: iOS tears down the app's VideoToolbox (hardware) decoder while the screen is off,
  /// and mpv then quietly carries on in software, which drops frames at 1080p and can't play 4K.
  /// Restart the decoder (switching hwdec off and back on makes mpv build a fresh one), then
  /// seek in place so it starts again from a clean keyframe.
  Future<void> _afterLock() async {
    final e = _eng;
    if (e == null || e.kind != 'mpv' || !settings.hardwareDecoding) return;
    final p = e.mpv as dynamic;
    try {
      await _prop(p, 'hwdec', 'no');
      await _prop(p, 'hwdec', 'auto-safe');
      _quiet(4);
      await e.seek(pos);
      _note('back from lock screen: hardware decoder restarted');
    } catch (_) {}
  }

  @override
  void dispose() {
    _hide?.cancel();
    _seekT?.cancel();
    _tapT?.cancel();
    _report?.cancel();
    _sleep?.cancel();
    _toastT?.cancel();
    _hudT?.cancel();
    _diagT?.cancel();
    _freezeT?.cancel();
    _teamT?.cancel();
    _lineT?.cancel();
    _commands?.cancel();
    watchTeam.removeListener(_onTeam);
    final shared = _sharedTo ?? (_sharing == null ? null : watchTeam.sharingTo?.id);
    if (shared != null) {
      _sharedTo = null;
      // after a report still on its way, or that one would start the share again
      (_sharing ?? Future<void>.value()).whenComplete(() => watchTeam.stopSharing(shared));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      watchTeam.players.value--;
      if (_member) watchTeam.watch(null);
    });
    _keys.dispose();
    _cast.dispose();
    WidgetsBinding.instance.removeObserver(this);
    deviceControls.resetBrightness();
    for (final s in _subs) {
      s.cancel();
    }
    _tellStop();
    if (_fullscreen) windowManager.setFullScreen(false);
    displayMatcher.restore();
    final voice = watchTeam.voice;
    _eng?.dispose().whenComplete(() => voice?.videoClosed());
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    lockPortrait();
    super.dispose();
  }

  // ------------------------------------------------------------------ watching together

  /// This player follows a team's owner: same video, same place, same pauses.
  bool get _member => widget.team != null;

  /// The team this video is watched with: the one joined, or the own one while sharing to it.
  Team? get _shownTeam => _member ? watchTeam.team(widget.team!) : watchTeam.sharingTo;

  Timer? _teamT, _lineT;
  StreamSubscription<bool>? _commands;
  bool _away = false;
  int _heard = 0; // the last chat line seen here
  final ValueNotifier<TeamLine?> _lineN = ValueNotifier(null); // a new message, for a few seconds
  String? _openId; // the item the engine really has open

  void _onTeam() {
    if (!mounted) return;
    final t = _shownTeam;
    final last = t?.chat.lastOrNull;
    if (last != null && last.id != _heard) {
      if (last.id > _heard && last.user?.id != watchTeam.me && _panel != 'team') {
        _lineN.value = last;
        _lineT?.cancel();
        _lineT = Timer(const Duration(seconds: 5), () => _lineN.value = null);
      }
      _heard = last.id;
    }
    if (_member) {
      if (t == null) {
        _leaveTeam(watchTeam.available ? 'You are no longer in this team.' : 'Watch Team was switched off.');
        return;
      }
      final s = t.stream;
      if (s != null && !s.canJoin) {
        _leaveTeam('${t.owner.name} switched to something you can’t play here.');
        return;
      }
      _follow();
    } else if (t?.id != _sharedTo) {
      _share(); // sharing was switched on or off, or the first member joined the team
    }
    setState(() {});
  }

  bool _leaving = false;
  void _leaveTeam(String why) {
    if (_leaving) return;
    _leaving = true;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(why)));
    _leave();
  }

  // Member: stay with the owner. Small gaps are closed by speed, big ones by a jump.
  DateTime _posAt = DateTime.now(); // when [pos] was true
  DateTime _jumped = DateTime.fromMillisecondsSinceEpoch(0);
  (double, DateTime)? _ownerAt; // where the owner was at the last look
  DateTime? _alone; // since when the owner plays nothing
  double _teamRate = 1; // the speed the engine was last given
  bool _switching = false;

  void _follow() {
    if (!mounted || _away || _leaving) return;
    final s = watchTeam.team(widget.team!)?.stream;
    final e = _eng;
    if (s == null) {
      // between two episodes there is a short gap, so wait before giving up
      _alone ??= DateTime.now();
      if (playing) e?.pause();
      if (DateTime.now().difference(_alone!) > const Duration(seconds: 60)) {
        _leaveTeam('The team owner stopped watching.');
      }
      return;
    }
    _alone = null;
    if (s.itemId != _item.id) {
      _followTo(s);
      return;
    }
    if (e == null || _openId != _item.id || buffering) return;
    if (s.playing != playing) s.playing ? e.play() : e.pause();
    final now = DateTime.now();
    final there = watchTeam.livePosition(s), seen = _ownerAt;
    _ownerAt = (there, now);
    // the owner skipped: go there now, however recent the last jump was
    if (seen != null) {
      final due = seen.$1 + (s.playing ? now.difference(seen.$2).inMilliseconds / 1000 * s.rate : 0);
      if ((there - due).abs() > 1.5) _jumped = DateTime.fromMillisecondsSinceEpoch(0);
    }
    final here = pos.inMilliseconds / 1000 +
        (playing ? now.difference(_posAt).inMilliseconds / 1000 * _teamRate : 0);
    final off = there - here, gap = off.abs();
    // Right after a jump a leftover gap is closed by speed: on a slow connection every jump lands
    // late again, and jumping once more would never end.
    final since = now.difference(_jumped).inSeconds;
    if (s.playing ? (gap > 4 && since >= 4) || (gap > 1.5 && since >= 20) : gap > 0.3 && since >= 2) {
      _jumped = now;
      _seekTo(Duration(milliseconds: (there * 1000).round()));
      return;
    }
    // once closing a gap, go on until it is really closed
    final closing = (_teamRate - s.rate).abs() > 0.001;
    final want = !s.playing || gap < (closing ? 0.06 : 0.25)
        ? s.rate
        : s.rate * (1 + (off > 0 ? 1 : -1) * (gap > 1 ? 0.1 : 0.05));
    if ((want - _teamRate).abs() > 0.001) {
      _teamRate = want;
      e.setRate(want);
    }
  }

  Future<void> _followTo(TeamStream s) async {
    if (_switching) return;
    _switching = true;
    try {
      final it = await api.item(s.itemId!).timeout(const Duration(seconds: 15));
      final now = watchTeam.team(widget.team!)?.stream;
      if (!mounted || now?.itemId != s.itemId) return;
      await _switchTo(it, at: Duration(milliseconds: (watchTeam.livePosition(now!) * 1000).round()));
    } catch (_) {
      await Future.delayed(const Duration(seconds: 2)); // then _follow tries again
    } finally {
      _switching = false;
    }
  }

  // Owner: tell the team what plays here and where.
  String? _sharedTo; // the team that knows about this video
  String? _refused; // the video the server did not take, so it is said only once
  Future<void>? _sharing;
  bool _shareAgain = false;
  String _shareId = '';

  void _share() {
    if (_member || !mounted) return;
    if (_sharing != null) {
      _shareAgain = true;
      return;
    }
    final t = watchTeam.sharingTo;
    if (t == null) {
      _sharedTo = null; // the server stopped it already
      return;
    }
    if (_openId != _item.id || _refused == _shareId) return;
    final version = _source?.id;
    _sharing = watchTeam
        .report(
          t.id,
          session: _shareId,
          itemId: version != null && RegExp(r'^[0-9a-f]{32}$').hasMatch(version) ? version : _item.id,
          position: pos.inMilliseconds / 1000,
          playing: playing && !buffering,
          rate: _boost ? 2.0 : _rate,
        )
        .then<void>((_) {
      _sharedTo = t.id;
    }, onError: (Object e) {
      final why = switch (e) {
        PluginError(status: 413) => 'Too large to share. The limit is ${fmtMbps(watchTeam.maxMbps)}',
        PluginError(status: 409) => 'You already share from another device',
        _ => null, // offline or just switched off: the next report tries again
      };
      if (why == null || !mounted) return;
      _refused = _shareId;
      _showToast(why);
    }).whenComplete(() {
      _sharing = null;
      if (_shareAgain) {
        _shareAgain = false;
        _share();
      }
    });
  }

  /// Where a seek is heading, for a moment after it. Until the player gets there it still reports
  /// the old place, which would throw the bar back and make a second +10 count from there.
  Duration? _seekTarget;
  Timer? _seekT;

  /// Every jump goes through here: the bar moves at once, the picture follows.
  void _seekTo(Duration t, {bool fast = false}) {
    _userSeeked = true;
    _quiet(5);
    _seekTarget = pos = t;
    _posAt = DateTime.now();
    _seekT?.cancel();
    _seekT = Timer(const Duration(milliseconds: 1500), () => _seekTarget = null);
    _syncNotifiers();
    _segN.value = _segmentAt(t);
    _eng?.seek(t, fast: fast);
    _share();
  }

  /// Time moved. Only tell the interface when it can actually show it.
  void _onPos(Duration v) {
    final to = _seekTarget;
    if (to != null && (v - to).abs() > const Duration(seconds: 4)) return;
    pos = v;
    _posAt = DateTime.now();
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
    // the same cut as the team's owner, or the times would not match
    if (_member) return s.where((x) => x.id == f.id).firstOrNull ?? s.first;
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

    if (settings.versionPref == 'best' || !isPhone) return best();
    final size = View.of(context).physicalSize;
    final targetW = math.min(math.max(size.width, size.height), 1920.0);
    final fits = s.where((x) => (x.width ?? 0) >= targetW * 0.9).toList()
      ..sort((a, b) {
        final c = (a.width ?? 0).compareTo(b.width ?? 0);
        return c != 0 ? c : (a.bitrate ?? 0).compareTo(b.bitrate ?? 0);
      });
    return fits.isNotEmpty ? fits.first : best();
  }

  Duration _openStart = Duration.zero;

  Future<void> _open(Duration start, {bool play = true}) async {
    _openStart = start;
    _openPlay = play;
    _openId = null;
    _stuck = -1;
    _reconnecting = false;
    final my = ++_openSeq;
    _shareId = '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(1 << 32).toRadixString(36)}';
    final it = _item;
    bool stale() => !mounted || my != _openSeq;
    if (_tries == 0) _problem = null; // while reconnecting it stays until the video is back
    buffering = true;
    _note('opening ${it.name}');

    // 1. Full details first: streams, chapters, seek thumbnails, versions.
    Item? full = _full?.id == it.id ? _full : null;
    if (full == null) {
      try {
        full = await api.item(it.id).timeout(const Duration(seconds: 6));
      } catch (_) {}
      if (stale()) return;
      if (full == null || full.streams.isEmpty) {
        // too slow, or the server has not looked into the file yet: play now, ask again meanwhile
        _detailsLater(it);
        if (full == null && it.streams.isNotEmpty) full = it; // the Details page had them
      }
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
    if (stale()) return;

    // 3. Which audio and subtitle to start with, and which engine plays the file.
    final plan = await _planTracks(f);
    final e = await _useEngine(f, plan);
    if (stale()) return;
    if (e.kind == 'mpv') await _applyMpvSettings(f, plan);

    // 4. Open paused, jump to where you left off, then play.
    // (Doing the jump ourselves works on phones that ignore the player's own "start" option.)
    _userSeeked = false;
    _pictureTries = 0;
    _videoError = '';
    _quiet(8);
    try {
      await e.open(
        api.streamUrl(it.id, sourceId: (src != null && src.id != it.id) ? src.id : null),
        headers: {'User-Agent': 'PR1ME/0.10'},
        start: start,
        bitrate: src?.bitrate,
      );
      if (stale()) return;
      if (e is ExoEngine) {
        // the details may have come while the file was opening (see _detailsLater)
        final now = _full ?? f;
        final ok = await _applyExoPlan(e, now, identical(now, f) ? plan : await _planTracks(now));
        if (!ok) {
          _fallBackToMpv('no usable sound track');
          return;
        }
      }
      if (start > Duration.zero && !e.opensAtStart) {
        await _waitForDuration(e);
        if (stale()) return;
        // until it gets there mpv still reports the beginning
        _seekTarget = start;
        _seekT?.cancel();
        _seekT = Timer(const Duration(milliseconds: 1500), () => _seekTarget = null);
        await e.seek(start);
      }
      _quiet(6);
      if (stale()) return;
      play && !_away ? await e.play() : await e.pause();
    } catch (err) {
      if (stale()) return;
      _note('open failed: $err');
      if (_connectionError(err)) {
        _lost();
      } else if (_mayUseMpv) {
        _fallBackToMpv('ExoPlayer could not open it');
      } else {
        _giveUp();
      }
      return;
    }
    if (_rate != 1.0 || _member) e.setRate(_teamRate = _rate);
    if (pos < start) pos = start; // the engine has not said so yet, but a team must not hear 0:00
    _posAt = DateTime.now();
    _openId = it.id;
    if (_problem != null) setState(() => _problem = null);
    if (e is MpvEngine) _startFileSub(e, _full ?? f, plan);
    watchTeam.voice?.keepMic();
    _share();
    if (start > const Duration(seconds: 10)) _resumeGuard(start);
    if (!_started) api.reportStart(it.id, start.inMicroseconds * 10);
    _started = true;
    Future.delayed(const Duration(seconds: 3), _probe);
    _scheduleHide();
  }

  /// The file's details did not come before playback started. Without them the menus are empty on
  /// Android, where the track list is the server's (mpv reads its own from the file).
  Future<void> _detailsLater(Item it) async {
    for (var n = 1; n <= 10; n++) {
      await Future.delayed(Duration(seconds: math.min(2 * n, 10)));
      if (!mounted || _item.id != it.id) return;
      Item f;
      try {
        f = await api.item(it.id);
      } catch (_) {
        continue;
      }
      if (!mounted || _item.id != it.id) return;
      if (f.streams.isEmpty) continue;
      setState(() {
        _full = f;
        // what is playing: without a chosen version, the address was the item's own
        _source ??= f.sources.where((s) => s.id == it.id).firstOrNull ?? f.sources.firstOrNull;
      });
      final e = _eng;
      if (e is ExoEngine) {
        _provideExoTracks(e, f);
        // the remembered or preferred subtitle, unless one was picked by hand by now
        if (e.subtitleId == 'no') await _startSubtitle(e, f, await _planTracks(f));
      } else if (e is MpvEngine && e.subtitleId == 'auto') {
        await _startFileSub(e, f, await _planTracks(f));
      }
      return;
    }
  }

  Future<void> _switchTo(Item it, {Duration? at}) async {
    _tellStop();
    _seekTarget = null; // it belongs to the old video
    _tries = 0;
    _earlyEnd = null;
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
    await _open(at ?? (r > const Duration(seconds: 10) ? r : Duration.zero));
  }

  Future<void> _switchSource(String id) async {
    if (_source?.id == id) return;
    final resume = _place;
    _chosenSourceId = id;
    setState(() => _panel = null);
    await _open(resume);
  }

  void _loadExtras(Item f, Item it) {
    if (_episodes == null) _loadEpisodes();
    api.segments(it.id).then((s) {
      if (mounted && _item.id == it.id) setState(() => segments = s);
    });
  }

  String? get _seriesId => _item.type == 'Episode' ? (_full?.seriesId ?? _item.seriesId) : null;

  /// Loads the episode list. Again each time the selector opens, so watched marks and the places
  /// you left off are right; the old list stays on screen meanwhile.
  Future<void> _loadEpisodes() async {
    final sid = _seriesId;
    if (sid == null) return;
    final my = ++_episodesSeq;
    if (_episodesFailed) setState(() => _episodesFailed = false);
    List<Item>? eps;
    try {
      eps = await api.allEpisodes(sid).timeout(const Duration(seconds: 15));
    } catch (_) {}
    if (!mounted || my != _episodesSeq) return;
    setState(() {
      _episodes = eps ?? _episodes;
      _episodesFailed = _episodes == null;
    });
  }

  Item? _nextEpisode() => episodeAfter(_episodes ?? const [], _item.id);

  void _onCompleted() {
    // mpv also says "finished" when the connection drops. Twice at the same place is a real end.
    if (_eng?.kind == 'mpv' &&
        dur - pos > const Duration(seconds: 30) &&
        (_earlyEnd == null || (pos - _earlyEnd!).abs() > const Duration(seconds: 5))) {
      _earlyEnd = pos;
      _lost();
      return;
    }
    if (_member) return; // the owner decides what comes next
    final n = _nextEpisode();
    if (n != null) {
      _showToast('Next: ${n.name}');
      _switchTo(n);
    }
  }

  /// Shown over the credits when there is a next episode, in place of "Skip credits".
  Widget _upNext(Item next, Segment seg) {
    final compact = MediaQuery.sizeOf(context).shortestSide < 600;
    final w = compact ? 260.0 : 320.0;
    final code = next.episodeNo == null ? '' : 'S${next.seasonNo ?? 1}E${next.episodeNo}  ·  ';
    return Container(
      width: w,
      decoration: BoxDecoration(
        color: kSurface.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: kLine),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 24)],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(fit: StackFit.expand, children: [
              serverImage(api.imageUrl(next.id, h: 360), fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => ColoredBox(color: kSurface2)),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  tooltip: 'Watch the credits',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  onPressed: () => setState(() => _upNextHidden = '${_item.id}@${seg.start}'),
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('NEXT EPISODE', style: T.overline.copyWith(color: kAccentLight)),
              const SizedBox(height: 4),
              Text('$code${next.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: T.label),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Play next episode'),
                  onPressed: () => _switchTo(next),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }

  Future<void> _prop(dynamic p, String k, String v) async {
    try {
      await p.setProperty(k, v);
    } catch (_) {}
  }

  Future<void> _waitForDuration(PlayEngine e) async {
    if (e.durationNow > Duration.zero) return;
    try {
      await e.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// A moment after starting, if a phone still sits near the beginning, jump again.
  void _resumeGuard(Duration want) {
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (!mounted || _userSeeked) return;
      if (pos < want - const Duration(seconds: 15)) _eng?.seek(want);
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

  /// Which audio and subtitle this file should start with: what this file (or this series) was
  /// last set to, otherwise automatic.
  Future<_TrackPlan> _planTracks(Item f) async {
    await trackMemory.load();
    final audioStreams = f.streams.where((x) => x.type == 'Audio').toList();
    final subStreams = subtitleChoices(f.streams);
    final sameFile = f.type != 'Episode';

    int? audio;
    final wantA = trackMemory.audioFor(f);
    if (wantA != null && audioStreams.length > 1) {
      audio = TrackMemory.match(
        wantA,
        [for (var k = 0; k < audioStreams.length; k++) TrackPick.fromStream(audioStreams[k], k)],
        sameFile: sameFile,
      );
    }

    var subOff = settings.subLang == 'off';
    int? sub;
    final wantS = trackMemory.subtitleFor(f);
    if (wantS != null) {
      if (wantS.off) {
        subOff = true;
      } else if (subStreams.isNotEmpty) {
        final i = TrackMemory.match(
          wantS,
          [for (var k = 0; k < subStreams.length; k++) TrackPick.fromStream(subStreams[k], k)],
          sameFile: sameFile,
        );
        if (i != null) {
          sub = i;
          subOff = false;
        }
      }
    }
    return _TrackPlan(audio, sub, subOff);
  }

  /// media_kit sets phone-grade rendering for every platform: bilinear scaling and no dithering.
  /// On a PC that cuts 10-bit video to the 8-bit output with no dither, which shows as banding
  /// and blocky gradients that crawl during fast motion (dark anime skies, action scenes).
  /// These are cheap on any desktop GPU and close to what a stock mpv setup renders.
  static const _desktopMpv = {
    'dither-depth': 'auto',
    'dither': 'fruit',
    'scale': 'spline36',
    'cscale': 'spline36',
    'dscale': 'mitchell',
    'correct-downscaling': 'yes',
    'linear-downscaling': 'yes',
    'sigmoid-upscaling': 'yes',
    'hdr-compute-peak': 'auto',
    // smooths the flat colour steps (banding) that low-bitrate anime encodes show in skies and
    // gradients; a GPU shader only, so decoding and the software fallback are unaffected
    'deband': 'yes',
  };

  /// For PCs that can't keep up with [_desktopMpv] (Celeron/Pentium laptops on a 4K HDR file):
  /// plain scaling and no per-frame HDR peak measuring. Close to what mpv's "fast" profile does.
  static const _lightMpv = {
    'scale': 'bilinear',
    'cscale': 'bilinear',
    'dscale': 'bilinear',
    'correct-downscaling': 'no',
    'linear-downscaling': 'no',
    'sigmoid-upscaling': 'no',
    'hdr-compute-peak': 'no',
    'dither': 'ordered',
    'deband': 'no',
  };

  /// Once this PC drops frames, every later video this session starts in light mode.
  static bool _lightPc = false;
  int? _drops;

  /// Every 3 s on desktop mpv: if the screen dropped frames steadily, switch to [_lightMpv].
  Future<void> _dropCheck() async {
    final e = _eng;
    if (!_desktop || _lightPc || e == null || e.kind != 'mpv' || !playing || pos < const Duration(seconds: 5)) {
      _drops = null;
      return;
    }
    try {
      final n = int.parse('${await (e.mpv as dynamic).getProperty('frame-drop-count')}');
      final before = _drops;
      _drops = n;
      // a few drops after a seek are normal; ~10 a check is a picture visibly stuttering
      if (before == null || n - before < 10) return;
      _lightPc = true;
      for (final x in _lightMpv.entries) {
        await _prop(e.mpv, x.key, x.value);
      }
      _note('frames dropping: lighter rendering on');
      _showToast('Lighter picture settings for smoother playback');
    } catch (_) {}
  }

  /// Decoder and language options handed to mpv before the file opens.
  /// mpv numbers tracks of each kind from 1, in the same order the server lists them.
  Future<void> _applyMpvSettings(Item f, _TrackPlan plan) async {
    final p = _eng!.mpv as dynamic;
    if (_android) {
      if (_defaultHwdec == null) {
        try {
          _defaultHwdec = '${await p.getProperty('hwdec')}';
        } catch (_) {}
      }
      final hw = _androidHwdec(f) ?? _defaultHwdec;
      if (hw != null && hw.isNotEmpty) await _prop(p, 'hwdec', hw);
    } else {
      // iPhone keeps media_kit's phone-grade rendering, like Android
      if (_desktop) {
        for (final e in {..._desktopMpv, if (_lightPc) ..._lightMpv}.entries) {
          await _prop(p, e.key, e.value);
        }
      }
      // auto-safe: only decoders mpv vouches for (D3D11VA first). Plain "auto" may pick ones
      // that corrupt frames in fast motion on some drivers.
      await _prop(p, 'hwdec', settings.hardwareDecoding ? 'auto-safe' : 'no');
      // media_kit asks for a disk cache, but iOS has no writable default folder for it
      if (Platform.isIOS) await _prop(p, 'cache-on-disk', 'no');
    }
    if (settings.audioLang.isNotEmpty) await _prop(p, 'alang', settings.audioLang);
    if (settings.subLang.isNotEmpty && settings.subLang != 'off') {
      await _prop(p, 'slang', settings.subLang);
    }
    final aid = plan.audio != null ? '${plan.audio! + 1}' : 'auto';
    final subs = subtitleChoices(f.streams);
    final inFile = plan.sub != null && !(plan.sub! < subs.length && subs[plan.sub!].isExternal);
    final sid = inFile ? '${plan.sub! + 1}' : (plan.subOff || plan.sub != null ? 'no' : 'auto');
    await _prop(p, 'aid', aid);
    await _prop(p, 'sid', sid);
    final picture = plan.sub != null && plan.sub! < subs.length && isPictureSub(subs[plan.sub!].codec);
    // mpv draws picture subtitles itself; text stays in the app's own subtitle style
    await _prop(p, 'sub-visibility', picture ? 'yes' : 'no');
    _note('tracks: audio=$aid subtitle=$sid${picture ? ' (picture)' : ''}');
  }

  /// ExoPlayer: describe the file's tracks to the menu, pick the remembered ones.
  /// Returns false when the file has sound that ExoPlayer can't play on this phone.
  Future<bool> _applyExoPlan(ExoEngine e, Item f, _TrackPlan plan) async {
    final audioStreams = f.streams.where((x) => x.type == 'Audio').toList();
    _provideExoTracks(e, f);

    if (audioStreams.isNotEmpty) {
      final info = await e.audioInfo();
      if (!info.selected && settings.androidEngine == 'auto') return false;
      if (plan.audio != null && '${plan.audio}' != e.audioId) {
        await e.setAudioTrack(AudioTrack('${plan.audio}', null, null));
      }
    }

    await _startSubtitle(e, f, plan);
    return true;
  }

  void _provideExoTracks(ExoEngine e, Item f) {
    final audioStreams = f.streams.where((x) => x.type == 'Audio').toList();
    final subStreams = subtitleChoices(f.streams);
    e.provideTracks(
      audio: [
        for (var i = 0; i < audioStreams.length; i++)
          AudioTrack('$i', audioStreams[i].title, audioStreams[i].language),
      ],
      subtitles: [
        for (var i = 0; i < subStreams.length; i++)
          SubtitleTrack('$i', subStreams[i].title, subStreams[i].language),
      ],
    );
  }

  /// The first subtitle in the preferred language among those that pass [where].
  int? _wantedSub(List<StreamInfo> subs, bool Function(StreamInfo) where) {
    final want = settings.subLang.toLowerCase();
    if (want.isEmpty || want == 'off') return null;
    final i = subs.indexWhere((x) {
      final l = (x.language ?? '').toLowerCase();
      return l.isNotEmpty && (l == want || l.startsWith(want) || want.startsWith(l)) && where(x);
    });
    return i < 0 ? null : i;
  }

  /// mpv picks among the subtitles inside the video by itself. One in a file next to it is turned
  /// on here: the remembered one, or the preferred language when the video itself has none in it.
  Future<void> _startFileSub(MpvEngine e, Item f, _TrackPlan plan) async {
    final subs = subtitleChoices(f.streams);
    var ord = plan.sub;
    if (ord == null && !plan.subOff && _wantedSub(subs, (x) => !x.isExternal) == null) {
      ord = _wantedSub(subs, (x) => x.isExternal);
    }
    if (ord == null || ord >= subs.length || !subs[ord].isExternal) return;
    try {
      await e.setSubtitleTrack(SubtitleTrack(MpvEngine.fileSubId(ord), null, null));
    } catch (err) {
      _note('subtitle failed: $err');
    }
  }

  /// What the menu lists. mpv only knows the subtitles inside the video.
  Tracks get _menuTracks {
    if (_eng is! MpvEngine) return tracks;
    final subs = subtitleChoices(_full?.streams ?? const []);
    return Tracks(video: tracks.video, audio: tracks.audio, subtitle: [
      ...tracks.subtitle,
      for (var i = 0; i < subs.length; i++)
        if (subs[i].isExternal) SubtitleTrack(MpvEngine.fileSubId(i), subs[i].title, subs[i].language),
    ]);
  }

  /// Turns on the remembered subtitle, or the first in the preferred language.
  Future<void> _startSubtitle(ExoEngine e, Item f, _TrackPlan plan) async {
    final subStreams = subtitleChoices(f.streams);
    int? sub = plan.sub;
    if (sub == null && !plan.subOff) sub = _wantedSub(subStreams, (x) => !isPictureSub(x.codec));
    if (sub != null && isPictureSub(subStreams[sub].codec)) sub = null; // ExoPlayer can't draw pictures
    if (sub != null) await e.setSubtitleTrack(SubtitleTrack('$sub', null, null));
    _note('tracks: audio=${e.audioId} subtitle=${sub ?? 'off'}');
  }

  /// Downloads a text subtitle from the server and hands it to the engine's overlay.
  Future<void> _loadSubtitle(PlayEngine engine, int? ord) async {
    final e = engine as CueSubtitles;
    if (ord == null) {
      e.setCues(null);
      return;
    }
    final f = _full ?? _item;
    final streams = subtitleChoices(f.streams);
    if (ord < 0 || ord >= streams.length) return;
    final s = streams[ord];
    if (isPictureSub(s.codec)) {
      e.setCues(null); // picture subtitles are handled by switching to mpv, see _chooseSubtitle
      return;
    }
    final url = api.subtitleUrl(f.id, _source?.id ?? f.id, s.index);
    final cues = await fetchSubtitleCues(url);
    // another one may have been picked while this one came
    final now = engine.subtitleId;
    if (_eng == engine && (now == '$ord' || now == MpvEngine.fileSubId(ord))) e.setCues(cues);
  }

  /// The person picked a subtitle in the menu. Text subtitles work in either engine. Picture
  /// subtitles (PGS) need mpv, so on Android the file continues in mpv from the same spot.
  Future<void> _chooseSubtitle(SubtitleTrack t) async {
    final e = _eng;
    if (e == null) return;
    final f = _full ?? _item;
    final streams = subtitleChoices(f.streams);
    int? ord = MpvEngine.fileSubOrd(t.id);
    final n = int.tryParse(t.id);
    if (n != null) ord = e.kind == 'exo' ? n : n - 1; // mpv numbers from 1
    final stream = (ord != null && ord >= 0 && ord < streams.length) ? streams[ord] : null;
    final picture = stream != null && isPictureSub(stream.codec);

    if (e is ExoEngine && picture) {
      if (settings.androidEngine == 'exo') {
        _showToast('Picture subtitles need the mpv engine (Settings, Player engine)');
        return;
      }
      _onSubtitlePicked(ord);
      _forceMpvFor = _item.id;
      _showToast('Switching player to show picture subtitles');
      _open(_place);
      return;
    }
    // the server may first have to take the text out of the file: say the tap was heard
    if (stream != null && (e is ExoEngine || stream.isExternal)) _showToast('Loading subtitles');
    try {
      await e.setSubtitleTrack(t);
    } catch (err) {
      _note('subtitle failed: $err');
      if (mounted) _showToast('The subtitles did not load');
    }
    if (e.kind == 'mpv') {
      await _prop(e.mpv as dynamic, 'sub-visibility', picture ? 'yes' : 'no');
    }
  }

  /// The person picked an audio track in the menu: remember it for this file and series.
  void _onAudioPicked(int ord) {
    final it = _full ?? _item;
    final streams = it.streams.where((x) => x.type == 'Audio').toList();
    final pick = ord < streams.length
        ? TrackPick.fromStream(streams[ord], ord)
        : _pickFromPlayer(ord, true);
    trackMemory.rememberAudio(it, pick);
  }

  /// Same for subtitles; null means "Off".
  void _onSubtitlePicked(int? ord) {
    final it = _full ?? _item;
    if (ord == null) {
      trackMemory.rememberSubtitle(it, TrackPick.subtitlesOff);
      return;
    }
    final streams = subtitleChoices(it.streams);
    final pick = ord < streams.length
        ? TrackPick.fromStream(streams[ord], ord)
        : _pickFromPlayer(ord, false);
    trackMemory.rememberSubtitle(it, pick);
  }

  TrackPick _pickFromPlayer(int ord, bool audio) {
    String? lang, title;
    if (audio) {
      final list = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
      if (ord < list.length) {
        lang = list[ord].language;
        title = list[ord].title;
      }
    } else {
      final list = tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
      if (ord < list.length) {
        lang = list[ord].language;
        title = list[ord].title;
      }
    }
    return TrackPick.fromPlayer(ord, lang, title);
  }

  // ------------------------------------------------------------------ cast

  /// Sends what is playing to [d], then pauses it here so the sound isn't doubled.
  Future<void> _castTo(CastDevice d) async {
    final it = _full ?? _item;
    final start = pos;
    if (d.kind == CastKind.dlna) {
      final src = _source;
      await castService.castDlna(
        d,
        url: api.streamUrl(it.id, sourceId: (src != null && src.id != it.id) ? src.id : null),
        title: it.seriesName != null ? '${it.seriesName} - ${it.name}' : it.name,
        start: start,
        mime: mimeFor(src?.container),
      );
    } else {
      await castService.castJellyfin(d, it.id, start);
    }
    await _eng?.pause();
    _cast.begin(d);
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------------ freeze watchdog

  /// Seeks, opening and similar jumps make the picture pause for a moment on purpose.
  void _quiet(int seconds) {
    _quietUntil = DateTime.now().add(Duration(seconds: seconds));
    _freezeHits = 0;
  }

  /// Every 2 seconds while playing: if the video filter chain has stopped producing frames
  /// (a frozen picture while the clock and sound keep going), kick the decoder.
  Future<void> _freezeCheck() async {
    if (!mounted || !playing || buffering || _eng?.kind != 'mpv' || _cast.active) return;
    if (DateTime.now().isBefore(_quietUntil)) return;
    try {
      final p = _eng!.mpv as dynamic;
      if ('${await p.getProperty('vid')}' == 'no') return await _lostPicture(p);
      if (vw == 0 || vh == 0 || _rate != 1.0 || _boost) return;
      final raw = await p.getProperty('estimated-vf-fps');
      final fps = double.tryParse('$raw');
      if (fps == null) return;
      if (fps < 0.5) {
        _freezeHits++;
        if (_freezeHits >= 3) {
          _freezeHits = 0;
          await _recoverVideo();
        }
      } else {
        _freezeHits = 0;
      }
    } catch (_) {}
  }

  /// mpv drops the video track when the decoder or the drawing could not start, and carries on with
  /// the sound alone on a black screen. Choose the track again, the second time without the hardware.
  Future<void> _lostPicture(dynamic p) async {
    if (_pictureTries >= 2 || !(_full ?? _item).streams.any((s) => s.type == 'Video')) return;
    _pictureTries++;
    _note('no picture, try $_pictureTries');
    if (_pictureTries == 2) await _prop(p, 'hwdec', 'no');
    await _prop(p, 'vid', 'auto');
    _quiet(5);
  }

  /// Step 1: flush the decoder by seeking to where we are. If it freezes again soon after,
  /// move to a more compatible decoder.
  Future<void> _recoverVideo() async {
    final now = DateTime.now();
    _recoveries = now.difference(_lastRecover) < const Duration(seconds: 90) ? _recoveries + 1 : 1;
    _lastRecover = now;
    final p = _eng!.mpv as dynamic;
    _note('video froze, recovery step $_recoveries');
    // iPhone: VideoToolbox is reliable, and copy-back or software decoding can't keep up with 4K
    if (_recoveries >= 2 && !Platform.isIOS) {
      final next = _recoveries == 2 ? (_android ? 'mediacodec-copy' : 'auto-copy') : 'no';
      await _prop(p, 'hwdec', next);
      _note('decoder changed to $next');
    }
    _quiet(5);
    final at = pos;
    await _eng?.seek(at > const Duration(seconds: 1) ? at - const Duration(seconds: 1) : at);
    if (mounted) _showToast('Video recovered');
  }

  Future<void> _setDelay(String prop, double v) async {
    final e = _eng;
    if (e case final CueSubtitles c when prop == 'sub-delay') c.setSubtitleDelay(v);
    if (e is ExoEngine) return; // ExoPlayer has no sound delay setting
    if (e != null) await _prop(e.mpv as dynamic, prop, v.toStringAsFixed(2));
  }

  /// Ask mpv which decoder and codecs are really in use.
  /// Where the seek-bar preview pictures come from, for the diagnostics.
  String get _previewKind {
    final f = _full;
    if (f?.trickplay != null) return 'trickplay';
    if ((f?.chapters ?? const <Chapter>[]).any((c) => (c.imageTag ?? '').isNotEmpty)) {
      return 'chapter pictures';
    }
    return 'none (server has not made preview images for this file)';
  }

  Future<void> _probe() async {
    final e = _eng;
    if (e == null) return;
    if (e.kind == 'exo') {
      if (mounted) {
        final s = e is ExoEngine ? e.stats : '';
        setState(() => decode = 'engine=ExoPlayer (native surface)  $s\nseek preview: $_previewKind');
      }
      return;
    }
    try {
      final p = e.mpv as dynamic;
      final hw = await p.getProperty('hwdec-current');
      final vf = await p.getProperty('video-format');
      final ac = await p.getProperty('audio-codec-name');
      final fps = await p.getProperty('container-fps');
      final dropVo = await p.getProperty('frame-drop-count');
      final dropDec = await p.getProperty('decoder-frame-drop-count');
      if (mounted) {
        setState(() => decode =
            'engine=mpv  hwdec=$hw  video=$vf  audio=$ac  fps=$fps  dropped=$dropVo/$dropDec\nseek preview: $_previewKind'
            '${_videoError.isEmpty ? '' : '\nvideo problem: $_videoError'}${_pictureTries == 0 ? '' : '\npicture restarted: $_pictureTries'}');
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

  /// Fingers or mouse buttons held down, and the mouse resting on the bottom bar: the controls
  /// are in use, so they stay up. The countdown starts when the user lets go.
  final _held = <int>{};
  bool _overBar = false;

  void _release(PointerEvent e) {
    _held.remove(e.pointer);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hide?.cancel();
    if (playing && !buffering && _panel == null && _held.isEmpty && !_overBar) {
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

  /// Play/Pause: the icon changes with the tap, not when the player reports back.
  void _togglePlay() {
    final e = _eng;
    if (e == null) return;
    final want = !playing;
    if (_member) {
      final t = watchTeam.team(widget.team!);
      if (t?.stream == null) return;
      watchTeam.control(t!, want).catchError((_) {
        if (mounted) _showToast('Could not reach ${t.owner.name}');
        watchTeam.refresh();
      });
    }
    setState(() => playing = want);
    want ? e.play() : e.pause();
    _scheduleHide();
  }

  Timer? _tapT; // running = a tap now is the second of a double tap
  int _tapSide = 0;

  /// A tap on the picture. Phones: two on the same side skip 10 s, and each further one 10 s more.
  /// Not onDoubleTap: that recogniser holds every single tap back for 300 ms to see if another comes.
  void _tapVideo(double x, double width) {
    final side = _desktop || _panel != null ? 0 : (x < width * 0.35 ? -1 : (x > width * 0.65 ? 1 : 0));
    final again = side != 0 && side == _tapSide && (_tapT?.isActive ?? false);
    _tapT?.cancel();
    _tapSide = side;
    // Showing the controls is instant. Hiding them waits on the sides only, where the tap may
    // still turn out to be half of a skip.
    final hideLater = side != 0 && showControls && !again;
    _tapT = Timer(const Duration(milliseconds: 300), () {
      if (hideLater && mounted && showControls) _toggleControls();
    });
    if (again) {
      _seekBy(side * 10);
    } else if (!hideLater) {
      _toggleControls();
    }
  }

  void _toggleControls() {
    if (_panel != null) {
      setState(() => _panel = null);
      _keys.requestFocus();
      _scheduleHide();
      return;
    }
    if (!showControls) _syncNotifiers();
    setState(() => showControls = !showControls);
    if (!showControls) _overBar = false; // a removed MouseRegion never reports onExit
    if (showControls) _scheduleHide();
  }

  final _keys = FocusNode(); // the player's own shortcuts

  void _togglePanel(String p) {
    if (!showControls) _syncNotifiers();
    if (_panel == 'team') _keys.requestFocus();
    setState(() {
      _panel = _panel == p ? null : p;
      showControls = true;
    });
    _scheduleHide();
  }

  void _seekBy(int seconds) {
    if (_member) return; // only the owner moves the video
    var t = pos + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (dur > Duration.zero && t > dur) t = dur;
    _seekTo(t, fast: true);
    setState(() => showControls = true);
    _scheduleHide();
  }

  void _setBoost(bool on) {
    if (_boost == on || _member) return;
    _eng?.setRate(on ? 2.0 : _rate);
    setState(() => _boost = on);
    _share();
  }

  void _setRate(double r) {
    setState(() => _rate = r);
    _eng?.setRate(r);
    _share();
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
        _eng?.pause();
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
    lockPortrait(); // straight back to portrait as the player closes, not after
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
    if (deviceControls.available) {
      deviceControls.setVolume(v);
    } else {
      _eng?.setVolume(v * 100);
    }
    _showHud('volume', v);
  }

  void _dragStart(DragStartDetails d, double width) {
    final left = d.localPosition.dx < width / 2;
    // left side = brightness (phones only), right side = volume
    _dragKind = left ? (isPhone ? 'brightness' : null) : 'volume';
    // the volume buttons may have moved it since the last swipe
    if (_dragKind == 'volume' && deviceControls.available) {
      deviceControls.volume().then((v) => _vol = v);
    }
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
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SizedBox(
                  width: 56,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 24, shadows: const [Shadow(color: Colors.black87, blurRadius: 10)]),
                      const SizedBox(height: 10),
                      Container(
                        width: 6,
                        height: MediaQuery.sizeOf(context).height * 0.36,
                        clipBehavior: Clip.antiAlias,
                        alignment: Alignment.bottomCenter,
                        decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(3),
                            boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 8)]),
                        child: FractionallySizedBox(
                          heightFactor: v,
                          widthFactor: 1,
                          child: const ColoredBox(color: Colors.white),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text('${(v * 100).round()}%',
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                              shadows: [Shadow(color: Colors.black87, blurRadius: 10)])),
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
    final t = _member ? _shownTeam : null;
    if (t != null) return 'Watching: ${teamNames(t.watching)}';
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

  /// Phones (and small windows): tighter controls so the picture keeps more of the screen.
  bool get _compact => MediaQuery.sizeOf(context).shortestSide < 600;

  Widget _pillBtn(Widget icon, String tip, VoidCallback onTap, {bool active = false}) {
    final c = _compact;
    return IconButton(
      tooltip: tip,
      onPressed: onTap,
      icon: icon,
      iconSize: c ? 20 : 22,
      // 40 dp still clears the minimum comfortable touch size; 44 on tablets and PCs
      padding: EdgeInsets.all(c ? 8 : 10),
      style: IconButton.styleFrom(
        backgroundColor: active ? Colors.white.withValues(alpha: 0.14) : Colors.transparent,
        foregroundColor: kText1,
        minimumSize: Size.square(c ? 40 : 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _topBar() {
    final c = _compact;
    return Padding(
      padding: c ? const EdgeInsets.fromLTRB(14, 6, 8, 0) : const EdgeInsets.fromLTRB(28, 18, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // taps on the title belong to the picture under it
          Expanded(
              child: IgnorePointer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: display(c ? 18 : 22, weight: 700, width: 85)
                        .copyWith(shadows: const [Shadow(color: Colors.black54, blurRadius: 8)])),
                SizedBox(height: c ? 1 : 4),
                Text(_subline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: c ? 12.5 : 13.5, color: kText2)),
              ],
            ),
          )),
          SizedBox(width: c ? 8 : 12),
          SizedBox(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_shownTeam != null)
                  ListenableBuilder(
                    listenable: watchTeam,
                    builder: (_, __) {
                      final t = _shownTeam;
                      return _pillBtn(
                          Badge(
                            isLabelVisible: t != null && _panel != 'team' && watchTeam.unread(t) > 0,
                            backgroundColor: kAccent,
                            smallSize: 8,
                            // accent while the voice chat is on, as on Home
                            child: Icon(Icons.groups_outlined,
                                color: watchTeam.voice != null ? kAccentText : null),
                          ),
                          'Team chat',
                          () => _togglePanel('team'),
                          active: _panel == 'team');
                    },
                  ),
                if (!_member && _seriesId != null && (_episodes == null || _episodes!.length > 1))
                  _pillBtn(const _StackIcon(), 'Episodes', () {
                    _togglePanel('episodes');
                    if (_panel == 'episodes') _loadEpisodes();
                  },
                      active: _panel == 'episodes'),
                _pillBtn(const Icon(Icons.subtitles_outlined), 'Subtitles and audio',
                    () => _togglePanel('tracks'),
                    active: _panel == 'tracks'),
                if (!_member) ...[
                  _pillBtn(const Icon(Icons.tune), 'Playback', () => _togglePanel('settings'),
                      active: _panel == 'settings'),
                  _pillBtn(const Icon(Icons.desktop_windows_outlined),
                      'Cast to a TV or device', () => _togglePanel('cast'),
                      active: _panel == 'cast' || _cast.active),
                ],
                if (_desktop)
                  _pillBtn(Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
                      'Fullscreen (F)', () => _setFullscreen(!_fullscreen)),
              ],
            ),
          ),
          SizedBox(width: c ? 6 : 10),
          IconButton(
            tooltip: 'Close',
            onPressed: _leave,
            icon: const Icon(Icons.close),
            iconSize: c ? 22 : 24,
            style: IconButton.styleFrom(
              backgroundColor: Colors.transparent,
              foregroundColor: kText1,
              minimumSize: Size.square(44),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
      ),
    );
  }

  Widget _centerControls() {
    final c = _compact;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (!_member) ...[
          IconButton(
              iconSize: c ? 32 : 38,
              icon: const Icon(Icons.replay_10),
              onPressed: () => _seekBy(-10)),
          SizedBox(width: c ? 18 : 26),
        ],
        IconButton.filled(
          iconSize: c ? 36 : 40,
          style: IconButton.styleFrom(
            backgroundColor: kText1,
            foregroundColor: const Color(0xFF0B0B0F),
            minimumSize: Size.square(c ? 60 : 68),
          ),
          tooltip: '${playing ? 'Pause' : 'Play'}${_member ? ' for everyone' : ''}',
          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          onPressed: _togglePlay,
        ),
        if (!_member) ...[
          SizedBox(width: c ? 18 : 26),
          IconButton(
              iconSize: c ? 32 : 38,
              icon: const Icon(Icons.forward_10),
              onPressed: () => _seekBy(10)),
        ],
      ],
    );
  }

  /// Everything drawn over the picture while the controls show. Empty places let taps through.
  Widget _controls() => Stack(
        key: const ValueKey(true),
        fit: StackFit.expand,
        children: [
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  // scrims only at the edges: the middle of the picture stays clean
                  colors: [Color(0x9E000000), Colors.transparent, Colors.transparent, Color(0xC7000000)],
                  stops: [0.0, 0.24, 0.6, 1.0],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _topBar(),
                if (_problem == null) _centerControls(), // the message is in the same place
                MouseRegion(
                  onEnter: (_) {
                    _overBar = true;
                    _scheduleHide();
                  },
                  onExit: (_) {
                    _overBar = false;
                    _scheduleHide();
                  },
                  child: _bottomBar(),
                ),
              ],
            ),
          ),
        ],
      );

  Widget _bottomBar() {
    final c = _compact;
    final timeW = c ? 52.0 : 64.0;
    final timeStyle = T.timecode.copyWith(fontSize: c ? 12.5 : 13.5);
    return Padding(
      padding: c ? const EdgeInsets.fromLTRB(12, 0, 12, 4) : const EdgeInsets.fromLTRB(28, 0, 28, 14),
      child: AnimatedBuilder(
        animation: Listenable.merge([_posN, _durN, _bufN]),
        builder: (context, _) {
          final p = _posN.value, d = _durN.value;
          final rem = d > p ? d - p : Duration.zero;
          return Row(
            children: [
              TimeLabel(fmt(p), minWidth: timeW, style: timeStyle),
              Expanded(
                child: IgnorePointer(
                  ignoring: _member, // only the owner moves the video
                  child: SeekBar(
                    position: p,
                    duration: d,
                    buffered: _bufN.value,
                    itemId: _item.id,
                    trick: _full?.trickplay,
                    chapterStarts: [for (final c in _full?.chapters ?? const <Chapter>[]) c.start],
                    chapters: _full?.chapters ?? const <Chapter>[],
                    onSeek: (t) {
                      _seekTo(t, fast: true);
                      _scheduleHide();
                    },
                  ),
                ),
              ),
              TimeLabel('-${fmt(rem)}', minWidth: timeW, style: timeStyle, end: true),
            ],
          );
        },
      ),
    );
  }

  Widget? _panelWidget() {
    switch (_panel) {
      case 'team':
        final t = _shownTeam;
        if (t == null) return null;
        return PanelShell(
          key: const ValueKey('team'),
          width: 360,
          child: Column(children: [
            // the keyboard leaves a phone little room: then only the messages
            if (MediaQuery.viewInsetsOf(context).bottom == 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  Text(t.watching.length > 1 ? 'Watching: ${teamNames(t.watching)}' : 'Nobody has joined yet',
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: T.caption),
                  if (watchTeam.voiceAllowed) ...[const SizedBox(height: 10), VoiceBar(t)],
                ]),
              ),
            Expanded(child: TeamChat(teamId: t.id, dense: true)),
          ]),
        );
      case 'cast':
        return CastPanel(
          key: const ValueKey('cast'),
          session: _cast,
          onCast: _castTo,
          onStopped: (at) {
            if (at != null && at > Duration.zero) _eng?.seek(at);
            _eng?.play();
            setState(() {});
          },
        );
      case 'tracks':
        return TracksPanel(
          key: const ValueKey('tracks'),
          currentAudioId: _eng?.audioId ?? 'auto',
          currentSubtitleId: _eng?.subtitleId ?? 'auto',
          onSetAudio: (t) => _eng?.setAudioTrack(t),
          onSetSubtitle: _chooseSubtitle,
          tracks: _menuTracks,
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
          onAudioPicked: _onAudioPicked,
          onSubtitlePicked: _onSubtitlePicked,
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
          failed: _episodesFailed,
          onRetry: _loadEpisodes,
          currentId: _item.id,
          onPick: _switchTo,
        );
    }
    return null;
  }

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: kSurface3.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(kRadiusControl),
        ),
        child: Text(text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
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
                    fontSize: 11,
                    color: kText1,
                    height: 1.35,
                    fontFeatures: [FontFeature.tabularFigures()])),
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
    final compact = _compact;
    final panelTop = compact ? 54.0 : 84.0; // just under the top bar
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final waiting = _member && _shownTeam != null && _shownTeam!.stream == null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        // ExoPlayer's picture is a native surface under the Flutter UI: leave it see-through
        backgroundColor: _eng?.kind == 'exo' ? Colors.transparent : Colors.black,
        resizeToAvoidBottomInset: false, // the picture stays; the chat makes room itself
        body: Focus(
          focusNode: _keys,
          autofocus: true,
          onKeyEvent: (node, event) {
            // someone typing in the chat: a space is a space
            if (_panel == 'team' && !node.hasPrimaryFocus && event.logicalKey != LogicalKeyboardKey.escape) {
              return KeyEventResult.ignored;
            }
            if (event is KeyDownEvent) {
              if (event.logicalKey == LogicalKeyboardKey.space) {
                _togglePlay();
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
                  _keys.requestFocus();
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
              onPointerDown: (e) {
                _held.add(e.pointer);
                _scheduleHide();
              },
              onPointerUp: _release,
              onPointerCancel: _release,
              child: Stack(
                fit: StackFit.expand,
                children: [
              GestureDetector(
                // catch touches anywhere, even where nothing else is drawn (controls hidden)
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _tapVideo(d.localPosition.dx, width),
                onLongPressStart: (_) => _setBoost(true),
                onLongPressEnd: (_) => _setBoost(false),
                onLongPressCancel: () => _setBoost(false),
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
                    SizedBox.expand(
                      child: _eng == null
                          ? const ColoredBox(color: Colors.black)
                          : _eng!.buildVideo(
                              context,
                              fit: _fill ? BoxFit.cover : BoxFit.contain,
                              style: style,
                              lift: showControls ? (compact ? 52 : 76) : 0,
                            ),
                    ),
                    if (waiting)
                      Center(
                        child: IgnorePointer(child: _pill('Waiting for ${_shownTeam!.owner.name}…')),
                      )
                    else if (buffering && _problem == null)
                      const Center(
                        child: CircularProgressIndicator(),
                      ),
                    _hudWidget(),
                    if (_toast != null)
                      Center(
                        child: IgnorePointer(child: _pill(_toast!)),
                      ),
                  ],
                ),
              ),
              // The buttons sit beside the video's gesture layer, not inside it: they answer to a
              // tap alone and never wait for its double tap, hold or swipe to be ruled out.
              AnimatedSwitcher(
                duration: Motion.micro,
                layoutBuilder: (now, old) => Stack(fit: StackFit.expand, children: [...old, if (now != null) now]),
                child: !showControls ? const SizedBox.shrink(key: ValueKey(false)) : _controls(),
              ),
              if (_problem case final p?) _problemCard(p),
              Positioned(
                right: 0,
                bottom: showControls ? (compact ? 64 : 92) : (compact ? 16 : 28),
                child: SafeArea(
                  child: ValueListenableBuilder<Segment?>(
                    valueListenable: _segN,
                    builder: (context, seg, _) {
                      if (seg == null || _cast.active || _member) return const SizedBox.shrink();
                      final next = seg.type == 'Outro' ? _nextEpisode() : null;
                      if (next != null) {
                        if (_upNextHidden == '${_item.id}@${seg.start}') return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(right: 24),
                          child: _upNext(next, seg),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.only(right: 24),
                        child: FilledButton.tonal(
                          onPressed: () => _seekTo(seg.end),
                          child: Text(_segLabel(seg.type)),
                        ),
                      );
                    },
                  ),
                ),
              ),
              Positioned(
                left: compact ? 16 : 28,
                bottom: showControls ? (compact ? 64 : 92) : (compact ? 16 : 28),
                child: IgnorePointer(
                  child: SafeArea(
                    child: ValueListenableBuilder<TeamLine?>(
                      valueListenable: _lineN,
                      builder: (_, l, __) => l == null
                          ? const SizedBox.shrink()
                          : ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: math.min(360, width * 0.5)),
                              child: _pill('${l.user?.name ?? 'Someone'}${l.system ? '' : ':'} ${l.text}'),
                            ),
                    ),
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: _cast,
                builder: (context, _) {
                  if (!_cast.active) return const SizedBox.shrink();
                  return IgnorePointer(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.cast_connected, size: 54, color: Colors.white70),
                          const SizedBox(height: 10),
                          Text('Casting to ${_cast.device!.name}',
                              style: const TextStyle(fontSize: 18, color: Colors.white70)),
                        ],
                      ),
                    ),
                  );
                },
              ),
              if (showDiag)
                Positioned(
                  top: compact ? 60 : 84,
                  left: compact ? 12 : 28,
                  child: _diagBox(),
                ),
              AnimatedSwitcher(
                duration: Motion.micro,
                layoutBuilder: (now, old) => Stack(fit: StackFit.expand, children: [...old, if (now != null) now]),
                child: panel == null
                    ? const SizedBox.shrink()
                    : Align(
                          key: ValueKey(_panel),
                          alignment: Alignment.topRight,
                          child: SafeArea(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(8, keyboard > 0 ? 8 : panelTop, compact ? 8 : 20,
                                  (compact ? 8 : 16) + keyboard),
                              child: GestureDetector(
                                // a touch between the panel's rows must not fall through to the video
                                behavior: HitTestBehavior.opaque,
                                onTap: () {},
                                child: panel,
                              ),
                            ),
                          ),
                      ),
              ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Episodes" icon: a stack of cards, drawn to match the phone app's look.
class _StackIcon extends StatelessWidget {
  const _StackIcon();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(24, 24),
      painter: _StackPainter(IconTheme.of(context).color ?? Colors.white),
    );
  }
}

class _StackPainter extends CustomPainter {
  final Color color;
  const _StackPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.34, h * 0.10), Offset(w * 0.66, h * 0.10), paint);
    canvas.drawLine(Offset(w * 0.20, h * 0.26), Offset(w * 0.80, h * 0.26), paint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(w * 0.08, h * 0.40, w * 0.92, h * 0.92),
        Radius.circular(w * 0.16),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_StackPainter old) => old.color != color;
}
