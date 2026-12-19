import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/player/engine.dart';
import 'package:prism/screens/leaderboard_screen.dart';
import 'package:prism/subtitles/sub_style.dart';

void main() {
  test('old saved styles map to a height; new ones round-trip', () {
    expect(SubStyle.fromJson({'position': 'higher'}).lift, 0.15);
    expect(SubStyle.fromJson({'position': 'bottom'}).lift, 0.03);
    final s = SubStyle.fromJson(const SubStyle(scale: 1.6, lift: 0.3).toJson());
    expect(s.scale, 1.6);
    expect(s.lift, 0.3);
    expect(const SubStyle(lift: 0.3).toJson()['position'], 'higher'); // older apps still get something close
    expect(SubStyle.fromJson({'scale': 9, 'lift': 3}).lift, SubStyle.maxLift);
  });

  testWidgets('changing the height moves the subtitle (the Windows bug)', (t) async {
    Future<double> bottomAt(double lift) async {
      await t.pumpWidget(MaterialApp(
        home: SizedBox(width: 800, height: 400, child: subtitleOverlay('Hello', SubStyle(lift: lift), 0)),
      ));
      return t.getBottomLeft(find.text('Hello')).dy;
    }

    final low = await bottomAt(0.03);
    final high = await bottomAt(0.40);
    // the page fills the 600 dp test screen: 37% of it higher
    expect(low - high, closeTo(600 * 0.37, 1));
  });

  test('leaderboard durations read like the web board', () {
    expect(leaderDur(12), '12s');
    expect(leaderDur(249), '4m 09s');
    expect(leaderDur(3900), '1h 05m');
  });
}
