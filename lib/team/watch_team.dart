import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../api/jellyfin_api.dart';
import '../settings.dart';
import 'voice.dart';

/// Someone in a team.
class TeamPerson {
  final String id, name;
  final bool image;
  const TeamPerson(this.id, this.name, this.image);

  static TeamPerson? of(dynamic j) =>
      j is Map ? TeamPerson('${j['id']}', '${j['name']}', j['image'] == true) : null;
  static List<TeamPerson> list(dynamic l) =>
      [for (final j in (l as List?) ?? const []) if (of(j) != null) of(j)!];
}

class TeamLine {
  final int id;
  final TeamPerson? user;
  final String text;
  final bool system; // "joined the watch", "paused"
  TeamLine(Map j)
      : id = (j['id'] as num).toInt(),
        user = TeamPerson.of(j['user']),
        text = '${j['text']}',
        system = j['system'] == true;
}

/// Someone in the team's voice chat. [id] is their place in it, not their account.
class TeamVoiceMember {
  final String id;
  final TeamPerson user;
  final bool muted;
  const TeamVoiceMember(this.id, this.user, this.muted);
}

/// What the team's owner plays now, and where they were at [at] (server time, ms).
class TeamStream {
  final String id;
  final String? itemId; // null when this account may not open it
  final String title, subtitle;
  final bool app; // false: over the admin's size limit for PR1ME
  final double duration, rate;
  double position;
  bool playing;
  int at;
  TeamStream(Map j)
      : id = '${j['id']}',
        itemId = j['allowed'] == true ? j['itemId'] as String? : null,
        title = '${j['title'] ?? ''}',
        subtitle = '${j['subtitle'] ?? ''}',
        app = j['app'] != false,
        duration = (j['duration'] as num?)?.toDouble() ?? 0,
        rate = (j['rate'] as num?)?.toDouble() ?? 1,
        position = (j['position'] as num).toDouble(),
        playing = j['playing'] == true,
        at = (j['at'] as num).toInt();

  bool get canJoin => itemId != null && app;
}

class Team {
  final String id, name;
  final bool isOwner, sharing;
  final TeamPerson owner;
  final List<TeamPerson> members, invited, viewers;
  final List<TeamLine> chat;
  final List<TeamVoiceMember> voice;
  final TeamStream? stream;
  Team(Map j)
      : id = '${j['id']}',
        name = '${j['name']}',
        isOwner = j['isOwner'] == true,
        sharing = j['sharing'] == true,
        owner = TeamPerson.of(j['owner'])!,
        members = TeamPerson.list(j['members']),
        invited = TeamPerson.list(j['invited']),
        viewers = TeamPerson.list(j['viewers']),
        chat = [for (final l in (j['chat'] as List?) ?? const []) TeamLine(l as Map)],
        voice = [
          for (final v in (j['voice'] as List?) ?? const [])
            if (TeamPerson.of((v as Map)['user']) != null)
              TeamVoiceMember('${v['id']}', TeamPerson.of(v['user'])!, v['muted'] == true)
        ],
        stream = j['stream'] is Map ? TeamStream(j['stream'] as Map) : null;

  /// Who is watching now. The owner counts while the video runs.
  List<TeamPerson> get watching =>
      stream == null ? viewers : [owner, ...viewers.where((p) => p.id != owner.id)];
}

class TeamInvite {
  final String id, name;
  final TeamPerson owner;
  TeamInvite(Map j)
      : id = '${j['id']}',
        name = '${j['name']}',
        owner = TeamPerson.of(j['owner'])!;
}

/// Watching together through the server's Watch Team plugin. The server keeps the teams; this
/// holds the last known state, hears about changes over Jellyfin's socket and polls as a fallback.
class WatchTeam extends ChangeNotifier with WidgetsBindingObserver {
  bool installed = false; // the server has the plugin
  bool available = false; // and this person may use it
  bool canHost = false; // plugin 1.2 or later: takes hosts that play the original file
  bool voiceAllowed = false; // the admin left voice chat on
  double maxMbps = 0; // the admin's size limit, 0 = none
  String? me;
  List<Team> teams = [];
  List<TeamInvite> invites = [];

  /// The team whose video this app follows now.
  String? _watching;
  bool _left = false;

  /// Video pages open now: no popups over those.
  final players = ValueNotifier<int>(0);

  /// The voice chat this device is in. It goes on when the video or the team page closes.
  TeamVoice? voice;
  final _notes = StreamController<String>.broadcast();

  /// Things to tell the person that no button asked for ("You left the voice chat.").
  Stream<String> get notes => _notes.stream;

  /// Someone in the team paused (false) or resumed (true) the owner's video.
  final _commands = StreamController<bool>.broadcast();
  Stream<bool> get commands => _commands.stream;

  /// A pause or resume asked for here. Until the owner's player has done it, the server still
  /// tells the old state, which would undo it on this screen for a moment.
  ({String stream, bool play, double position, int at})? _wish;

  int _clock = 0; // server time minus ours, ms
  final Map<String, int> _read = {}; // last chat line seen, by team
  bool _started = false, _away = false, _busy = false, _again = false;
  int _session = 0;
  Timer? _poll, _alive, _reconnect;
  WebSocket? _socket;
  bool _connecting = false;
  int _tries = 0;

  Team? team(String id) => teams.where((t) => t.id == id).firstOrNull;
  Team? get own => teams.where((t) => t.isOwner).firstOrNull;

  /// The own team, when what plays here is shared with somebody.
  Team? get sharingTo {
    final t = own;
    return available && canHost && t != null && t.sharing && t.members.isNotEmpty ? t : null;
  }

  int unread(Team t) => t.chat.where((l) => !l.system && l.user != null && l.user!.id != me && l.id > (_read[t.id] ?? 0)).length;

  bool get news =>
      invites.isNotEmpty || teams.any((t) => (!t.isOwner && (t.stream?.canJoin ?? false)) || unread(t) > 0);

  void markRead(Team t) {
    final last = t.chat.lastOrNull?.id ?? 0;
    if (_read[t.id] == last) return;
    _read[t.id] = last;
    notifyListeners();
  }

  /// Where the owner is right now, in seconds.
  double livePosition(TeamStream s) {
    final p = s.playing
        ? s.position + (DateTime.now().millisecondsSinceEpoch + _clock - s.at) / 1000 * s.rate
        : s.position;
    return s.duration > 1 ? p.clamp(0, s.duration - 0.5).toDouble() : (p < 0 ? 0 : p);
  }

  // ------------------------------------------------------------------ running

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  /// Signed out: forget everything.
  void stop() {
    if (!_started) return;
    _started = false;
    _session++;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    leaveVoice();
    _closeSocket();
    installed = available = canHost = voiceAllowed = _busy = _again = _left = _away = false;
    _watching = me = null;
    _wish = null;
    teams = [];
    invites = [];
    _read.clear();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!Platform.isAndroid && !Platform.isIOS) return; // a minimised window keeps listening
    if (state == AppLifecycleState.resumed) {
      if (!_away) return;
      _away = false;
      refresh();
      final back = _rejoin;
      _rejoin = null;
      if (back != null) joinVoice(back.$1, muted: back.$2).catchError((Object e) => _notes.add(voiceProblem(e)));
    } else if (state == AppLifecycleState.paused) {
      _away = true;
      // the microphone is never open while the app is out of sight; it comes back with the app
      final v = voice;
      if (v != null) {
        _rejoin = (v.team, v.muted);
        leaveVoice();
      }
      _poll?.cancel();
      _closeSocket();
    }
  }

  (String, bool)? _rejoin;

  // ------------------------------------------------------------------ voice

  /// Joins the team's voice chat. Throws when the microphone or the server says no.
  Future<void> joinVoice(String id, {bool muted = false}) async {
    await leaveVoice();
    late final TeamVoice v;
    v = TeamVoice(
      id,
      muted: muted,
      volume: settings.voiceVolume,
      call: (m, p, [body]) => api.plugin(m, '/WatchTeam/$p', body),
      say: _notes.add,
      changed: () {
        if (v.over && voice == v) voice = null;
        notifyListeners();
      },
    );
    voice = v;
    notifyListeners();
    // the others' answers come over the socket
    for (var i = 0; i < 40 && _socket == null && !socketOptional; i++) {
      _reconnect?.cancel();
      _connect();
      await Future.delayed(const Duration(milliseconds: 250));
      if (v.over) return;
    }
    if (_socket == null && !socketOptional) {
      await v.leave();
      throw const VoiceError('No live connection to the server. Please try again.');
    }
    await v.join();
    await refresh();
  }

  /// Tests have no socket.
  @visibleForTesting
  static bool socketOptional = false;

  Future<void> leaveVoice() async {
    final v = voice;
    voice = null;
    await v?.leave();
    if (v != null) await refresh();
  }

  static String voiceProblem(Object e) => switch (e) {
        VoiceError() => e.message,
        PluginError(status: 409) => 'This voice chat is full.',
        PluginError(status: 404) => 'Voice chat is switched off on this server.',
        _ => 'Could not join voice. Please try again.',
      };

  /// Follow [id]'s video (null: stopped). The team sees who is watching.
  void watch(String? id) {
    if (_watching == id) return;
    _left = id == null;
    _watching = id;
    refresh();
  }

  Future<void> refresh() async {
    if (!_started) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    _poll?.cancel();
    final session = _session, left = _left;
    final sent = DateTime.now().millisecondsSinceEpoch;
    try {
      final q = _watching ?? (left ? '00000000-0000-0000-0000-000000000000' : null);
      final query = [if (q != null) 'watching=$q', if (voice?.id != null) 'voice=${voice!.id}'].join('&');
      final j = await api.plugin('GET', '/WatchTeam/State${query.isEmpty ? '' : '?$query'}');
      if (session != _session) return;
      if (j is Map && j['teams'] is List) {
        if (left) _left = false;
        _clock = (j['now'] as num).toInt() - (sent + DateTime.now().millisecondsSinceEpoch) ~/ 2;
        _apply(j);
      }
    } on PluginError catch (e) {
      if (session != _session) return;
      if (e.status == 404 && installed) {
        installed = available = false; // the plugin was removed
        teams = [];
        invites = [];
        _closeSocket();
        notifyListeners();
      }
    } catch (_) {
      // offline: the next poll tries again
    } finally {
      if (session == _session) {
        _busy = false;
        if (_again) {
          _again = false;
          refresh();
        } else {
          _schedule();
        }
      }
    }
  }

  void _apply(Map j) {
    installed = true;
    available = j['hidden'] != true;
    canHost = j['appHosts'] == true;
    voiceAllowed = j['voice'] == true;
    maxMbps = (j['appMaxMbps'] as num?)?.toDouble() ?? 0;
    me = j['me'] as String?;
    teams = [for (final t in j['teams'] as List) if ((t as Map)['owner'] != null) Team(t)];
    invites = [for (final i in (j['invites'] as List?) ?? const []) if ((i as Map)['owner'] != null) TeamInvite(i)];
    for (final t in teams) {
      // line numbers start again when the server restarts
      final s = t.stream, w = _wish;
      if (s != null && w != null && s.id == w.stream) {
        final late = DateTime.now().millisecondsSinceEpoch + _clock - w.at > 2500;
        if (s.playing == w.play || late) {
          _wish = null;
        } else {
          s
            ..playing = w.play
            ..position = w.position
            ..at = w.at;
        }
      }
      if ((_read[t.id] ?? 0) > (t.chat.lastOrNull?.id ?? 0)) _read[t.id] = 0;
    }
    final v = voice;
    if (v != null) v.sync(voiceAllowed ? team(v.team)?.voice.map((m) => m.id) : null);
    if (available) {
      _connect();
    } else {
      _closeSocket();
    }
    notifyListeners();
  }

  /// The socket tells about changes at once; polling only covers for it, faster while it is down.
  void _schedule() {
    _poll?.cancel();
    if (!installed || !available || _away) return; // looked at again when Home reloads
    final active = _watching != null || voice != null || players.value > 0;
    _poll = Timer(Duration(seconds: _socket != null ? 20 : (active ? 2 : 15)), refresh);
  }

  // ------------------------------------------------------------------ socket

  Future<void> _connect() async {
    if (_socket != null || _connecting || _away || (_reconnect?.isActive ?? false)) return;
    _connecting = true;
    final session = _session;
    try {
      final s = await api.openSocket().timeout(const Duration(seconds: 15));
      if (session != _session || _away) {
        s.close();
        return;
      }
      _socket = s;
      s.pingInterval = const Duration(seconds: 20); // a line that went dead unnoticed is opened again
      _tries = 0;
      s.listen(_onMessage, onDone: () => _dropped(s), onError: (_) => _dropped(s));
      refresh(); // whatever changed before the socket was up
    } catch (_) {
      _retry();
    } finally {
      _connecting = false;
    }
  }

  void _dropped(WebSocket s) {
    if (_socket != s) return;
    _socket = null;
    _alive?.cancel();
    _retry();
    _schedule();
  }

  void _retry() {
    if (!_started || _away) return;
    _reconnect?.cancel();
    _reconnect = Timer(Duration(seconds: (5 << _tries).clamp(5, 60)), _connect);
    if (_tries < 4) _tries++;
  }

  void _closeSocket() {
    _reconnect?.cancel();
    _alive?.cancel();
    final s = _socket;
    _socket = null;
    s?.close();
  }

  void _onMessage(dynamic raw) {
    final dynamic m;
    try {
      m = jsonDecode('$raw');
    } catch (_) {
      return;
    }
    if (m is! Map) return;
    final data = m['Data'];
    switch (m['MessageType']) {
      case 'ForceKeepAlive': // the server drops a socket that stays silent this many seconds
        final s = data is num ? data.toInt() : 60;
        _alive?.cancel();
        _alive = Timer.periodic(Duration(seconds: (s ~/ 2).clamp(5, 60)),
            (_) => _socket?.add('{"MessageType":"KeepAlive"}'));
      case 'GeneralCommand':
        if (data is! Map || data['Name'] != 'WatchTeam') return;
        final a = data['Arguments'];
        if (a is Map && a['Voice'] != null) {
          voice?.onSignal('${a['From']}', '${a['To']}', '${a['Voice']}');
        } else {
          refresh();
        }
      case 'Playstate':
        final c = data is Map ? data['Command'] : null;
        if (c == 'Pause' || c == 'Unpause') _commands.add(c == 'Unpause');
    }
  }

  // ------------------------------------------------------------------ actions (throw when refused)

  Future<void> _act(String method, String path, [Object? body]) async {
    try {
      await api.plugin(method, '/WatchTeam/$path', body);
    } finally {
      await refresh();
    }
  }

  Future<void> create(String name) => _act('POST', 'Teams', {'name': name});
  Future<void> delete(String id) => _act('DELETE', 'Teams/$id');
  Future<void> accept(String id) => _act('POST', 'Teams/$id/Accept');
  Future<void> leave(String id) => _act('POST', 'Teams/$id/Leave');
  Future<void> invite(String id, String user) => _act('POST', 'Teams/$id/Invite', {'userId': user});
  Future<void> remove(String id, String user) => _act('POST', 'Teams/$id/Remove', {'userId': user});
  Future<void> setSharing(String id, bool on) => _act('POST', 'Teams/$id/Sharing', {'on': on});
  Future<void> say(String id, String text) => _act('POST', 'Teams/$id/Chat', {'text': text});

  Future<List<TeamPerson>> people() async => TeamPerson.list(await api.plugin('GET', '/WatchTeam/Users'));

  /// Pause or resume for everyone. This screen reacts at once, the owner's player confirms.
  Future<void> control(Team t, bool play) async {
    final s = t.stream;
    if (s != null) {
      s.position = livePosition(s);
      s.at = DateTime.now().millisecondsSinceEpoch + _clock;
      s.playing = play;
      _wish = (stream: s.id, play: play, position: s.position, at: s.at);
      notifyListeners();
    }
    try {
      await api.plugin('POST', '/WatchTeam/Teams/${t.id}/Control', {'playing': play});
    } catch (_) {
      _wish = null;
      rethrow;
    }
  }

  /// The owner's player says what it plays and where it is.
  Future<void> report(String id,
          {required String session,
          required String itemId,
          required double position,
          required bool playing,
          required double rate}) =>
      api.plugin('POST', '/WatchTeam/Teams/$id/Stream', {
        'playSessionId': session,
        'itemId': itemId,
        'position': position,
        'playing': playing,
        'rate': rate,
      });

  Future<void> stopSharing(String id) async {
    try {
      await api.plugin('DELETE', '/WatchTeam/Teams/$id/Stream');
    } catch (_) {} // the server forgets it by itself after 90 s
  }
}

String fmtMbps(double v) => '${v.toStringAsFixed(v % 1 == 0 ? 0 : 1)} Mbps';

final watchTeam = WatchTeam();
