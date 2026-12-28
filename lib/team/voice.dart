import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// The microphone and the calls. An interface, so tests can talk without a sound card.
abstract class VoiceEngine {
  /// Opens the microphone. Throws [VoiceError] when it can't.
  Future<void> open();
  void mute(bool on);
  Future<VoicePeer> peer(List<dynamic> iceServers);

  /// A new video started: iPhones may have taken the sound settings back, and Windows would turn the
  /// movie down as it does for phone calls.
  Future<void> keepMic();

  /// iPhone: closing a video switches the whole app's sound off, the microphone with it.
  bool get endsWithVideo;

  /// How loud the others are: 0 = silent, 1 = as sent, 2 = twice that. The movie is not touched.
  set volume(double v);
  Future<void> close();
}

/// [ours] and [theirs]: how loud now, 0 to 1. [mic] and [heard] keep growing while sound really
/// comes from the microphone and goes to the speaker; null when the device does not say.
typedef VoiceLevels = ({double ours, double theirs, double? mic, double? heard});

abstract class VoicePeer {
  /// The connection changed. [failed]: it will not come back by itself.
  void Function(bool connected, bool failed)? onState;

  /// The full description to send, with all network addresses in it.
  Future<String> offer();
  Future<String> answer(String offer);
  Future<void> accept(String answer);

  Future<VoiceLevels> levels();
  Future<void> close();
}

class VoiceError implements Exception {
  final String message;
  const VoiceError(this.message);
  @override
  String toString() => message;
}

class RtcVoiceEngine implements VoiceEngine {
  MediaStream? _mic;
  final _theirs = <MediaStreamTrack>{};
  double _volume = 1;

  // The movie's sound stays as it is. The usual "phone call" mode would make it thin and quiet, and
  // turn Bluetooth headphones down to call quality.
  static final _android = AndroidAudioConfiguration(
    manageAudioFocus: false,
    androidAudioMode: AndroidAudioMode.normal,
    androidAudioStreamType: AndroidAudioStreamType.music,
    androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
    androidAudioAttributesContentType: AndroidAudioAttributesContentType.speech,
  );

  static Future<void> _apple(AppleAudioCategory c) => Helper.setAppleAudioConfiguration(AppleAudioConfiguration(
        appleAudioCategory: c,
        appleAudioCategoryOptions: c == AppleAudioCategory.playback
            ? {}
            : {
                AppleAudioCategoryOption.mixWithOthers,
                AppleAudioCategoryOption.defaultToSpeaker,
                AppleAudioCategoryOption.allowBluetoothA2DP,
                AppleAudioCategoryOption.allowAirPlay,
              },
        appleAudioMode: AppleAudioMode.default_,
      ));

  @override
  Future<void> open() async {
    if (Platform.isAndroid) {
      await WebRTC.initialize(options: {'androidAudioConfiguration': _android.toMap()});
      await Helper.setAndroidAudioConfiguration(_android);
    }
    if (Platform.isIOS) {
      await WebRTC.initialize();
      try {
        final ok = await const MethodChannel('prism/device').invokeMethod<bool>('plainVoiceSound');
        if (ok != true) debugPrint('[prism] voice: iPhone call sound could not be switched off');
      } catch (_) {}
      await _apple(AppleAudioCategory.playAndRecord);
    }
    try {
      _mic = await navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
        'video': false,
      });
    } catch (e) {
      await close();
      final denied = RegExp('NotAllowed|denied|permission', caseSensitive: false).hasMatch('$e');
      throw VoiceError(denied
          ? 'The microphone is blocked. Allow it for PR1ME in your device’s settings.'
          : 'No microphone was found.');
    }
    if (_mic!.getAudioTracks().isEmpty) {
      await close();
      throw const VoiceError('No microphone was found.');
    }
  }

  @override
  void mute(bool on) {
    for (final t in _mic?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !on;
    }
  }

  @override
  Future<VoicePeer> peer(List<dynamic> iceServers) async {
    final pc = await createPeerConnection({'iceServers': iceServers, 'sdpSemantics': 'unified-plan'});
    final p = RtcVoicePeer(pc);
    pc.onTrack = (e) {
      _theirs.add(e.track);
      p.onClose = () => _theirs.remove(e.track);
      _setVolume(e.track);
    };
    final mic = _mic;
    if (mic != null) {
      for (final t in mic.getAudioTracks()) {
        await pc.addTrack(t, mic);
      }
    }
    return p;
  }

  // even steps for the ear: half the slider sounds about half as loud
  void _setVolume(MediaStreamTrack t) => Helper.setVolume(_volume < 1 ? _volume * _volume : _volume, t).ignore();

  @override
  set volume(double v) {
    _volume = v;
    _theirs.forEach(_setVolume);
  }

  @override
  bool get endsWithVideo => Platform.isIOS;

  @override
  Future<void> keepMic() async {
    if (_mic == null) return;
    if (Platform.isIOS) await _apple(AppleAudioCategory.playAndRecord);
    if (Platform.isWindows) {
      await Future.delayed(const Duration(seconds: 1)); // the movie's sound has to be there already
      try {
        await const MethodChannel('prism/device').invokeMethod('keepMovieLoud');
      } catch (_) {}
    }
  }

  @override
  Future<void> close() async {
    final mic = _mic;
    _mic = null;
    if (mic != null) {
      for (final t in mic.getTracks()) {
        await t.stop();
      }
      await mic.dispose();
    }
    if (Platform.isIOS) await _apple(AppleAudioCategory.playback);
  }
}

/// How we ask the others to send: next to nothing while they are silent, so the movie gets the
/// network, and every bit of speech twice ("red"), so a lost packet leaves no gap. The browsers do the same.
String wantedSound(String sdp) {
  final dtx = sdp.replaceAll('useinbandfec=1', 'useinbandfec=1;usedtx=1');
  final red = RegExp(r'^a=rtpmap:(\d+) red/48000', multiLine: true).firstMatch(dtx)?.group(1);
  if (red == null) return dtx;
  return dtx.replaceFirstMapped(RegExp(r'^(m=audio \S+ \S+)([ \d]*)', multiLine: true),
      (m) => '${m[1]} $red${m[2]!.replaceFirst(RegExp(' $red(?= |\$)'), '')}');
}

class RtcVoicePeer extends VoicePeer {
  final RTCPeerConnection pc;
  final _gathered = Completer<void>();
  void Function()? onClose;
  RtcVoicePeer(this.pc) {
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !_gathered.isCompleted) _gathered.complete();
    };
    pc.onConnectionState = (s) {
      onState?.call(s == RTCPeerConnectionState.RTCPeerConnectionStateConnected,
          s == RTCPeerConnectionState.RTCPeerConnectionStateFailed);
    };
  }

  static const _audioOnly = {
    'mandatory': {'OfferToReceiveAudio': true, 'OfferToReceiveVideo': false},
    'optional': [],
  };

  /// Waits for the network addresses and sends everything as one message, so nothing can arrive
  /// out of order (the browsers do the same).
  Future<String> _describe(RTCSessionDescription d) async {
    await pc.setLocalDescription(d);
    await _gathered.future.timeout(const Duration(milliseconds: 2500), onTimeout: () {});
    final full = await pc.getLocalDescription() ?? d;
    return jsonEncode({'type': full.type, 'sdp': wantedSound(full.sdp ?? '')});
  }

  Future<void> _remote(String data) {
    final j = jsonDecode(data) as Map;
    return pc.setRemoteDescription(RTCSessionDescription('${j['sdp']}', '${j['type']}'));
  }

  @override
  Future<String> offer() async => _describe(await pc.createOffer(_audioOnly));

  @override
  Future<String> answer(String offer) async {
    await _remote(offer);
    return _describe(await pc.createAnswer(_audioOnly));
  }

  @override
  Future<void> accept(String answer) async {
    if (pc.signalingState == RTCSignalingState.RTCSignalingStateHaveLocalOffer) await _remote(answer);
  }

  @override
  Future<VoiceLevels> levels() async {
    var ours = 0.0, theirs = 0.0;
    double? mic, heard;
    double? n(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v');
    for (final s in await pc.getStats()) {
      if (s.type == 'media-source') {
        ours = n(s.values['audioLevel']) ?? 0;
        mic = n(s.values['totalSamplesDuration']);
      } else if (s.type == 'inbound-rtp') {
        theirs = n(s.values['audioLevel']) ?? 0;
        heard = n(s.values['totalSamplesReceived']);
      }
    }
    return (ours: ours, theirs: theirs, mic: mic, heard: heard);
  }

  @override
  Future<void> close() async {
    onState = null;
    onClose?.call();
    await pc.close();
    await pc.dispose();
  }
}

class _Link {
  VoicePeer? peer;
  final at = DateTime.now();
  bool seen = false, connected = false;
}

/// Someone we should hear but don't, and when to call them (again).
class _Lost {
  int next; // see TeamVoice._now
  int tries = 0;
  _Lost(this.next);
}

/// Who talks, and whether anyone looks at it now.
class _Talking extends ValueNotifier<Set<String>> {
  _Talking() : super(const {});
  bool get shown => hasListeners;
}

/// This device in a team's voice chat. Sound goes straight between the members; the server only
/// passes on the descriptions they need to find each other. Works with the plugin's browser side.
///
/// It repairs itself: a lost connection is called again for as long as both are in the chat, and a
/// microphone or speaker that went dead is opened again.
class TeamVoice {
  @visibleForTesting
  static VoiceEngine Function() engine = RtcVoiceEngine.new;

  final String team;
  final Future<dynamic> Function(String method, String path, [Object? body]) call;
  final void Function() changed;
  final void Function(String message) say;
  TeamVoice(this.team,
      {required this.call, required this.changed, required this.say, this.muted = false, double volume = 1}) {
    _engine.volume = volume;
  }

  final VoiceEngine _engine = engine();
  final Map<String, _Link> _links = {};
  final Map<String, _Lost> _lost = {};
  Set<String> _calls = {}; // who we called: we call them again too
  Set<String> _members = {};
  List<dynamic> _ice = const [];
  DateTime _joined = DateTime.now();
  Timer? _meter;
  int _beats = 0;
  int get _now => _beats * 400; // ms in this voice chat
  String? id; // our place in the voice chat, null while connecting
  bool muted;
  bool over = false;

  final _talking = _Talking();

  /// Places in the chat ([id] is ours) where someone speaks now. Only kept up while somebody listens.
  ValueNotifier<Set<String>> get talking => _talking;

  bool connectedTo(String peer) => _links[peer]?.connected ?? false;

  set volume(double v) => _engine.volume = v;

  Future<void> join() async {
    try {
      await _engine.open();
      if (over) return await _engine.close(); // left again while the permission question was open
      _engine.mute(muted);
      await _enter();
      if (over) return;
      _meter = Timer.periodic(const Duration(milliseconds: 400), (_) => _beat());
      keepMic();
    } catch (_) {
      if (!over) await leave();
      rethrow;
    }
  }

  Future<void> _enter() async {
    final j = await call('POST', 'Teams/$team/Voice') as Map;
    final my = '${j['peer']}';
    if (over) {
      call('DELETE', 'Voice/$my').ignore();
      return;
    }
    id = my;
    _joined = DateTime.now();
    _ice = (j['ice'] as List?) ?? const [];
    if (muted) _tellMuted();
    _members = {for (final p in j['peers'] as List) '$p'};
    _calls = {..._members}; // the newcomer always calls, so nobody calls twice
    _members.forEach(_callPeer);
    changed();
  }

  Future<void> leave() async {
    if (over) return;
    over = true;
    _meter?.cancel();
    _talking.value = const {};
    final my = id;
    id = null;
    _hangUpAll();
    if (my != null) call('DELETE', 'Voice/$my').ignore(); // or the server forgets us after 90 s
    changed();
    await _engine.close();
  }

  bool _restarting = false;
  int _restartAfter = 0;
  int _restarts = 0;

  /// Opens the microphone and all connections again, as leaving and joining would.
  Future<void> restart() async {
    if (over || id == null || _restarting) return;
    _restarting = true;
    // a device that stays dead is tried less and less often
    _restartAfter = _now + (15000 << _restarts.clamp(0, 5));
    _restarts++;
    debugPrint('[prism] voice: restarting');
    final old = id;
    id = null;
    _hangUpAll();
    changed();
    try {
      await _engine.close();
      if (over) return;
      await _engine.open();
      if (over) return await _engine.close();
      _engine.mute(muted);
      await _enter(); // the server replaces this device's old place
    } catch (e) {
      debugPrint('[prism] voice: $e');
      call('DELETE', 'Voice/$old').ignore();
      if (!over) {
        await leave();
        say(e is VoiceError ? e.message : 'Voice stopped. Join again to talk.');
      }
    } finally {
      _restarting = false;
    }
  }

  /// A video closed.
  Future<void> videoClosed() async {
    if (!_engine.endsWithVideo) return;
    await Future.delayed(const Duration(milliseconds: 700)); // the player lets go of the sound last
    await restart();
  }

  void toggleMute() {
    muted = !muted;
    _engine.mute(muted);
    if (id != null) _tellMuted();
    changed();
  }

  void _tellMuted() => call('POST', 'Voice/$id/Muted', {'muted': muted}).ignore();

  Future<void> keepMic() => _engine.keepMic();

  void _hangUp(String p) {
    _links.remove(p)?.peer?.close().ignore();
    _lost.remove(p);
  }

  void _hangUpAll() {
    [..._links.keys].forEach(_hangUp);
    _lost.clear();
    _frozen.clear();
  }

  Future<_Link?> _connect(String p) async {
    _links.remove(p)?.peer?.close().ignore();
    final l = _links[p] = _Link();
    final peer = await _engine.peer(_ice);
    if (over || _links[p] != l) {
      peer.close().ignore();
      return null;
    }
    l.peer = peer;
    peer.onState = (connected, failed) {
      if (_links[p] != l) return;
      if (connected) _lost.remove(p);
      if (failed && _calls.contains(p)) _lost[p]?.next = _now; // no use waiting
      if (l.connected == connected) return;
      l.connected = connected;
      changed();
    };
    return l;
  }

  Future<void> _callPeer(String p) async {
    try {
      final l = await _connect(p);
      if (l == null) return;
      final d = await l.peer!.offer();
      if (_links[p] == l) await call('POST', 'Voice/$id/Signal', {'to': p, 'data': d});
    } catch (e) {
      debugPrint('[prism] voice: $e'); // called again later
    }
  }

  /// Calls everyone we have lost. The one who called first does it; the other only steps in when
  /// that takes too long, so two calls don't cross.
  void _callLost() {
    for (final p in _members) {
      if (p == id || connectedTo(p)) continue;
      final wait = _calls.contains(p) ? 12000 : 35000;
      final l = _lost[p] ??= _Lost(_now + wait);
      if (_now < l.next) continue;
      l.tries++;
      l.next = _now + wait * (l.tries < 3 ? 1 : 2);
      if (l.tries == 3) say('Could not connect voice with someone. Still trying.');
      _callPeer(p);
    }
  }

  /// A description from another member, passed on by the server.
  Future<void> onSignal(String from, String to, String data) async {
    if (over || id == null || id != to) return;
    try {
      if ((jsonDecode(data) as Map)['type'] == 'offer') {
        _lost.remove(from); // the wait starts again
        final l = await _connect(from);
        if (l == null) return;
        final d = await l.peer!.answer(data);
        if (_links[from] == l) await call('POST', 'Voice/$id/Signal', {'to': from, 'data': d});
      } else {
        await _links[from]?.peer?.accept(data);
      }
    } catch (e) {
      debugPrint('[prism] voice: $e');
    }
  }

  /// The server's list decides who may be connected, so someone removed from the team is cut off.
  void sync(Iterable<String>? list) {
    if (over || id == null) return;
    final now = DateTime.now();
    if (list == null) {
      leave();
      say('You left the voice chat.');
      return;
    }
    _members = {...list};
    if (!_members.contains(id)) {
      // the server lost our place: it restarted, or could not hear from us for a while
      if (now.difference(_joined).inSeconds > 8) restart();
      return;
    }
    for (final e in [..._links.entries]) {
      if (_members.contains(e.key)) {
        e.value.seen = true;
      } else if (e.value.seen || now.difference(e.value.at).inSeconds > 15) {
        _hangUp(e.key);
      }
    }
    _lost.removeWhere((p, _) => !_members.contains(p));
  }

  /// Every 0.4 s, but asking the calls for numbers is work: often only while the names are on screen.
  void _beat() {
    _beats++;
    if (over || id == null) return;
    if (_beats % 5 == 0) _callLost();
    if (_talking.shown || _beats % 8 == 0) _measure();
  }

  // what stopped growing, and since when
  final Map<String, (double, int)> _frozen = {};

  /// True when [v] has not moved for a while although it did before.
  bool _dead(String what, double? v) {
    if (v == null || v <= 0) return false;
    final was = _frozen[what];
    if (was == null || was.$1 != v) {
      _frozen[what] = (v, _now);
      return false;
    }
    return _now - was.$2 > 6000;
  }

  bool _measuring = false;
  Future<void> _measure() async {
    if (_measuring || over) return;
    _measuring = true;
    try {
      final now = <String>{};
      var dead = false;
      for (final e in [..._links.entries]) {
        final p = e.value.peer;
        if (p == null || !e.value.connected) continue;
        final v = await p.levels();
        if (_links[e.key] != e.value) continue;
        if (v.theirs > 0.02) now.add(e.key);
        if (v.ours > 0.02 && !muted && id != null) now.add(id!);
        final mic = _dead('mic ${e.key}', v.mic), heard = _dead('heard ${e.key}', v.heard);
        dead = dead || mic || heard;
      }
      if (over || id == null) return;
      if (dead && _now >= _restartAfter) {
        restart();
      } else if (!dead && _now - _restartAfter > 120000) {
        _restarts = 0;
      }
      if (_talking.shown && !setEquals(now, _talking.value)) _talking.value = now;
    } catch (_) {
      // a call that just ended
    } finally {
      _measuring = false;
    }
  }
}
