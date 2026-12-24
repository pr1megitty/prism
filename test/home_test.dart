import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/screens/document_page.dart';
import 'package:prism/screens/home_screen.dart';
import 'package:prism/widgets/media_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Home keeps its cards while it reloads, and comes back after the server was away', (t) async {
    var up = false, film = 'First';
    final client = MockClient((r) async {
      await Future.delayed(const Duration(milliseconds: 500));
      if (!up) throw http.ClientException('no route');
      if (r.url.path.startsWith('/Branding')) return http.Response('{"CustomCss":""}', 200);
      if (r.url.path.endsWith('/Resume')) {
        return http.Response(jsonEncode({'Items': [{'Id': '1', 'Name': film, 'Type': 'Movie'}]}), 200);
      }
      return http.Response('{"Items":[]}', 200);
    });
    await http.runWithClient(() async {
      SharedPreferences.setMockInitialValues({'server': 'http://t', 'token': 'x', 'userId': 'u'});
      await api.load();
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: HomeScreen())));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Home didn’t load'), findsOneWidget);
      up = true;
      await t.tap(find.text('Try again'));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 600));
      }
      expect(find.text('First'), findsOneWidget);

      film = 'Second';
      libraryChanged.value++; // coming back from the player
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      expect(find.text('First'), findsOneWidget, reason: 'no dark gap while loading');
      await t.pump(const Duration(milliseconds: 600));
      await t.pump();
      expect(find.text('Second'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }, () => client);
  });

  for (final (asset, line) in [
    ('PRIVACY.md', 'What stays on your device'),
    ('LICENCES.md', 'Read every licence in full'),
  ]) {
    testWidgets('$asset opens inside the app', (t) async {
      t.view.physicalSize = const Size(1200, 6000);
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        await t.pumpWidget(MaterialApp(home: Scaffold(body: DocumentPage(asset, fullTexts: true))));
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await t.pump();
      expect(find.text(line), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
