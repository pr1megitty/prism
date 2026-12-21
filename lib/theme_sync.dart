import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api/jellyfin_api.dart';
import 'settings.dart';
import 'theme.dart';

/// Copies the look of the PR1ME Jelly Theme plugin (accent colour, page background, glass strength,
/// corner roundness) from the Jellyfin server, so PR1ME and the web UI match.
/// The plugin publishes its settings as CSS variables at /pr1mejellytheme/theme.css.
class ThemeSync {
  /// The theme made on this device, or null. Never touches the server.
  Palette? get custom {
    final raw = settings.customPalette;
    if (!settings.customTheme || raw == null) return null;
    try {
      return Palette.fromJson(jsonDecode(raw) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> loadCached() async {
    if (!settings.syncTheme) {
      palette = custom ?? Palette.defaults;
      return;
    }
    try {
      final raw = (await SharedPreferences.getInstance()).getString('palette');
      if (raw != null) palette = Palette.fromJson(jsonDecode(raw) as Map);
    } catch (_) {}
  }

  /// Fetches the plugin's theme. Does nothing if the server does not have it.
  Future<void> refresh() async {
    if (api.server.isEmpty) return;
    Palette next = custom ?? Palette.defaults;
    if (settings.syncTheme) {
      next = Palette.defaults;
      try {
        final r = await http
            .get(Uri.parse('${api.server}/pr1mejellytheme/theme.css'))
            .timeout(const Duration(seconds: 6));
        if (r.statusCode == 200) {
          final parsed = parse(utf8.decode(r.bodyBytes, allowMalformed: true));
          if (parsed != null) next = parsed;
        }
      } catch (_) {
        return; // offline: keep what we have
      }
    }
    if (next != palette) {
      palette = next;
      try {
        (await SharedPreferences.getInstance()).setString('palette', jsonEncode(next.toJson()));
      } catch (_) {}
      paletteVersion.value++;
    }
  }

  static Color? _hex(String? s) {
    if (s == null) return null;
    final m = RegExp(r'#([0-9a-fA-F]{6})').firstMatch(s);
    if (m == null) return null;
    return Color(0xFF000000 | int.parse(m.group(1)!, radix: 16));
  }

  static Palette? parse(String css) {
    final vars = <String, String>{};
    for (final m in RegExp(r'--pr1me-([a-z-]+):\s*([^;]+);').allMatches(css)) {
      vars.putIfAbsent(m.group(1)!, () => m.group(2)!.trim());
    }
    final accent = _hex(vars['accent']);
    if (accent == null) return null; // not the theme plugin

    final onAccent = _hex(vars['on-accent']) ?? Colors.white;
    final bgColor = _hex(vars['bg-color']) ?? Palette.defaults.bg;
    final glassAlpha = (double.tryParse(vars['glass-alpha'] ?? '') ?? 0.08).clamp(0.04, 0.24);
    final radius = (double.tryParse((vars['radius'] ?? '').replaceAll('px', '')) ?? 16)
        .clamp(0.0, 28.0)
        .toDouble();

    Color glow = accent;
    final g = RegExp(r'(\d+)\s*,\s*(\d+)\s*,\s*(\d+)').firstMatch(vars['glow-rgb'] ?? '');
    if (g != null) {
      glow = Color.fromARGB(255, int.parse(g.group(1)!), int.parse(g.group(2)!), int.parse(g.group(3)!));
    }

    var mode = 'solid';
    var strength = 0.0;
    var from = Palette.defaults.gradFrom, to = Palette.defaults.gradTo;
    var angle = 180.0;
    final image = vars['bg-image'] ?? '';
    final grad = RegExp(r'linear-gradient\(\s*(\d+)deg,\s*(#[0-9a-fA-F]{6})\s*0%,\s*(#[0-9a-fA-F]{6})\s*100%')
        .firstMatch(image);
    if (grad != null) {
      mode = 'gradient';
      angle = double.parse(grad.group(1)!);
      from = _hex(grad.group(2)) ?? from;
      to = _hex(grad.group(3)) ?? to;
    } else if (image.contains('radial-gradient')) {
      final first = RegExp(r'rgba\(\s*\d+\s*,\s*\d+\s*,\s*\d+\s*,\s*([0-9.]+)\s*\)\s*0%').firstMatch(image);
      strength = double.tryParse(first?.group(1) ?? '') ?? 0.14;
      mode = strength > 0 ? 'glow' : 'solid';
    }

    // "glass": the page colour with a little white on top
    final surface = Color.alphaBlend(Colors.white.withAlpha((glassAlpha * 255).round()), bgColor);

    return Palette(
      bg: bgColor,
      surface: surface,
      accent: accent,
      onAccent: onAccent,
      glow: glow,
      bgMode: mode,
      glowStrength: strength,
      gradFrom: from,
      gradTo: to,
      gradAngle: angle,
      radius: radius,
      glassAlpha: glassAlpha,
    );
  }
}

final ThemeSync themeSync = ThemeSync();
