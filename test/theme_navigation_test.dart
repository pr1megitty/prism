import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/main.dart';
import 'package:prism/screens/theme_editor_screen.dart';
import 'package:prism/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A page that paints with the global accent, like the app's own widgets do.
class _Probe extends StatelessWidget {
  const _Probe();
  @override
  Widget build(BuildContext context) =>
      Scaffold(body: ColoredBox(color: kAccent, child: const Text('probe page')));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    palette = Palette.defaults;
  });

  testWidgets('a theme change keeps the open page and repaints it', (t) async {
    await t.binding.setSurfaceSize(const Size(1200, 900));
    await t.pumpWidget(const PrismApp());
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const _Probe()));
    await t.pumpAndSettle();
    expect(find.text('probe page'), findsOneWidget);

    const red = Color(0xFFFF5A5F);
    palette = customPalette(
        accent: red, bgMode: 'solid', bg: const Color(0xFF09090C), gradFrom: const Color(0xFF18181F),
        gradTo: const Color(0xFF09090C), glowFollowsAccent: true, glow: red, glowStrength: 0,
        glass: 0.05, radius: 12);
    paletteVersion.value++;
    await t.pumpAndSettle();

    expect(find.text('probe page'), findsOneWidget, reason: 'the page must not be thrown away');
    final box = t.widget<ColoredBox>(
        find.ancestor(of: find.text('probe page'), matching: find.byType(ColoredBox)).first);
    expect(box.color, red, reason: 'widgets reading the palette must repaint');
  });

  testWidgets('opening Customize stays on Customize', (t) async {
    await t.binding.setSurfaceSize(const Size(1200, 900));
    await t.pumpWidget(const PrismApp());
    t.state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const ThemeEditorScreen()));
    await t.pumpAndSettle(); // the editor applies its preview after the first frame
    expect(find.text('Customize theme'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
