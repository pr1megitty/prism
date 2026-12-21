import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/screens/theme_editor_screen.dart';
import 'package:prism/theme.dart';

void main() {
  Palette make({Color accent = const Color(0xFF7C5CFF), bool follows = true}) => customPalette(
        accent: accent,
        bgMode: 'glow',
        bg: const Color(0xFF0B0B0C),
        gradFrom: const Color(0xFF1A1D26),
        gradTo: const Color(0xFF0B0B0C),
        glowFollowsAccent: follows,
        glow: const Color(0xFF6E8BFF),
        glowStrength: 0.08,
        glass: 0.06,
        radius: 12,
      );

  test('light accents get dark text, dark accents white text', () {
    expect(make(accent: Colors.white).onAccent, const Color(0xFF0B0B0C));
    expect(make(accent: const Color(0xFFC6F432)).onAccent, const Color(0xFF0B0B0C));
    expect(make(accent: const Color(0xFF7C5CFF)).onAccent, Colors.white);
  });

  test('glow follows the accent unless told otherwise', () {
    expect(make().glow, const Color(0xFF7C5CFF));
    expect(make(follows: false).glow, const Color(0xFF6E8BFF));
  });

  test('a saved theme survives the JSON round trip', () {
    final p = make(accent: const Color(0xFFFF5A5F));
    expect(Palette.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map), p);
  });
}
