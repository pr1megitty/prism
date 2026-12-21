import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/screens/theme_editor_screen.dart';
import 'package:prism/theme.dart';
import 'package:prism/widgets/colour_picker.dart';

void main() {
  testWidgets('picking a colour returns it, cancel returns null', (t) async {
    await t.binding.setSurfaceSize(const Size(1000, 800));
    Color? got;
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: Center(
          child: ColourPickerButton(value: const Color(0xFFA64444), onPicked: (c) => got = c),
        ),
      ),
    ));
    await t.tap(find.byType(ColourPickerButton));
    await t.pumpAndSettle();
    expect(find.text('#A64444'), findsOneWidget);
    // drag the hue to the far left (red), keep saturation/brightness
    await t.tap(find.text('Use colour'));
    await t.pumpAndSettle();
    expect(hexOf(got!), '#A64444');

    got = null;
    await t.tap(find.byType(ColourPickerButton));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(find.byType(AspectRatio)) + const Offset(2, 2)); // near white
    await t.pump();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(got, isNull);
  });

  test('hexOf pads and uppercases', () {
    expect(hexOf(const Color(0xFF0A0B0C)), '#0A0B0C');
  });

  for (final size in const [Size(390, 844), Size(1600, 900)]) {
    testWidgets('theme editor lays out at ${size.width.toInt()} px', (t) async {
      await t.binding.setSurfaceSize(size);
      await t.pumpWidget(MaterialApp(theme: buildTheme(), home: const ThemeEditorScreen()));
      await t.pumpAndSettle();
      expect(find.byType(ColourPickerButton), findsWidgets);
      expect(t.takeException(), isNull);
    });
  }
}
