import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
  Stream<bool> get completed => const Stream.empty();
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
}
