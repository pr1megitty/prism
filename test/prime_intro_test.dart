import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/widgets/prime_intro.dart';

Widget _app({bool reduceMotion = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduceMotion),
        child: const PrimeIntro(child: Text('form')),
      ),
    );

bool _overlay(WidgetTester t) => find.byType(GestureDetector).evaluate().isNotEmpty;

/// The intro waits a frame and a 300 ms beat, then runs 2.5 s.
Future<void> _playThrough(WidgetTester t) async {
  await t.pump(); // first frame
  await t.pump(const Duration(milliseconds: 350)); // start beat
  await t.pump(); // controller begins ticking
  await t.pump(const Duration(milliseconds: 2600));
  await t.pump();
}

void main() {
  setUp(() => PrimeIntro.seen = false);

  testWidgets('plays once, clears itself, and not again until sign-out', (t) async {
    await t.pumpWidget(_app());
    expect(_overlay(t), isTrue);
    expect(find.text('form'), findsOneWidget); // form laid out underneath
    await _playThrough(t);
    expect(_overlay(t), isFalse);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app());
    expect(_overlay(t), isFalse);

    PrimeIntro.seen = false; // what sign-out does
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app());
    expect(_overlay(t), isTrue);
    await _playThrough(t);
  });

  testWidgets('tap skips', (t) async {
    await t.pumpWidget(_app());
    await t.pump(const Duration(milliseconds: 300));
    await t.tapAt(const Offset(200, 400));
    await t.pump();
    expect(_overlay(t), isFalse);
  });

  testWidgets('reduced motion goes straight to the form', (t) async {
    await t.pumpWidget(_app(reduceMotion: true));
    expect(_overlay(t), isFalse);
    expect(find.text('form'), findsOneWidget);
  });
}
