import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/player/engine.dart';
import 'package:prism/screens/player_screen.dart';
import 'package:prism/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The player against a phone and a server that can both be broken on purpose.
class Rig {
  final WidgetTester t;
  Rig(this.t);
  MockStreamHandlerEventSink? sink;
  final native = <String>[]; // what the phone's player was asked to do
  final told = <String>[]; // what the server heard about the playback
  bool online = true, opens = true;

  void emit(Map e) => sink!.success(e);
  void state({bool playing = true, bool buffering = false, bool completed = false}) => emit({
        't': 'state', 'playing': playing, 'buffering': buffering, 'completed': completed, //
        'ready': !buffering && !completed, 'dur': 5400000,
      });
  void at(int seconds, {int? loaded}) =>
      emit({'t': 'pos', 'pos': seconds * 1000, 'dur': 5400000, 'buf': (loaded ?? seconds + 40) * 1000});

  Future<void> wait(int seconds) async {
    for (var i = 0; i < seconds * 2; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> run(Future<void> Function() body, {Duration start = const Duration(minutes: 5)}) async {
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('prism/exo'), (c) async {
      final a = c.arguments;
      native.add(c.method == 'open' || c.method == 'seek' ? '${c.method} ${(a as Map)['ms']}' : c.method);
      if (c.method == 'open' && opens) {
        Future.delayed(const Duration(milliseconds: 20), () => state(playing: false));
      }
      return c.method == 'audioTracks' ? [{'index': 0, 'selected': true}] : null;
    });
    m.setMockStreamHandler(
        const EventChannel('prism/exo/events'), MockStreamHandler.inline(onListen: (_, s) {
      sink = s;
    }));
    final client = MockClient((r) async {
      if (!online) throw http.ClientException('no route');
      final p = r.url.path;
      if (p.startsWith('/Sessions/Playing')) {
        told.add('${p.split('/').last} ${(jsonDecode(r.body) as Map)['PositionTicks'] ~/ 10000000}');
      }
      if (p.contains('/Subtitles/')) {
        return http.Response('1\n00:00:00,000 --> 01:30:00,000\nFrom ${r.url.path.split('/')[5]}\n', 200);
      }
      if (p.endsWith('/Items/i')) {
        return http.Response(jsonEncode({
          'Id': 'i', 'Name': 'Film', 'Type': 'Movie',
          'MediaStreams': [
            {'Index': 0, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'ger', 'IsExternal': true},
            {'Index': 1, 'Type': 'Video', 'Codec': 'h264'},
            {'Index': 2, 'Type': 'Audio', 'Codec': 'aac', 'Language': 'eng'},
            {'Index': 3, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'eng'},
          ], //
        }), 200);
      }
      return http.Response('{"Items":[]}', 200);
    });
    await http.runWithClient(() async {
      SharedPreferences.setMockInitialValues({});
      await api.load();
      await settings.load();
      settings.androidEngine = 'exo'; // no real mpv in a test
      settings.subLang = '';
      api.server = 'http://test';
      api.userId = 'u';
      PlayerScreen.testEngine = ExoEngine();
      addTearDown(() => PlayerScreen.testEngine = null);
      await t.pumpWidget(MaterialApp(
          home: PlayerScreen(item: Item(id: 'i', name: 'Film', type: 'Movie'), start: start)));
      await wait(2);
      await body();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 40));
      expect(t.takeException(), isNull);
    }, () => client);
  }
}

void main() {
  testWidgets('leaving while a video still loads keeps the place on the server', (t) async {
    final r = Rig(t)..opens = false;
    await r.run(() => r.wait(12));
    expect(r.told, isEmpty);
  });

  testWidgets('a lost connection says so and goes on at the same place', (t) async {
    final r = Rig(t);
    await r.run(() async {
      r.state();
      r.at(312);
      await r.wait(11);
      expect(r.told, containsAllInOrder(['Playing 300', 'Progress 312']));
      r.online = false;
      r.emit({'t': 'error', 'msg': 'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED: x'});
      await r.wait(10);
      expect(find.text('Connection lost'), findsOneWidget);
      expect(find.byTooltip('Pause'), findsNothing);
      expect(r.native.where((c) => c.startsWith('open')), ['open 300000']);
      r.online = true;
      await r.wait(5);
      expect(r.native.where((c) => c.startsWith('open')), ['open 300000', 'open 312000']);
      expect(r.native.last, 'play');
      expect(find.text('Connection lost'), findsNothing);
      expect(r.told.where((c) => c.startsWith('Playing')).length, 1);
    });
    expect(r.told.last, 'Stopped 312');
  });

  testWidgets('a paused video is still paused when the connection comes back', (t) async {
    final r = Rig(t);
    await r.run(() async {
      r.state(playing: true);
      r.at(400);
      r.state(playing: false);
      await r.wait(1);
      r.native.clear();
      r.emit({'t': 'error', 'msg': 'ERROR_CODE_IO_UNSPECIFIED'});
      await r.wait(4);
      expect(r.native, contains('open 400000'));
      expect(r.native, isNot(contains('play')));
    });
  });

  testWidgets('a video that never loads ends in a message with Try again', (t) async {
    final r = Rig(t);
    await r.run(() async {
      r.opens = false;
      for (var i = 0; i < 4; i++) {
        r.emit({'t': 'error', 'msg': 'ERROR_CODE_IO_BAD_HTTP_STATUS'});
        await r.wait(5);
      }
      expect(find.text('This video didn’t load'), findsOneWidget);
      final before = r.native.length;
      await r.wait(30);
      expect(r.native.length, before, reason: 'no endless retries');
      r.opens = true;
      await t.tap(find.text('Try again'));
      await r.wait(2);
      expect(r.native.sublist(before), containsAllInOrder(['open 300000', 'play']));
      expect(find.text('This video didn’t load'), findsNothing);
    });
  });

  testWidgets('loading that gets nowhere reconnects, slow loading is left alone', (t) async {
    final r = Rig(t);
    await r.run(() async {
      r.state();
      r.at(310);
      r.state(buffering: true);
      for (var i = 0; i < 10; i++) {
        r.at(310, loaded: 311 + i);
        await r.wait(6);
      }
      expect(r.native.where((c) => c.startsWith('open')).length, 1);
      r.online = false;
      await r.wait(18);
      expect(find.text('Connection lost'), findsOneWidget);
      r.online = true;
      await r.wait(5);
      expect(r.native, contains('open 310000'));
    });
  });

  testWidgets('a subtitle file next to the video is in the menu and shows', (t) async {
    final r = Rig(t);
    await r.run(() async {
      await t.tap(find.byTooltip('Subtitles and audio'));
      await r.wait(1);
      await t.tap(find.textContaining('German'));
      await r.wait(1);
      r.at(320);
      await r.wait(1);
      expect(find.text('From 0'), findsOneWidget); // its own number on the server
      await t.tap(find.textContaining('English'));
      await r.wait(2);
      expect(find.text('From 3'), findsOneWidget);
    });
  });

  test('subtitles inside the video keep mpv’s order, files next to it follow', () {
    StreamInfo s(int i, String codec, {bool ext = false}) =>
        StreamInfo(index: i, type: 'Subtitle', codec: codec, isExternal: ext);
    final l = subtitleChoices([
      s(0, 'subrip', ext: true), s(1, 'pgssub', ext: true), s(4, 'ass'), s(5, 'pgssub'), //
    ]);
    expect(l.map((x) => x.index), [4, 5, 0]);
    expect(MpvEngine.fileSubOrd(MpvEngine.fileSubId(2)), 2);
    expect(MpvEngine.fileSubOrd('2'), isNull);
    expect(MpvEngine.fileSubOrd('no'), isNull);
  });
}
