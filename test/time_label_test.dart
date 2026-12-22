import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/player/seek_bar.dart';

void main() {
  testWidgets('the time left stays whole on one line beside the seek bar', (t) async {
    const style = TextStyle(fontSize: 12.5, height: 1);
    await t.pumpWidget(const MaterialApp(
      home: Row(children: [
        TimeLabel('0:07', minWidth: 52, style: style),
        Expanded(child: SizedBox()),
        TimeLabel('-1:29:20', minWidth: 52, style: style, end: true),
      ]),
    ));
    expect(t.takeException(), isNull);
    final size = t.getSize(find.text('-1:29:20'));
    expect(size.height, lessThan(20)); // two lines would be 25
    expect(size.width, greaterThanOrEqualTo(8 * 12.5)); // the test font is square: nothing cut off
  });
}
