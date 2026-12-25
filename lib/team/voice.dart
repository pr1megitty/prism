import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// The microphone and the calls. An interface, so tests can talk without a sound card.
abstract class VoiceEngine {
  /// Opens the microphone. Throws [VoiceError] when it can't.
  Future<void> open();
  void mute(bool on);
  Future<VoicePeer> peer(List<dynamic> iceServers);

  /// A new video may take the phone's sound settings back: ask for the microphone's again.
  Future<void> keepMic();
  Future<void> close();
}

abstract class VoicePeer {
  /// true = connected, false = failed.
  void Function(bool ok)? onState;

  /// The full description to send, with all network addresses in it.
  Future<String> offer();
  Future<String> answer(String offer);
  Future<void> accept(String answer);

  /// How loud (ours, theirs) are now, 0 to 1.
  Future<(double, double)> levels();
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
    if (Platform.isIOS) await _apple(AppleAudioCategory.playAndRecord);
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
    final mic = _mic;
    if (mic != null) {
      for (final t in mic.getAudioTracks()) {
        await pc.addTrack(t, mic);
      }
    }
    return p;
  }

  @override
  Future<void> keepMic() async {
    if (Platform.isIOS && _mic != null) await _apple(AppleAudioCategory.playAndRecord);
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

class RtcVoicePeer extends VoicePeer {
  final RTCPeerConnection pc;
  final _gathered = Completer<void>();
  RtcVoicePeer(this.pc) {
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !_gathered.isCompleted) _gathered.complete();
    };
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) onState?.call(true);
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) onState?.call(false);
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
    return jsonEncode((await pc.getLocalDescription() ?? d).toMap());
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
  Future<(double, double)> levels() async {
    var ours = 0.0, theirs = 0.0;
    for (final s in await pc.getStats()) {
      final l = s.values['audioLevel'];
      final v = l is num ? l.toDouble() : double.tryParse('$l') ?? 0;
      if (s.type == 'media-source') ours = v;
      if (s.type == 'inbound-rtp') theirs = v;
    }
    return (ours, theirs);
  }

  @override
  Future<void> close() async {
    onState = null;
    await pc.close();
    await pc.dispose();
  }
}

class _Link {
  VoicePeer? peer;
  final at = DateTime.now();
  bool seen = false, connected = false;
  Timer? timer;
}

/// This device in a team's voice chat. Sound goes straight between the members; the server only
/// passes on the descriptions they need to find each other. Works with the plugin's browser side.
class TeamVoice {
  @visibleForTesting
  static VoiceEngine Function() engine = RtcVoiceEngine.new;

  final String team;
  final Future<dynamic> Function(String method, String path, [Object? body]) call;
  final void Function() changed;
  final void Function(String message) say;
  TeamVoice(this.team, {required this.call, required this.changed, required this.say, this.muted = false});

  final VoiceEngine _engine = engine();
  final Map<String, _Link> _links = {};
  List<dynamic> _ice = const [];
  DateTime _joined = DateTime.now();
  Timer? _meter;
  String? id; // our place in the voice chat, null while connecting
  bool muted;
  bool over = false;

  /// Places in the chat ([id] is ours) where someone speaks now.
  final talking = ValueNotifier<Set<String>>(const {});

  bool connectedTo(String peer) => _links[peer]?.connected ?? false;

  Future<void> join() async {
    try {
      await _engine.open();
      if (over) return await _engine.close(); // left again while the permission question was open
      _engine.mute(muted);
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
      for (final p in j['peers'] as List) {
        _callPeer('$p', 0); // the newcomer always calls, so nobody calls twice
      }
      _meter = Timer.periodic(const Duration(milliseconds: 400), (_) => _measure());
      changed();
    } catch (_) {
      if (!over) await leave();
      rethrow;
    }
  }

  Future<void> leave() async {
    if (over) return;
    over = true;
    _meter?.cancel();
    talking.value = const {};
    final my = id;
    id = null;
    for (final p in [..._links.keys]) {
      _hangUp(p);
    }
    if (my != null) call('DELETE', 'Voice/$my').ignore(); // or the server forgets us after 90 s
    changed();
    await _engine.close();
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
    final l = _links.remove(p);
    l?.timer?.cancel();
    l?.peer?.close().ignore();
  }

  Future<_Link?> _connect(String p) async {
    _hangUp(p);
    final l = _links[p] = _Link();
    final peer = await _engine.peer(_ice);
    if (over || _links[p] != l) {
      peer.close().ignore();
      return null;
    }
    l.peer = peer;
    return l;
  }

  Future<void> _callPeer(String p, int tries) async {
    final l = await _connect(p);
    if (l == null) return;
    void again() {
      if (over || _links[p] != l || l.connected) return;
      if (tries < 2) {
        _callPeer(p, tries + 1);
        return;
      }
      _hangUp(p);
      say('Could not connect voice with someone. Their network may block it.');
    }

    l.peer!.onState = (ok) => _state(p, l, ok, again);
    l.timer = Timer(const Duration(seconds: 15), again);
    try {
      final d = await l.peer!.offer();
      if (_links[p] == l) await call('POST', 'Voice/$id/Signal', {'to': p, 'data': d});
    } catch (e) {
      debugPrint('[prism] voice: $e'); // the timer tries again
    }
  }

  void _state(String p, _Link l, bool ok, [void Function()? failed]) {
    if (_links[p] != l) return;
    l.connected = ok;
    changed();
    if (!ok) failed?.call();
  }

  /// A description from another member, passed on by the server.
  Future<void> onSignal(String from, String to, String data) async {
    if (over || id == null || id != to) return;
    try {
      if ((jsonDecode(data) as Map)['type'] == 'offer') {
        final l = await _connect(from);
        if (l == null) return;
        l.peer!.onState = (ok) => _state(from, l, ok);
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
    if (list == null || (!list.contains(id) && now.difference(_joined).inSeconds > 8)) {
      leave();
      say('You left the voice chat.');
      return;
    }
    for (final e in [..._links.entries]) {
      if (list.contains(e.key)) {
        e.value.seen = true;
      } else if (e.value.seen || now.difference(e.value.at).inSeconds > 15) {
        _hangUp(e.key);
      }
    }
  }

  bool _measuring = false;
  Future<void> _measure() async {
    if (_measuring || over) return;
    _measuring = true;
    try {
      final now = <String>{};
      for (final e in [..._links.entries]) {
        final p = e.value.peer;
        if (p == null || !e.value.connected) continue;
        final (ours, theirs) = await p.levels();
        if (theirs > 0.02) now.add(e.key);
        if (ours > 0.02 && !muted && id != null) now.add(id!);
      }
      if (!over && !setEquals(now, talking.value)) talking.value = now;
    } catch (_) {
      // a call that just ended
    } finally {
      _measuring = false;
    }
  }
}
