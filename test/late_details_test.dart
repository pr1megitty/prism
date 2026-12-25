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

/// The bug: the server's file details came late once, and Android listed no subtitles until the
/// app was restarted.
void main() {
  for (final (how, first, openMs) in [
    ('did not answer', http.Response('', 503), 0),
    ('did not answer and the video opens slowly', http.Response('', 503), 2600),
    ('had not looked into the file yet', http.Response('{"Id":"i","Name":"Film","Type":"Movie"}', 200), 0),
  ]) {
    testWidgets('subtitles appear by themselves when the server $how at first', (t) async {
      final m = t.binding.defaultBinaryMessenger;
      MockStreamHandlerEventSink? sink;
      m.setMockMethodCallHandler(const MethodChannel('prism/exo'), (c) async {
        if (c.method == 'open') {
          Future.delayed(Duration(milliseconds: openMs), () => sink!.success(
              {'t': 'state', 'playing': false, 'buffering': false, 'completed': false, 'ready': true, 'dur': 5400000}));
        }
        return c.method == 'audioTracks' ? [{'index': 0, 'selected': true}] : null;
      });
      m.setMockStreamHandler(const EventChannel('prism/exo/events'),
          MockStreamHandler.inline(onListen: (_, s) {
        sink = s;
      }));
      final details = jsonEncode({
        'Id': 'i', 'Name': 'Film', 'Type': 'Movie', //
        'MediaStreams': [
          {'Index': 0, 'Type': 'Video', 'Codec': 'h264'},
          {'Index': 1, 'Type': 'Audio', 'Codec': 'aac', 'Language': 'jpn'},
          {'Index': 2, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'eng'},
        ],
      });
      var asked = 0;
      final client = MockClient((r) async {
        if (r.url.path.endsWith('/Items/i')) return asked++ == 0 ? first : http.Response(details, 200);
        if (r.url.path.contains('/Subtitles/')) {
          return http.Response('1\n00:00:00,000 --> 00:01:00,000\nHello there\n', 200);
        }
        return http.Response('{"Items":[]}', 200);
      });
      await http.runWithClient(() async {
        SharedPreferences.setMockInitialValues({'sLang': 'eng'});
        await api.load();
        await settings.load();
        api.server = 'http://test';
        api.userId = 'u';
        PlayerScreen.testEngine = ExoEngine();
        addTearDown(() => PlayerScreen.testEngine = null);
        await t.pumpWidget(MaterialApp(home: PlayerScreen(item: Item(id: 'i', name: 'Film', type: 'Movie'))));
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
        await t.tap(find.byTooltip('Subtitles and audio'));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('English'), findsNothing);

        for (var i = 0; i < 30; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(find.textContaining('English'), findsOneWidget);
        expect(find.text('Hello there'), findsOneWidget); // the preferred language came on, too
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 10));
      }, () => client);
    });
  }
}
