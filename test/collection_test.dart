import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/screens/collection_screen.dart';
import 'package:prism/screens/search_screen.dart';
import 'package:prism/seerr/seerr_client.dart';
import 'package:prism/seerr/seerr_widgets.dart';
import 'package:prism/widgets/media_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map film(String id, String name, String? date, {bool seen = false, int at = 0}) => {
      'Id': id, 'Name': name, 'Type': 'Movie', 'PremiereDate': date,
      'ProductionYear': date == null ? null : int.parse(date.substring(0, 4)),
      'RunTimeTicks': 72000000000, 'Genres': ['Fantasy', if (id == '1') 'War'],
      'UserData': {'Played': seen, 'PlaybackPositionTicks': at}, //
    };

void main() {
  final films = [
    film('4', 'Undated', null),
    film('3', 'A third', '2025-12-16T00:00:00Z'),
    film('1', 'C first', '2009-12-15T00:00:00Z', seen: true),
    film('2', 'B second', '2022-12-13T00:00:00Z'),
  ];
  final set = {'Id': 's', 'Name': 'The Set', 'Type': 'BoxSet', 'ChildCount': 4, 'Overview': 'About the set. ' * 30};

  Future<void> connect() async {
    SharedPreferences.setMockInitialValues({'server': 'http://t', 'token': 'x', 'userId': 'u'});
    await api.load();
    seerr.baseUrl = 'http://s';
    seerr.cookie = 'c';
  }

  final asked = <int>[];
  int? refused;
  final client = MockClient((r) async {
    final q = r.url.queryParameters;
    Object body = {'Items': []};
    if (r.url.host == 's') {
      if (r.method == 'POST') {
        final id = (jsonDecode(r.body) as Map)['mediaId'] as int;
        asked.add(id);
        if (id == refused) return http.Response('{"message": "Movie Quota exceeded."}', 409);
        return http.Response('{}', 201);
      }
      body = r.url.path.contains('/movie/')
          // as the real Seerr answers
          ? {'id': 1, 'title': 'Star Wars', 'collection': {'id': 9, 'name': 'Star Wars Collection', 'posterPath': '/p.jpg'}}
          : r.url.path.contains('/collection/')
          ? {
              'id': 9, 'name': 'Star Wars Collection', 'overview': 'Far away.',
              'parts': [
                {'id': 3, 'title': 'Unannounced', 'releaseDate': '', if (asked.contains(3)) 'mediaInfo': {'status': 2}},
                {'id': 2, 'title': 'Empire', 'releaseDate': '1980-05-20', 'mediaInfo': {'status': 5}},
                {'id': 1, 'title': 'Star Wars', 'releaseDate': '1977-05-25', if (asked.contains(1) && refused != 1) 'mediaInfo': {'status': 2}},
              ], //
            }
          : {
              'results': [
                {'id': 1, 'mediaType': 'movie', 'title': 'Star Wars', 'releaseDate': '1977-05-25'},
                {'id': 2, 'mediaType': 'movie', 'title': 'Empire', 'mediaInfo': {'status': 5}},
                {'id': 7, 'mediaType': 'person', 'name': 'Someone'},
                for (var i = 20; i < 40; i++) {'id': i, 'mediaType': 'tv', 'name': 'Show $i'},
              ],
            };
    } else if (r.url.path.endsWith('/Items/s')) {
      body = set;
    } else if (q['ParentId'] == 's') {
      body = {'Items': films};
    } else if (q['IncludeItemTypes'] == 'Episode') {
      body = {'Items': [{'Id': 'e', 'Name': 'Pilot', 'Type': 'Episode', 'SeriesName': 'Show'}]};
    } else if (q['SearchTerm'] != null) {
      body = {'Items': [for (var i = 0; i < 30; i++) film('m$i', 'Movie $i', '2000-01-01'), set]};
    }
    return http.Response(jsonEncode(body), 200);
  });

  test('a collection is in release order, and Play goes on where you are', () {
    final l = JellyfinApi.byRelease([for (final f in films) Item.fromJson(Map<String, dynamic>.from(f))]);
    expect(l.map((i) => i.id), ['1', '2', '3', '4']);
    expect(nextInCollection(l)!.id, '2');
    final half = Item.fromJson(Map<String, dynamic>.from(film('3', 'x', '2025-01-01', at: 9000000000)));
    expect(nextInCollection([...l, half]), half);
    expect(nextInCollection([l.first])!.id, '1');
    expect(nextInCollection([]), isNull);
    expect(yearSpan([2025, null, 2009]), '2009 to 2025');
    expect(yearSpan([1999, 1999]), '1999');
    expect(yearSpan([null]), isNull);
  });

  for (final size in const [Size(360, 780), Size(780, 360), Size(1280, 720), Size(2000, 1050)]) {
    testWidgets('collection page fits ${size.width.round()} x ${size.height.round()}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await http.runWithClient(() async {
        await connect();
        await t.pumpWidget(MaterialApp(
            home: CollectionScreen(item: Item.fromJson(Map<String, dynamic>.from(set)))));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        if (size.height < 500) await t.drag(find.byType(CustomScrollView), const Offset(0, -300));
        await t.pump();
        expect(find.text('4 titles'), findsOneWidget);
        expect(find.text('2009 to 2025'), findsOneWidget);
        expect(find.text('1 of 4 watched'), findsOneWidget);
        expect(find.text('Play B second'), findsOneWidget);
        await t.drag(find.byType(CustomScrollView), const Offset(0, -900));
        await t.pump();
        final x = [for (final n in ['C first', 'B second', 'A third']) t.getTopLeft(find.text(n).last)];
        expect(x[0].dy < x[1].dy || x[0].dx < x[1].dx, true);
        expect(x[1].dy < x[2].dy || x[1].dx < x[2].dx, true);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 25));
      }, () => client);
    });
  }

  testWidgets('search rows go sideways and Seerr collections open', (t) async {
    t.view.physicalSize = const Size(1400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await http.runWithClient(() async {
      await connect();
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SearchScreen())));
      await t.enterText(find.byType(TextField), 'star wars');
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(SideRow), findsNWidgets(4)); // movies, collections, episodes, Seerr
      expect(find.text('The Set'), findsOneWidget);
      expect(find.text('Someone'), findsNothing);
      expect(t.getTopLeft(find.text('Movie 0')).dy, t.getTopLeft(find.text('Movie 5')).dy);

      // a mouse gets an arrow only towards what is hidden
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: t.getCenter(find.text('Movie 1')));
      await t.pump();
      await mouse.moveTo(t.getCenter(find.text('Movie 2')));
      await t.pump();
      expect(find.byTooltip('Back'), findsNothing);
      await t.tap(find.byTooltip('More'));
      await t.pumpAndSettle();
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.text('Movie 0'), findsNothing);
      await mouse.removePointer();

      // the real Seerr's search has no collections: it comes from the films, once, after the first
      final seerrRow = [for (final c in t.widgetList<SeerrCard>(find.byType(SeerrCard))) c.item.title];
      expect(seerrRow.take(3), ['Star Wars', 'Star Wars Collection', 'Show 20']);
      await t.tap(find.text('Star Wars Collection'));
      await t.pumpAndSettle();
      expect(find.byType(SeerrCollectionScreen), findsOneWidget);
      expect(find.text('1 of 3 on your server'), findsOneWidget);
      expect([for (final c in t.widgetList<SeerrCard>(find.descendant(
              of: find.byType(SeerrCollectionScreen), matching: find.byType(SeerrCard)))) c.item.title],
          ['Star Wars', 'Empire', 'Unannounced']);

      // the whole collection at once: what is on the server is left out, one refusal stops nothing
      refused = 1;
      await t.tap(find.text('Request the other 2'));
      await t.pumpAndSettle();
      expect(asked, isEmpty, reason: 'asks first');
      await t.tap(find.text('Request'));
      await t.pumpAndSettle();
      expect(asked, [1, 3]);
      expect(find.text('Requested 1 of 2. Movie Quota exceeded.'), findsOneWidget);
      refused = null;
      asked.remove(1);
      await t.tap(find.text('Request the other 1'));
      await t.pumpAndSettle();
      await t.tap(find.text('Request'));
      await t.pumpAndSettle();
      expect(asked, [3, 1]);
      expect(find.textContaining('Request the other'), findsNothing); // nothing left to ask for
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 25));
    }, () => client);
  });

  testWidgets('a scrolled row stays off the menu beside it', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const menu = Color(0xFF00FF00), card = Color(0xFFFF0000);
    final shot = GlobalKey();
    await t.pumpWidget(MaterialApp(
      home: RepaintBoundary(
        key: shot,
        child: Row(children: [
          Container(width: 200, color: menu),
          Expanded(
            // a page too short to scroll doesn't clip its rows
            child: ListView(children: [
              SideRow(
                title: 'Row',
                itemCount: 30,
                itemBuilder: (_, __) => Container(width: 130, color: card),
              ),
            ]),
          ),
        ]),
      ),
    ));
    await t.drag(find.byType(SideRow), const Offset(-300, 0));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      final img = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final px = (await img.toByteData())!;
      final y = t.getCenter(find.byType(SideRow)).dy.round();
      var red = 0;
      for (var x = 0; x < img.width; x++) {
        final isRed = px.getUint8((y * img.width + x) * 4) == 255;
        if (x < 200) expect(isRed, isFalse, reason: 'card drawn over the menu at $x');
        if (isRed) red++;
      }
      expect(red, greaterThan(500));
      img.dispose();
    });
  });
}
