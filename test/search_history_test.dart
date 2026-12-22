import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/screens/search_screen.dart';
import 'package:prism/search_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('newest first, no doubles, limited, kept per account', () async {
    SharedPreferences.setMockInitialValues({});
    final h = SearchHistory('a');
    for (var i = 0; i < 20; i++) {
      await h.add('film $i');
    }
    await h.add('  FILM 15 ');
    await h.add('   ');
    expect(h.items.first, 'FILM 15');
    expect(h.items.length, SearchHistory.max);
    expect(h.items, isNot(contains('film 15')));
    final again = SearchHistory('a');
    await again.load();
    expect(again.items, h.items);
    final other = SearchHistory('b');
    await other.load();
    expect(other.items, isEmpty);
  });

  testWidgets('tap searches again, x removes one entry without searching', (t) async {
    SharedPreferences.setMockInitialValues({'searchHistory.u': ['titan', 'penelope']});
    await api.load();
    api.server = 'http://test';
    api.userId = 'u';
    final asked = <String?>[];
    final client = MockClient((r) async {
      asked.add(r.url.queryParameters['SearchTerm']);
      final series = r.url.queryParameters['IncludeItemTypes'] != 'Episode';
      return http.Response(jsonEncode({'Items': [if (series) {'Id': '1', 'Name': 'Result', 'Type': 'Series'}]}), 200);
    });
    Future<List<String>?> stored() async =>
        (await SharedPreferences.getInstance()).getStringList('searchHistory.u');

    await http.runWithClient(() async {
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SearchScreen())));
      await t.pump();
      expect(find.text('Recent searches'), findsOneWidget);

      await t.tap(find.byTooltip('Remove from history').first);
      await t.pump();
      expect(find.text('titan'), findsNothing);
      expect(find.text('penelope'), findsOneWidget);
      expect(asked, isEmpty);
      expect(await stored(), ['penelope']);

      await t.tap(find.text('penelope'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(asked, contains('penelope'));
      expect(find.text('Result'), findsWidgets);
      await t.pump(const Duration(seconds: 3));

      // typing with pauses leaves one entry, the finished search
      await t.tap(find.byIcon(Icons.close));
      await t.pump();
      for (final q in ['att', 'attack']) {
        await t.enterText(find.byType(TextField), q);
        await t.pump(const Duration(milliseconds: 400));
        await t.pump(const Duration(seconds: 3));
      }
      expect(await stored(), ['attack', 'penelope']);

      await t.tap(find.byIcon(Icons.close));
      await t.pump();
      for (var i = 0; i < 2; i++) {
        await t.tap(find.byTooltip('Remove from history').first);
        await t.pump();
      }
      expect(find.text('Find something to watch'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }, () => client);
  });
}
