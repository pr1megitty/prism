import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/player/engine.dart';
import 'package:prism/screens/player_screen.dart';
import 'package:prism/screens/team_settings_screen.dart';
import 'package:prism/settings.dart';
import 'package:prism/subtitles/sub_style.dart';
import 'package:prism/team/team_widgets.dart';
import 'package:prism/team/voice.dart';
import 'package:prism/team/watch_team.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Engine implements PlayEngine {
  final _playing = StreamController<bool>.broadcast(sync: true);
  final _buffering = StreamController<bool>.broadcast(sync: true);
  final _position = StreamController<Duration>.broadcast(sync: true);
  final opened = <String>[], seeks = <double>[], rates = <double>[];
  bool on = false;
  void at(double s) => _position.add(Duration(milliseconds: (s * 1000).round()));

  @override
  String get kind => 'exo';
  @override
  bool get opensAtStart => true;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<Duration> get position => _position.stream;
  @override
  Future<void> open(String url,
          {Map<String, String> headers = const {}, Duration start = Duration.zero, int? bitrate}) async =>
      opened.add('${Uri.parse(url).pathSegments[1]}@${start.inSeconds}');
  @override
  Future<void> play() async {
    _buffering.add(false);
    _playing.add(on = true);
  }

  @override
  Future<void> pause() async => _playing.add(on = false);
  @override
  Future<void> seek(Duration to, {bool fast = false}) async => seeks.add(to.inMilliseconds / 1000);
  @override
  Future<void> setRate(double r) async => rates.add(r);
  @override
  Widget buildVideo(BuildContext c, {required BoxFit fit, required SubStyle style, double lift = 0}) =>
      const ColoredBox(color: Colors.black);
  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
        #duration || #buffer || #completed || #tracks || #width || #height || #error || #log => _none(i.memberName),
        _ => i.isMethod ? Future<void>.value() : null,
      };
  dynamic _none(Symbol s) => switch (s) {
        #completed => const Stream<bool>.empty(),
        #tracks => const Stream<Never>.empty(),
        #width || #height => const Stream<int?>.empty(),
        #error || #log => const Stream<String>.empty(),
        _ => const Stream<Duration>.empty(),
      };
}

/// A microphone and calls that only take notes.
class _Voice implements VoiceEngine {
  static final log = <String>[];
  static final peers = <_Peer>[];
  static String? refuse;
  @override
  Future<void> open() async {
    if (refuse != null) throw VoiceError(refuse!);
    log.add('open');
  }

  @override
  void mute(bool on) => log.add('mute $on');
  @override
  Future<void> keepMic() async => log.add('keep');
  @override
  Future<void> close() async => log.add('close');
  static bool iphone = false;
  @override
  bool get endsWithVideo => iphone;
  @override
  set volume(double v) => loud = v;
  static double loud = -1;
  @override
  Future<VoicePeer> peer(List<dynamic> ice) async {
    peers.add(_Peer());
    return peers.last;
  }
}

class _Peer extends VoicePeer {
  bool closed = false;
  String? got;
  VoiceLevels loud = (ours: 0, theirs: 0, mic: null, heard: null);
  @override
  Future<String> offer() async => '{"type":"offer","sdp":"o"}';
  @override
  Future<String> answer(String offer) async {
    got = offer;
    return '{"type":"answer","sdp":"a"}';
  }

  @override
  Future<void> accept(String answer) async => got = answer;
  @override
  Future<VoiceLevels> levels() async => loud;
  @override
  Future<void> close() async => closed = true;
}

/// A server with the plugin, holding one team.
class _Server {
  final calls = <(String, dynamic)>[];
  bool plugin = true, owner = false, member = true, hidden = false, invited = false;
  int streamStatus = 204;
  Map<String, dynamic>? stream;
  List<Map<String, dynamic>> chat = [], voice = [];
  bool voiceOn = true;
  int voiceStatus = 200;
  Map<String, dynamic> config = {
    'HiddenUserIds': 'aa', 'MaxMbps': 10, 'VoiceEnabled': true, 'TurnPassword': 'keep me', 'AppEnabled': true, 'AppMaxMbps': 0 //
  };

  void play(String item, double pos, {bool playing = true}) => stream = {
        'id': 's-$item', 'allowed': true, 'app': true, 'direct': true, 'itemId': item, 'title': 'Film $item', //
        'duration': 5400, 'position': pos, 'playing': playing, 'rate': 1, 'at': DateTime.now().millisecondsSinceEpoch,
      };

  static const anna = {'id': 'a', 'name': 'Anna', 'image': false}, me = {'id': 'u', 'name': 'Me', 'image': false};

  late final client = MockClient((r) async {
    final p = r.url.path;
    http.Response json(Object o, [int s = 200]) => http.Response(jsonEncode(o), s);
    if (p.startsWith('/WatchTeam') || p.startsWith('/Plugins')) {
      if (!plugin) return http.Response('', 404);
      if (r.method != 'GET') calls.add(('${r.method} $p', r.body.isEmpty ? null : jsonDecode(r.body)));
      if (p.endsWith('/Stream') && r.method == 'POST') return http.Response('', streamStatus);
      if (p == '/WatchTeam/Teams/t/Voice') {
        if (voiceStatus != 200) return http.Response('', voiceStatus);
        voice.removeWhere((v) => v['id'] == 'mine');
        final others = [for (final v in voice) v['id']];
        voice.add({'id': 'mine', 'user': me, 'muted': false});
        return json({'peer': 'mine', 'ice': [], 'peers': others});
      }
      if (p.startsWith('/Plugins')) {
        if (r.method == 'GET') return json(config);
        config = jsonDecode(r.body);
      }
      if (p == '/WatchTeam/Admin/Teams') return json([{'id': 't', 'name': 'Us', 'owner': 'Anna', 'members': ['Me'], 'invited': 0, 'live': true}]);
      if (p != '/WatchTeam/State') return http.Response('', 204);
      return json({
        'now': DateTime.now().millisecondsSinceEpoch, 'me': 'u', 'appHosts': true, 'appMaxMbps': 20, 'hidden': hidden, 'voice': voiceOn, //
        'invites': [if (invited) {'id': 'i', 'name': 'Club', 'owner': anna}],
        'teams': [
          if (member && !hidden)
            {
              'id': 't', 'name': 'Us', 'isOwner': owner, 'sharing': true, 'owner': owner ? me : anna, //
              'members': [owner ? anna : me], 'viewers': [me], 'chat': chat, 'stream': stream, 'voice': voice,
            }
        ],
      });
    }
    if (p == '/Users') return json([{'Id': 'AA', 'Name': 'Bob'}, {'Id': 'u', 'Name': 'Me'}]);
    final item = RegExp(r'/Items/(\w+)$').firstMatch(p);
    if (item != null) {
      return json({
        'Id': item[1], 'Name': 'Film ${item[1]}', 'Type': 'Movie', //
        'MediaStreams': [{'Index': 0, 'Type': 'Video', 'Codec': 'h264'}],
      });
    }
    return json({'Items': []});
  });
}

void main() {
  late _Server server;
  late _Engine engine;

  Future<void> settle(WidgetTester t, [int ms = 700]) async {
    for (var i = 0; i < ms; i += 50) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> run(WidgetTester t, Future<void> Function() body) async {
    await http.runWithClient(() async {
      SharedPreferences.setMockInitialValues({});
      await api.load();
      await settings.load();
      api.server = 'http://test';
      api.userId = 'u';
      PlayerScreen.testEngine = engine = _Engine();
      watchTeam.start();
      await watchTeam.refresh();
      await body();
      watchTeam.stop();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 16)); // the socket gives up after 15 s: tests have no network
      PlayerScreen.testEngine = null;
    }, () => server.client);
  }

  Future<void> member(WidgetTester t, String item, int start) async {
    await t.pumpWidget(MaterialApp(
        home: PlayerScreen(item: Item(id: item, name: 'Film', type: 'Movie'), start: Duration(seconds: start), team: 't')));
    await settle(t);
  }

  setUp(() {
    server = _Server();
    _Voice.log.clear();
    _Voice.peers.clear();
    _Voice.refuse = null;
    _Voice.iphone = false;
    TeamVoice.engine = _Voice.new;
    WatchTeam.socketOptional = true;
  });

  testWidgets('voice: join from the player, call who is there, mute, show who talks, leave', (t) async {
    server.play('f1', 100);
    server.voice = [
      {'id': 'annas', 'user': _Server.anna, 'muted': false}
    ];
    await run(t, () async {
      t.view.physicalSize = const Size(800, 360);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await member(t, 'f1', 100);
      expect(find.byIcon(Icons.mic_none_rounded), findsNothing); // voice lives in the team panel only
      await t.tap(find.byTooltip('Team chat'));
      await settle(t);
      await t.tap(find.text('Join voice'));
      await settle(t);
      expect(_Voice.log, ['open', 'mute false', 'keep']);
      final signal = server.calls.lastWhere((c) => c.$1 == 'POST /WatchTeam/Voice/mine/Signal');
      expect(signal.$2['to'], 'annas');
      expect(jsonDecode(signal.$2['data'])['type'], 'offer');
      await watchTeam.voice!.onSignal('annas', 'mine', '{"type":"answer","sdp":"x"}');
      expect(_Voice.peers.single.got, contains('answer'));
      _Voice.peers.single
        ..onState!(true, false)
        ..loud = (ours: 0, theirs: 0.5, mic: null, heard: null);
      await settle(t);
      expect(watchTeam.voice!.talking.value, {'annas'});
      expect(find.text('Leave voice'), findsOneWidget);
      expect(t.takeException(), isNull); // fits a phone on its side
      await t.tap(find.text('Mute'));
      await settle(t);
      expect(_Voice.log.last, 'mute true');
      expect(server.calls.last.$2, {'muted': true});
      expect(engine.on, true); // the film goes on
      await t.tap(find.text('Leave voice'));
      await settle(t);
      expect(_Voice.log.last, 'close');
      expect(_Voice.peers.single.closed, true);
      expect(server.calls.last.$1, 'DELETE /WatchTeam/Voice/mine');
      expect(find.text('Join voice'), findsOneWidget);
    });
  });

  testWidgets('voice: answers a newcomer, drops who left, ends when removed or switched off', (t) async {
    await run(t, () async {
      await watchTeam.joinVoice('t', muted: true);
      expect(_Voice.log, ['open', 'mute true', 'keep']);
      final v = watchTeam.voice!;
      await v.onSignal('new', 'other-device', '{"type":"offer","sdp":"o"}');
      expect(_Voice.peers, isEmpty); // not for this device
      await v.onSignal('new', 'mine', '{"type":"offer","sdp":"o"}');
      final s = server.calls.last;
      expect((s.$1, s.$2['to'], jsonDecode(s.$2['data'])['type']), ('POST /WatchTeam/Voice/mine/Signal', 'new', 'answer'));
      server.voice.add({'id': 'new', 'user': _Server.anna, 'muted': false});
      await watchTeam.refresh();
      expect(_Voice.peers.single.closed, false);
      server.voice.removeLast();
      await watchTeam.refresh();
      expect(_Voice.peers.single.closed, true);
      final said = <String>[];
      final sub = watchTeam.notes.listen(said.add);
      server.voiceOn = false;
      await watchTeam.refresh();
      await t.pump();
      expect(watchTeam.voice, null);
      expect(_Voice.log.last, 'close'); // the microphone is off
      expect(said, ['You left the voice chat.']);
      sub.cancel(); // awaiting it never returns under the fake clock
    });
  });

  testWidgets('voice: calls again until it works, and opens a microphone that went dead', (t) async {
    server.voice = [
      {'id': 'annas', 'user': _Server.anna, 'muted': false}
    ];
    int joins() => server.calls.where((c) => c.$1 == 'POST /WatchTeam/Teams/t/Voice').length;
    await run(t, () async {
      await watchTeam.joinVoice('t', muted: true);
      _Voice.peers.last.onState!(true, false);
      await settle(t, 30000);
      expect(_Voice.peers.length, 1); // all is well: nobody is called again
      _Voice.peers.last.onState!(false, false);
      await settle(t, 16000);
      expect(_Voice.peers.length, 2);
      await settle(t, 120000);
      expect(_Voice.peers.length, greaterThan(4)); // and it does not give up
      _Voice.peers.last.onState!(true, false);
      final n = _Voice.peers.length;
      _Voice.peers.last.loud = (ours: 0, theirs: 0, mic: 5, heard: 9);
      expect(joins(), 1);
      await settle(t, 14000);
      expect(joins(), 2);
      expect(_Voice.peers.length, n + 1);
      expect(watchTeam.voice!.muted, true); // still muted
      expect(_Voice.log.sublist(_Voice.log.length - 3), ['close', 'open', 'mute true']);
      await watchTeam.leaveVoice();
    });
  });

  testWidgets('voice: an iPhone opens the microphone again after a video closed', (t) async {
    _Voice.iphone = true;
    await run(t, () async {
      await watchTeam.joinVoice('t');
      await t.pumpWidget(MaterialApp(home: PlayerScreen(item: Item(id: 'f1', name: 'Film', type: 'Movie'))));
      await settle(t);
      await t.pumpWidget(const SizedBox());
      await settle(t, 2000);
      expect(_Voice.log.sublist(_Voice.log.length - 3), ['close', 'open', 'mute false']);
      expect(watchTeam.voice!.id, 'mine');
      await watchTeam.leaveVoice();
    });
  });

  test('voice: asks for speech to be sent twice, where the device can', () {
    const sdp = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111 63 9\r\na=rtpmap:111 opus/48000/2\r\n'
        'a=fmtp:111 minptime=10;useinbandfec=1\r\na=rtpmap:63 red/48000/2\r\n';
    final out = wantedSound(sdp);
    expect(out, contains('SAVPF 63 111 9\r\n'));
    expect(out, contains('useinbandfec=1;usedtx=1'));
    expect(wantedSound(sdp.replaceAll('red/', 'x/')), contains('SAVPF 111 63 9\r\n'));
  });

  testWidgets('voice: its own volume, kept for next time', (t) async {
    await run(t, () async {
      await t.pumpWidget(MaterialApp(builder: (_, c) => TeamPopup(child: c!), home: const TeamScreen()));
      await settle(t);
      expect(find.text('Voice volume'), findsNothing);
      await t.tap(find.text('Join voice'));
      await settle(t);
      expect(_Voice.loud, 1);
      await t.drag(find.byType(Slider), const Offset(-600, 0));
      await settle(t);
      expect((_Voice.loud, settings.voiceVolume), (0, 0));
      await watchTeam.leaveVoice();
    });
  });

  testWidgets('voice: a blocked microphone or a full chat is explained, and nothing stays open', (t) async {
    await run(t, () async {
      await t.pumpWidget(MaterialApp(builder: (_, c) => TeamPopup(child: c!), home: const TeamScreen()));
      await settle(t);
      _Voice.refuse = 'The microphone is blocked. Allow it for PR1ME in your device’s settings.';
      await t.tap(find.text('Join voice'));
      await settle(t);
      expect(find.textContaining('microphone is blocked'), findsOneWidget);
      expect(watchTeam.voice, null);
      _Voice.refuse = null;
      server.voiceStatus = 409;
      await t.tap(find.text('Join voice'));
      await settle(t, 5000);
      expect(find.text('This voice chat is full.'), findsOneWidget);
      expect(_Voice.log.last, 'close');
      server.voiceOn = false;
      await watchTeam.refresh();
      await settle(t);
      expect(find.text('Join voice'), findsNothing); // the admin switched it off
    });
  });

  testWidgets('a member follows the owner: speed for small gaps, a jump for big ones, pauses, next video', (t) async {
    server.play('f1', 100);
    await run(t, () async {
      await member(t, 'f1', 100);
      expect(engine.opened, ['f1@100']);
      expect(engine.on, true);

      server.play('f1', 100);
      engine.at(99.4);
      await watchTeam.refresh();
      await settle(t);
      expect(engine.rates.last, 1.05); // slightly behind: a little faster
      expect(engine.seeks, isEmpty);

      server.play('f1', 900);
      await watchTeam.refresh();
      await settle(t);
      expect(engine.seeks.single, closeTo(900, 1));

      server.play('f1', 900, playing: false);
      await watchTeam.refresh();
      await settle(t);
      expect(engine.on, false);

      server.play('f2', 5);
      await watchTeam.refresh();
      await settle(t, 1500);
      expect(engine.opened.last, 'f2@5');
    });
  });

  testWidgets('a member can pause for everyone, but not move the video', (t) async {
    server.play('f1', 100);
    await run(t, () async {
      await member(t, 'f1', 100);
      expect(find.byIcon(Icons.forward_10), findsNothing);
      expect(find.byTooltip('Playback'), findsNothing);
      await t.tap(find.byTooltip('Pause for everyone'));
      await settle(t, 100);
      expect(engine.on, false);
      expect(server.calls.last.$1, 'POST /WatchTeam/Teams/t/Control');
      expect(server.calls.last.$2, {'playing': false});
      await settle(t, 1200);
      expect(engine.on, false); // the old "playing" state does not start it again
    });
  });

  testWidgets('the owner stopped, then removed this member', (t) async {
    server.play('f1', 100);
    await run(t, () async {
      await t.pumpWidget(MaterialApp(
          home: Builder(
              builder: (c) => Scaffold(
                  body: TextButton(onPressed: () => joinTeam(Navigator.of(c), 't'), child: const Text('go'))))));
      await t.tap(find.text('go'));
      await settle(t);
      expect(engine.opened, ['f1@100']);
      server.stream = null;
      await watchTeam.refresh();
      await settle(t);
      expect(find.text('Waiting for Anna…'), findsOneWidget);
      expect(engine.on, false);
      server.member = false;
      await watchTeam.refresh();
      await settle(t, 1500);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.text('You are no longer in this team.'), findsOneWidget);
    });
  });

  testWidgets('the owner shares what plays, obeys a pause from the team, and stops on closing', (t) async {
    server.owner = true;
    await run(t, () async {
      Iterable<dynamic> reports() => server.calls.where((c) => c.$1 == 'POST /WatchTeam/Teams/t/Stream').map((c) => c.$2);
      await t.pumpWidget(MaterialApp(home: PlayerScreen(item: Item(id: 'f1', name: 'Film', type: 'Movie'))));
      await settle(t);
      expect(reports().last, containsPair('itemId', 'f1'));
      expect(reports().last, containsPair('playing', true));
      engine.at(42);
      await t.tap(find.byTooltip('Pause'));
      await settle(t);
      expect(reports().last, containsPair('playing', false));
      expect(reports().last, containsPair('position', 42.0));
      expect(find.byTooltip('Team chat'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await settle(t);
      expect(server.calls.last.$1, 'DELETE /WatchTeam/Teams/t/Stream');
    });
  });

  testWidgets('a file over the limit is said once and plays on alone', (t) async {
    server
      ..owner = true
      ..streamStatus = 413;
    await run(t, () async {
      await t.pumpWidget(MaterialApp(home: PlayerScreen(item: Item(id: 'f1', name: 'Film', type: 'Movie'))));
      await settle(t);
      expect(find.text('Too large to share. The limit is 20 Mbps'), findsOneWidget);
      final n = server.calls.length;
      await settle(t, 11000);
      expect(server.calls.length, n);
      expect(engine.on, true);
    });
  });

  testWidgets('chat: a space typed there does not pause the video', (t) async {
    server.play('f1', 100);
    server.chat = [
      {'id': 1, 'user': _Server.anna, 'text': 'Hello all', 'system': false}
    ];
    await run(t, () async {
      t.view.physicalSize = const Size(800, 360); // a phone on its side
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await member(t, 'f1', 100);
      await t.tap(find.byTooltip('Team chat'));
      await settle(t);
      expect(find.text('Hello all'), findsOneWidget);
      expect(watchTeam.news, true); // only the running video is left, the message is read
      expect(watchTeam.unread(watchTeam.teams.single), 0);
      t.view.viewInsets = const FakeViewPadding(bottom: 200);
      await t.showKeyboard(find.byType(TextField));
      await settle(t);
      expect(t.takeException(), isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(t, 100);
      expect(engine.on, true);
      await t.enterText(find.byType(TextField), 'Hi Anna');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await settle(t);
      expect(server.calls.last.$1, 'POST /WatchTeam/Teams/t/Chat');
      expect(server.calls.last.$2, {'text': 'Hi Anna'});
    });
  });

  testWidgets('popup and button only with the plugin, never over a video', (t) async {
    server.play('f1', 100);
    Widget app() => MaterialApp(
        navigatorKey: appNavigator,
        builder: (_, c) => TeamPopup(child: c!),
        home: const Scaffold(body: TeamButton()));
    await run(t, () async {
      await t.pumpWidget(app());
      await settle(t);
      expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
      expect(find.text('Anna is watching'), findsOneWidget);
      await t.tap(find.text('Join'));
      await settle(t, 1500);
      expect(engine.opened, ['f1@100']);
      expect(find.text('Anna is watching'), findsNothing);
    });
    server = _Server()..plugin = false;
    await run(t, () async {
      await t.pumpWidget(app());
      await settle(t);
      expect(find.byIcon(Icons.groups_outlined), findsNothing);
      expect(watchTeam.installed, false);
    });
    server = _Server()..hidden = true;
    await run(t, () async {
      await t.pumpWidget(app());
      await settle(t);
      expect(find.byIcon(Icons.groups_outlined), findsNothing);
      expect(watchTeam.installed, true); // an admin can still switch it back on
    });
  });

  testWidgets('invitation popup and the team page fit a small phone', (t) async {
    server.invited = true;
    await run(t, () async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          navigatorKey: appNavigator, builder: (_, c) => TeamPopup(child: c!), home: const TeamScreen()));
      await settle(t);
      expect(find.text('Anna invited you to Club'), findsOneWidget);
      await t.tap(find.text('Join team').last);
      await settle(t);
      expect(server.calls.first.$1, 'POST /WatchTeam/Teams/i/Accept');
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('admin page changes one setting and keeps the rest', (t) async {
    await run(t, () async {
      t.view.physicalSize = const Size(400, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: TeamSettingsScreen()));
      await settle(t);
      await t.tap(find.text('Watch Team in PR1ME'));
      await settle(t);
      expect(server.config['AppEnabled'], false);
      await t.tap(find.text('Bob')); // was hidden, under another spelling of the id
      await settle(t);
      expect(server.config['HiddenUserIds'], '');
      expect(server.config['TurnPassword'], 'keep me');
      expect(find.textContaining('watching now'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
