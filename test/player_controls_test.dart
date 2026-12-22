import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:media_kit/media_kit.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/player/engine.dart';
import 'package:prism/player/seek_bar.dart';
import 'package:prism/subtitles/sub_style.dart';
import 'package:prism/screens/player_screen.dart';
import 'package:prism/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Plays "a 90 minute video" without a decoder.
class _FakeEngine implements PlayEngine {
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final opened = <String>[];
  final seeks = <Duration>[];

  @override
  String get kind => 'exo';
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<Duration> get position => const Stream.empty();
  @override
  Stream<Duration> get buffer => const Stream.empty();
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<Tracks> get tracks => const Stream.empty();
  @override
  Stream<int?> get width => const Stream.empty();
  @override
  Stream<int?> get height => const Stream.empty();
  @override
  Stream<String> get error => const Stream.empty();
  @override
  Stream<String> get log => const Stream.empty();
  @override
  Future<void> open(String url, {Map<String, String> headers = const {}}) async =>
      opened.add(Uri.parse(url).pathSegments[1]);
  @override
  Future<void> play() async {
    _duration.add(const Duration(minutes: 90));
    _buffering.add(false);
    _playing.add(true);
  }

  @override
  Future<void> seek(Duration to) async => seeks.add(to);
  @override
  Widget buildVideo(BuildContext c, {required BoxFit fit, required SubStyle style, double lift = 0}) =>
      const ColoredBox(color: Colors.black);
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

void main() {
  late _FakeEngine engine;
  final bar = find.byType(SeekBar); // only on screen while the controls show

  Future<void> open(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({});
    await api.load();
    await settings.load();
    PlayerScreen.testEngine = engine = _FakeEngine();
    addTearDown(() => PlayerScreen.testEngine = null);
    await t.pumpWidget(MaterialApp(home: PlayerScreen(item: Item(id: 'i', name: 'Film', type: 'Movie'))));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(bar, findsOneWidget);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  }

  testWidgets('controls fade 3 seconds after they were last used', (t) async {
    await open(t);
    await t.pump(const Duration(seconds: 4));
    expect(bar, findsNothing);
    await close(t);
  });

  testWidgets('holding the seek bar keeps the controls, letting go starts the countdown', (t) async {
    await open(t);
    final g = await t.startGesture(t.getCenter(bar));
    await g.moveBy(const Offset(40, 0));
    await g.moveBy(const Offset(40, 0));
    await t.pump(const Duration(seconds: 10));
    engine._playing.add(true); // the player reporting in must not start the countdown
    await t.pump(const Duration(seconds: 10));
    expect(bar, findsOneWidget);
    expect(engine.seeks, isEmpty);

    await g.up();
    await t.pump();
    expect(engine.seeks, hasLength(1));
    await t.pump(const Duration(seconds: 2));
    expect(bar, findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(bar, findsNothing);
    await close(t);
  });

  testWidgets('controls still fade when a seek makes the video buffer', (t) async {
    await open(t);
    await t.tapAt(t.getCenter(bar));
    engine._buffering.add(true);
    engine._playing.add(true);
    await t.pump(const Duration(seconds: 5));
    expect(bar, findsOneWidget);
    engine._buffering.add(false);
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    expect(bar, findsNothing);
    await close(t);
  });

  testWidgets('a mouse resting on the seek bar keeps the controls until it leaves', (t) async {
    await open(t);
    final m = await t.createGesture(kind: PointerDeviceKind.mouse);
    await m.addPointer(location: Offset.zero);
    await m.moveTo(t.getCenter(bar));
    await t.pump(const Duration(seconds: 10));
    expect(bar, findsOneWidget);
    await m.moveTo(const Offset(20, 200));
    await t.pump(const Duration(seconds: 4));
    expect(bar, findsNothing);
    await m.removePointer();
    await close(t);
  });

  testWidgets('episode list: retry after a failure, pick from another season, roll into the next', (t) async {
    Map<String, dynamic> ep(int s, int e) => {
          'Id': 's${s}e$e', 'Name': 'Part $s-$e', 'Type': 'Episode', 'SeriesId': 'show', //
          'SeasonId': 'season$s', 'SeasonName': 'Season $s', 'ParentIndexNumber': s, 'IndexNumber': e,
        };
    final all = [ep(1, 1), ep(1, 2), ep(2, 1), ep(2, 2)];
    var broken = true;
    final client = MockClient((r) async {
      final p = r.url.pathSegments;
      if (p.last == 'Episodes') {
        return broken ? http.Response('', 500) : http.Response(jsonEncode({'Items': all}), 200);
      }
      final hit = all.where((e) => e['Id'] == p.last);
      return http.Response(jsonEncode(hit.isEmpty ? {'Items': []} : hit.first), 200);
    });
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    t.view.physicalSize = const Size(1200, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await http.runWithClient(() async {
      SharedPreferences.setMockInitialValues({});
      await api.load();
      await settings.load();
      api.server = 'http://test';
      api.userId = 'u';
      PlayerScreen.testEngine = engine = _FakeEngine();
      addTearDown(() => PlayerScreen.testEngine = null);
      await t.pumpWidget(MaterialApp(home: PlayerScreen(item: Item.fromJson(ep(1, 1)))));
      await settle();
      await t.tap(find.byTooltip('Episodes'));
      await settle();
      broken = false;
      await t.tap(find.textContaining('Try again'));
      await settle();
      expect(find.text('Playing'), findsOneWidget);

      await t.tap(find.text('Season 1'));
      await settle();
      await t.tap(find.text('Season 2').last);
      await settle();
      expect(find.text('Playing'), findsNothing);
      expect(bar, findsOneWidget); // the controls stay while choosing
      await t.tap(find.text('E1 · Part 2-1'));
      await settle();
      expect(engine.opened, ['s1e1', 's2e1']);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: PlayerScreen(item: Item.fromJson(ep(1, 2)))));
      await settle();
      engine._completed.add(true);
      await settle();
      expect(engine.opened.last, 's2e1');
      await close(t);
    }, () => client);
  });
}
