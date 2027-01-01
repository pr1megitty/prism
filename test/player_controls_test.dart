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
  final starts = <Duration>[];
  final seeks = <Duration>[];
  @override
  Duration get durationNow => const Duration(minutes: 90);
  final _position = StreamController<Duration>.broadcast();
  var pauses = 0;

  @override
  String kind = 'exo';
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<Duration> get position => _position.stream;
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
  bool get opensAtStart => true;
  @override
  Future<void> open(String url,
          {Map<String, String> headers = const {}, Duration start = Duration.zero, int? bitrate}) async {
    opened.add(Uri.parse(url).pathSegments[1]);
    starts.add(start);
  }
  @override
  Future<void> play() async {
    _duration.add(const Duration(minutes: 90));
    _buffering.add(false);
    _playing.add(true);
  }

  @override
  Future<void> pause() async => pauses++; // says nothing back: the button must not wait for it
  @override
  Future<void> seek(Duration to, {bool fast = false}) async => seeks.add(to);
  @override
  Widget buildVideo(BuildContext c, {required BoxFit fit, required SubStyle style, double lift = 0}) =>
      const ColoredBox(color: Colors.black);
  @override
  final _FakeMpv mpv = _FakeMpv();
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

class _FakeMpv {
  final sets = <String>[];
  Future<String> getProperty(String k) async => k == 'vid' ? 'no' : '';
  Future<void> setProperty(String k, String v) async => sets.add('$k=$v');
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

  testWidgets('mpv: an end far too early is a lost connection, unless it comes again', (t) async {
    final client = MockClient((r) async => http.Response('{"Items":[]}', 200));
    await http.runWithClient(() async {
      await open(t);
      engine.kind = 'mpv';
      Future<void> endsAt(Duration p) async {
        engine._position.add(p);
        await t.pump();
        engine._completed.add(true);
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 500));
        }
      }

      expect(engine.opened.length, 1);
      await endsAt(const Duration(minutes: 10));
      expect(engine.opened.length, 2);
      expect(engine.starts.last, const Duration(minutes: 10));
      await endsAt(const Duration(minutes: 10, seconds: 1));
      expect(engine.opened.length, 2);
      await endsAt(const Duration(minutes: 89, seconds: 50));
      expect(engine.opened.length, 2);
      await close(t);
    }, () => client);
  });

  testWidgets('mpv: a dropped picture is chosen again, then once without the hardware, then left', (t) async {
    final client = MockClient((r) async => http.Response(
        r.url.path.endsWith('/Items/i')
            ? '{"Id":"i","Name":"Film","Type":"Movie","MediaStreams":[{"Type":"Video","Index":0}]}'
            : '{"Items":[]}',
        200));
    await http.runWithClient(() async {
      await open(t);
      engine.kind = 'mpv';
      Future<void> wait() async {
        for (var i = 0; i < 20; i++) {
          // the quiet time after opening is measured with the real clock
          await t.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
          await t.pump(const Duration(milliseconds: 500));
        }
      }

      await wait();
      expect(engine.mpv.sets, ['vid=auto']);
      await wait();
      expect(engine.mpv.sets, ['vid=auto', 'hwdec=no', 'vid=auto']);
      await wait();
      expect(engine.mpv.sets.length, 3);
      await close(t);
    }, () => client);
  });

  testWidgets('buttons answer to the tap itself, without a double-tap wait', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Pause'));
    await t.pump();
    expect(engine.pauses, 1);
    expect(find.byTooltip('Play'), findsOneWidget); // changed before the engine reported anything

    await t.tap(find.byTooltip('Playback'));
    await t.pump();
    expect(find.text('Speed'), findsOneWidget);
    await close(t);
  });

  testWidgets('quick +10 taps add up, and an old position report does not pull the bar back', (t) async {
    await open(t);
    engine._position.add(const Duration(minutes: 10));
    await t.pump();
    final plus = find.byIcon(Icons.forward_10);
    await t.tap(plus);
    engine._position.add(const Duration(minutes: 10)); // the player has not got there yet
    await t.pump();
    await t.tap(plus);
    await t.pump();
    expect(engine.seeks, const [Duration(minutes: 10, seconds: 10), Duration(minutes: 10, seconds: 20)]);
    expect(t.widget<SeekBar>(bar).position, const Duration(minutes: 10, seconds: 20));
    await t.pump(const Duration(seconds: 2));
    engine._position.add(const Duration(minutes: 5)); // later on, the player is right again
    await t.pump();
    await t.pump();
    expect(t.widget<SeekBar>(bar).position, const Duration(minutes: 5));
    await close(t);
  });

  testWidgets('phones: a tap shows the controls at once, two on a side skip, three skip 20 s', (t) async {
    PlayerScreen.testPhone = true;
    addTearDown(() => PlayerScreen.testPhone = false);
    await open(t);
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 200));
    expect(bar, findsNothing);
    const right = Offset(760, 200);
    await t.tapAt(right);
    await t.pump();
    expect(bar, findsOneWidget);
    expect(engine.seeks, isEmpty);
    await t.tapAt(right);
    await t.tapAt(right);
    await t.pump();
    expect(engine.seeks, const [Duration(seconds: 10), Duration(seconds: 20)]);
    await t.pump(const Duration(milliseconds: 400));
    expect(bar, findsOneWidget);
    await t.tapAt(right); // one tap alone hides them
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 200));
    expect(bar, findsNothing);
    await close(t);
  });

  testWidgets('controls fade 3 seconds after they were last used', (t) async {
    await open(t);
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 200));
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
    await t.pump(const Duration(milliseconds: 200));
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
    await t.pump(const Duration(milliseconds: 200));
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
    await t.pump(const Duration(milliseconds: 200));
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
