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

/// A server with the plugin, holding one team.
class _Server {
  final calls = <(String, dynamic)>[];
  bool plugin = true, owner = false, member = true, hidden = false, invited = false;
  int streamStatus = 204;
  Map<String, dynamic>? stream;
  List<Map<String, dynamic>> chat = [];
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
      if (p.startsWith('/Plugins')) {
        if (r.method == 'GET') return json(config);
        config = jsonDecode(r.body);
      }
      if (p == '/WatchTeam/Admin/Teams') return json([{'id': 't', 'name': 'Us', 'owner': 'Anna', 'members': ['Me'], 'invited': 0, 'live': true}]);
      if (p != '/WatchTeam/State') return http.Response('', 204);
      return json({
        'now': DateTime.now().millisecondsSinceEpoch, 'me': 'u', 'appHosts': true, 'appMaxMbps': 20, 'hidden': hidden, //
        'invites': [if (invited) {'id': 'i', 'name': 'Club', 'owner': anna}],
        'teams': [
          if (member && !hidden)
            {
              'id': 't', 'name': 'Us', 'isOwner': owner, 'sharing': true, 'owner': owner ? me : anna, //
              'members': [owner ? anna : me], 'viewers': [me], 'chat': chat, 'stream': stream,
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

  setUp(() => server = _Server());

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
