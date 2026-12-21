import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/screens/login_screen.dart';
import 'package:prism/widgets/prime_intro.dart';

void main() {
  test('offers the PR1ME server when empty or when the typing matches it', () {
    for (final t in ['', 'h', 'http://j', 'jelly', 'PR1ME', 'pr1me.lol', 'https://jellyfin']) {
      expect(serverSuggestions(t), [kPrimeServer], reason: t);
    }
  });

  test('stays quiet for other servers and once it is filled in', () {
    for (final t in ['http://192.168.1.5:8096', 'myserver.com', kPrimeServer]) {
      expect(serverSuggestions(t), isEmpty, reason: t);
    }
  });

  testWidgets('tapping the suggestion fills in the address', (t) async {
    PrimeIntro.seen = true; // no intro over the form
    t.view.physicalSize = const Size(1200, 2400);
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: LoginScreen()));
    final field = find.byType(TextField).first;
    await t.enterText(field, 'pr1');
    await t.pumpAndSettle();
    expect(find.text('PR1ME server'), findsOneWidget);
    await t.tap(find.text('PR1ME server'));
    await t.pumpAndSettle();
    expect((t.widget(field) as TextField).controller!.text, kPrimeServer);
    expect(find.text('PR1ME server'), findsNothing);
  });
}
