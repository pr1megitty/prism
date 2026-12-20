import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/theme.dart';

Future<void> loadFont(String family, String path) async {
  final bytes = File(path).readAsBytesSync();
  await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

double widthOf(TextStyle s, String text) {
  final p = TextPainter(text: TextSpan(text: text, style: s), textDirection: TextDirection.ltr)..layout();
  return p.width;
}

void main() {
  setUpAll(() async {
    await loadFont(kDisplayFont, 'assets/fonts/Archivo-Variable.ttf');
    await loadFont(kUiFont, 'assets/fonts/Inter-Variable.ttf');
  });

  group('bundled fonts', () {
    test('Archivo renders, and its width axis narrows titles', () {
      const text = 'DUNE: PART TWO';
      final narrow = widthOf(display(44, width: 80), text);
      final normal = widthOf(display(44, width: 100), text);
      final fallback = widthOf(const TextStyle(fontSize: 44, fontFamily: 'NoSuchFont'), text);
      expect(narrow, isNot(fallback), reason: 'Archivo did not load: the fallback font was used');
      expect(narrow, lessThan(normal * 0.9), reason: 'the wdth axis had no effect');
    });

    test('Archivo weight axis works', () {
      const text = 'Continue watching';
      expect(widthOf(display(19, weight: 800, width: 100), text),
          greaterThan(widthOf(display(19, weight: 400, width: 100), text)));
    });

    test('Inter renders with tabular figures', () {
      final s = T.timecode.copyWith(fontFamily: kUiFont);
      expect(widthOf(s, '1:11:11'), closeTo(widthOf(s, '0:00:00'), 0.01));
    });
  });

  group('theme tokens', () {
    tearDown(() => palette = Palette.defaults);

    test('a light server background is kept dark', () {
      palette = Palette.fromJson({...Palette.defaults.toJson(), 'bg': 0xFFEEEEEE});
      expect(HSLColor.fromColor(kBg).lightness, lessThanOrEqualTo(0.125));
    });

    test('a dark server accent is lightened for text', () {
      palette = Palette.fromJson({...Palette.defaults.toJson(), 'accent': 0xFF200040});
      final a = kAccentText.computeLuminance(), b = kBg.computeLuminance();
      expect((a + 0.05) / (b + 0.05), greaterThanOrEqualTo(3));
    });

    test('server radius and glass are clamped', () {
      palette = Palette.fromJson({...Palette.defaults.toJson(), 'radius': 28.0, 'glassAlpha': 0.24});
      expect(kRadius, 20);
      expect(kRadiusControl, 12);
      expect(kSurface, Color.alphaBlend(Colors.white.withValues(alpha: 0.10), kBg));
    });

    test('buildTheme uses the bundled fonts', () {
      final t = buildTheme();
      expect(t.textTheme.bodyMedium?.fontFamily, kUiFont);
      expect(t.textTheme.displayLarge?.fontFamily, kDisplayFont);
    });
  });
}
