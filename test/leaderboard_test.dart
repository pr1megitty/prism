import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/screens/leaderboard_screen.dart';
import 'package:prism/widgets/media_widgets.dart';

// The shape GET /WeeklyLeaderboard returns (pr1megitty/jellyfin-weekly-leaderboard).
Map<String, dynamic> board({bool meInTop = false}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  Map<String, dynamic> u(int rank, String name, int secs, {bool live = false}) =>
      {'rank': rank, 'id': 'id$rank', 'name': name, 'seconds': secs, 'live': live, 'image': false};
  return {
    'now': now,
    'resetsAt': now + 3 * 86400000,
    'showLive': true,
    'watchingNow': 1,
    'top': [u(1, 'Alexandria', 40000, live: true), u(2, 'Bo', 30000), u(3, 'Cy', 20000), u(4, 'Dee', 9000), u(5, 'Eve', 5000)],
    'me': {
      'rank': meInTop ? 2 : 9,
      'hidden': false,
      'id': meInTop ? 'id2' : 'me',
      'name': 'Admin',
      'seconds': 1200,
      'live': false,
      'image': false,
      'gap': {'kind': 'behind', 'seconds': 300, 'rank': 8, 'name': 'Hal', 'live': false},
    },
    'champion': {'id': 'id1', 'name': 'Alexandria', 'seconds': 90000},
  };
}

Future<void> pumpBoard(WidgetTester t, Size size, http.Client client) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  api.server = 'https://example.test';
  shellTab.value = 0;
  await http.runWithClient(() async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: LeaderboardScreen(tab: 3))));
    shellTab.value = 3;
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pump();
  }, () => client);
}

void main() {
  for (final size in const [Size(360, 740), Size(1280, 800)]) {
    testWidgets('board renders without overflow at $size', (t) async {
      await pumpBoard(t, size, MockClient((r) async {
        expect(r.url.path, '/WeeklyLeaderboard');
        return http.Response(jsonEncode(board()), 200);
      }));
      expect(find.text('WEEKLY LEADERBOARD'), findsOneWidget);
      expect(find.text('Alexandria'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('5m 00s behind #8'), findsOneWidget);
      expect(find.textContaining('Resets in 2d 23h'), findsOneWidget);
      expect(t.takeException(), isNull);
      shellTab.value = 0; // stops the timers
    });
  }

  testWidgets('me in the top five shows the gap strip', (t) async {
    await pumpBoard(t, const Size(360, 740),
        MockClient((r) async => http.Response(jsonEncode(board(meInTop: true)), 200)));
    expect(find.text('5m 00s to overtake Hal for #8'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    shellTab.value = 0;
  });

  testWidgets('a server without the plugin says so', (t) async {
    await pumpBoard(t, const Size(360, 740), MockClient((r) async => http.Response('', 404)));
    expect(find.textContaining('no Weekly Leaderboard'), findsOneWidget);
    shellTab.value = 0;
  });
}
