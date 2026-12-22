import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/episodes.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/player/panels.dart';
import 'package:prism/screens/series_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> json(int s, int e, {bool missing = false}) => {
      'Id': 's${s}e$e',
      'Name': 'Part $s-$e',
      'Type': 'Episode',
      'SeriesId': 'show',
      'SeasonId': 'season$s',
      'SeasonName': s == 0 ? 'Specials' : (s == 1 ? 'Season 1' : 'My Show Season $s'),
      'ParentIndexNumber': s,
      'IndexNumber': e,
      'LocationType': missing ? 'Virtual' : 'FileSystem',
    };

List<Item> show(List<Map<String, dynamic>> l) => inWatchingOrder([for (final j in l) Item.fromJson(j)]);

void main() {
  group('totals', () {
    test('sums every season, leaves out specials and missing episodes', () {
      final all = show([
        json(0, 1),
        for (var i = 1; i <= 25; i++) json(1, i),
        for (var i = 1; i <= 12; i++) json(2, i, missing: i > 9),
        json(3, 1, missing: true),
      ]);
      expect(episodeTotals(all), '2 seasons · 34 episodes');
    });

    test('one of each, specials only, nothing, no season data', () {
      expect(episodeTotals(show([json(1, 1)])), '1 season · 1 episode');
      expect(episodeTotals(show([json(0, 1), json(0, 2)])), '2 specials');
      expect(episodeTotals(show([json(1, 1, missing: true)])), '');
      expect(episodeTotals([Item(id: 'x', name: 'x', type: 'Episode')]), '1 episode');
    });
  });

  test('next episode crosses into the following season only', () {
    final all = show([json(4, 1), json(2, 1), json(0, 1), json(1, 2), json(1, 1)]);
    expect([for (final e in all) e.id], ['s1e1', 's1e2', 's2e1', 's4e1', 's0e1']);
    expect(episodeAfter(all, 's1e1')?.id, 's1e2');
    expect(episodeAfter(all, 's1e2')?.id, 's2e1');
    expect(episodeAfter(all, 's2e1'), isNull); // season 3 is not here
    expect(episodeAfter(all, 's4e1'), isNull); // specials don't follow
    expect(episodeAfter(all, 'gone'), isNull);
  });

  group('player episode panel', () {
    late List<String> picked;
    Future<void> pump(WidgetTester t, List<Item>? eps, String current, {bool failed = false, VoidCallback? retry}) =>
        t.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 54, 8, 8),
                child: EpisodesPanel(
                  episodes: eps,
                  failed: failed,
                  onRetry: retry ?? () {},
                  currentId: current,
                  onPick: (e) => picked.add(e.id),
                ),
              ),
            ),
          ),
        ));

    setUp(() => picked = []);
    void phone(WidgetTester t) {
      t.view.physicalSize = const Size(780, 360);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    testWidgets('switches season, marks only the playing episode, picks', (t) async {
      phone(t);
      final all = show([for (var i = 1; i <= 25; i++) json(1, i), json(2, 1), json(2, 2)]);
      await pump(t, all, 's1e20');
      expect(find.text('Playing'), findsOneWidget); // opened scrolled to it
      expect(find.text('E20 · Part 1-20'), findsOneWidget);
      final size = t.getSize(find.byType(PanelShell));

      await t.tap(find.text('Season 1'));
      await t.pumpAndSettle();
      await t.tap(find.text('My Show Season 2').last);
      await t.pumpAndSettle();
      expect(find.text('E1 · Part 2-1'), findsOneWidget);
      expect(find.text('Playing'), findsNothing);
      expect(t.getSize(find.byType(PanelShell)), size); // no jump

      await t.tap(find.text('E2 · Part 2-2'));
      expect(picked, ['s2e2']);
      await pump(t, all, 's2e2');
      expect(find.text('Playing'), findsOneWidget);
      await pump(t, all, 's1e1'); // another episode started: follow it, not the old choice
      expect(find.text('Season 1'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('last episode opens without scrolling past the end; long shows build few rows', (t) async {
      phone(t);
      await pump(t, show([for (var i = 1; i <= 1200; i++) json(1, i)]), 's1e1200');
      final c = t.widget<ListView>(find.byType(ListView)).controller!;
      expect(c.offset, c.position.maxScrollExtent);
      expect(find.text('Playing'), findsOneWidget);
      expect(t.widgetList(find.byType(InkWell)).length, lessThan(20));
    });

    testWidgets('loading, then failed with a retry', (t) async {
      phone(t);
      var retried = 0;
      await pump(t, null, 'x');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await pump(t, null, 'x', failed: true, retry: () => retried++);
      await t.tap(find.byType(OutlinedButton));
      expect(retried, 1);
    });
  });

  testWidgets('series page shows the totals in its header', (t) async {
    SharedPreferences.setMockInitialValues({});
    await api.load();
    api.server = 'http://test';
    api.userId = 'u';
    final client = MockClient((r) async {
      final p = r.url.path;
      final body = p.endsWith('/Items/show')
          ? {'Id': 'show', 'Name': 'My Show', 'Type': 'Series', 'ProductionYear': 2013}
          : p.endsWith('/Seasons')
              ? {'Items': [for (final n in [1, 2]) {'Id': 'season$n', 'Name': 'Season $n', 'Type': 'Season', 'IndexNumber': n}]}
              : p.endsWith('/Episodes')
                  ? {'Items': [for (final e in [json(1, 1), json(1, 2), json(2, 1)])
                      if (r.url.queryParameters['SeasonId'] case final s when s == null || s == e['SeasonId']) e]}
                  : {'Items': []};
      return http.Response(jsonEncode(body), 200);
    });
    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(home: SeriesScreen(item: Item(id: 'show', name: 'My Show', type: 'Series'))));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => client);
    expect(find.text('2013 · 2 seasons · 3 episodes'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
