import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Colours and shape used across the app.
/// They come from the PR1ME Jelly Theme plugin when the server has it (see theme_sync.dart),
/// otherwise from [Palette.defaults].
class Palette {
  final Color bg, surface, accent, onAccent, glow;
  final String bgMode; // glow | solid | gradient
  final double glowStrength; // 0 - 0.3
  final Color gradFrom, gradTo;
  final double gradAngle; // degrees, 180 = top to bottom
  final double radius;
  final double glassAlpha;

  const Palette({
    required this.bg,
    required this.surface,
    required this.accent,
    required this.onAccent,
    required this.glow,
    required this.bgMode,
    required this.glowStrength,
    required this.gradFrom,
    required this.gradTo,
    required this.gradAngle,
    required this.radius,
    required this.glassAlpha,
  });

  static const defaults = Palette(
    bg: Color(0xFF0B0D12),
    surface: Color(0xFF151823),
    accent: Color(0xFF7C5CFF),
    onAccent: Colors.white,
    glow: Color(0xFF7C5CFF),
    bgMode: 'solid',
    glowStrength: 0,
    gradFrom: Color(0xFF1A1D26),
    gradTo: Color(0xFF0B0D12),
    gradAngle: 180,
    radius: 16,
    glassAlpha: 0.08,
  );

  Map<String, dynamic> toJson() => {
        'bg': bg.toARGB32(),
        'surface': surface.toARGB32(),
        'accent': accent.toARGB32(),
        'onAccent': onAccent.toARGB32(),
        'glow': glow.toARGB32(),
        'bgMode': bgMode,
        'glowStrength': glowStrength,
        'gradFrom': gradFrom.toARGB32(),
        'gradTo': gradTo.toARGB32(),
        'gradAngle': gradAngle,
        'radius': radius,
        'glassAlpha': glassAlpha,
      };

  factory Palette.fromJson(Map<dynamic, dynamic> j) {
    Color c(String k, Color d) => j[k] is int ? Color(j[k] as int) : d;
    double n(String k, double d) => (j[k] as num?)?.toDouble() ?? d;
    const d = Palette.defaults;
    return Palette(
      bg: c('bg', d.bg),
      surface: c('surface', d.surface),
      accent: c('accent', d.accent),
      onAccent: c('onAccent', d.onAccent),
      glow: c('glow', d.glow),
      bgMode: '${j['bgMode'] ?? d.bgMode}',
      glowStrength: n('glowStrength', d.glowStrength),
      gradFrom: c('gradFrom', d.gradFrom),
      gradTo: c('gradTo', d.gradTo),
      gradAngle: n('gradAngle', d.gradAngle),
      radius: n('radius', d.radius),
      glassAlpha: n('glassAlpha', d.glassAlpha),
    );
  }

  @override
  bool operator ==(Object o) => o is Palette && o.toJson().toString() == toJson().toString();
  @override
  int get hashCode => toJson().toString().hashCode;
}

Palette palette = Palette.defaults;

/// Bumped when the palette changes, so the whole app can rebuild with the new colours.
final ValueNotifier<int> paletteVersion = ValueNotifier<int>(0);

Color get kBg => palette.bg;
Color get kSurface => palette.surface;
Color get kAccent => palette.accent;
double get kRadius => palette.radius;

/// The page background behind the main tabs: solid, gradient or the soft glow at the top.
BoxDecoration pageBackground() {
  final p = palette;
  if (p.bgMode == 'gradient') {
    final a = p.gradAngle * math.pi / 180;
    final dx = math.sin(a), dy = -math.cos(a);
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment(-dx, -dy),
        end: Alignment(dx, dy),
        colors: [p.gradFrom, p.gradTo],
      ),
    );
  }
  if (p.bgMode == 'glow' && p.glowStrength > 0) {
    const stops = [
      (0, 1.0), (10, 0.87), (20, 0.68), (30, 0.5), (40, 0.34),
      (50, 0.21), (60, 0.11), (70, 0.05), (80, 0.015), (100, 0.0),
    ];
    return BoxDecoration(
      color: p.bg,
      gradient: RadialGradient(
        center: const Alignment(0, -1.15),
        radius: 1.25,
        colors: [
          for (final s in stops) p.glow.withAlpha((p.glowStrength * s.$2 * 255).round()),
        ],
        stops: [for (final s in stops) s.$1 / 100],
      ),
    );
  }
  return BoxDecoration(color: p.bg);
}

ThemeData buildTheme() {
  final p = palette;
  final scheme = ColorScheme.dark(
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.accent,
    onSecondary: p.onAccent,
    surface: p.surface,
    onSurface: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.transparent,
      indicatorColor: p.accent.withAlpha(70),
      selectedIconTheme: const IconThemeData(color: Colors.white),
      unselectedIconTheme: const IconThemeData(color: Colors.white54),
      selectedLabelTextStyle: const TextStyle(color: Colors.white, fontSize: 12),
      unselectedLabelTextStyle: const TextStyle(color: Colors.white54, fontSize: 12),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      indicatorColor: p.accent.withAlpha(70),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

/// Phones get a slightly denser layout so more fits on screen.
double phoneScale(BuildContext c) => MediaQuery.sizeOf(c).shortestSide < 600 ? 0.82 : 1.0;
