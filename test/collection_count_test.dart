import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/widgets/media_widgets.dart';

void main() {
  Item item(String type, int? count, {bool played = false}) => Item.fromJson({
        'Id': 'x', 'Name': 'X', 'Type': type, 'ChildCount': count, 'UserData': {'Played': played}, //
      });

  testWidgets('a collection poster shows how many titles it holds, next to the watched tick', (t) async {
    Future<void> show(Item i) =>
        t.pumpWidget(MaterialApp(home: Scaffold(body: Align(child: PosterCard(item: i, width: 144)))));

    await show(item('BoxSet', 3));
    expect(find.text('3'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    await show(item('BoxSet', 128, played: true));
    expect(find.text('128'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(t.takeException(), null);

    // a series counts seasons there, and an empty or unknown count says nothing
    for (final i in [item('Series', 4), item('BoxSet', 0), item('BoxSet', null)]) {
      await show(i);
      expect(find.textContaining(RegExp(r'^\d+$')), findsNothing);
    }
  });
}
