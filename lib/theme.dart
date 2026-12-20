import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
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
    bg: Color(0xFF09090C),
    surface: Color(0xFF131318),
    accent: Color(0xFF7C5CFF),
    onAccent: Colors.white,
    glow: Color(0xFF7C5CFF),
    bgMode: 'solid',
    glowStrength: 0,
    gradFrom: Color(0xFF18181F),
    gradTo: Color(0xFF09090C),
    gradAngle: 180,
    radius: 16,
    glassAlpha: 0.045,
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

// ---------------------------------------------------------------- colour tokens (DESIGN.md)

/// The page colour. A server theme may set it, but it is kept dark so white text stays readable.
Color get kBg {
  final h = HSLColor.fromColor(palette.bg);
  return h.lightness > 0.12 ? h.withLightness(0.12).toColor() : palette.bg;
}

/// How much white each surface step adds: the server's glass strength, clamped.
double get _step => palette.glassAlpha.clamp(0.04, 0.10).toDouble();
Color _lift(double k) => Color.alphaBlend(Colors.white.withValues(alpha: _step * k), kBg);

/// Surface 1: cards, settings groups, skeletons.
Color get kSurface => _lift(1);

/// Surface 2: dialogs, bottom sheets.
Color get kSurface2 => _lift(1.75);

/// Surface 3: menus, snackbars, tooltips.
Color get kSurface3 => _lift(2.5);

const Color kLine = Color(0x14FFFFFF); // 8 % white
const Color kText1 = Color(0xF2F4F3F8); // 95 %
const Color kText2 = Color(0xADF4F3F8); // 68 %
const Color kText3 = Color(0x75F4F3F8); // 46 %
const Color kAccentLight = Color(0xFFC9BDFF);
const Color kDirect = Color(0xFF5EE6D8);
const Color kWarning = Color(0xFFF5B544);
const Color kDanger = Color(0xFFF2555A);
const Color kGold = Color(0xFFE0A420);
const Color kGoldLight = Color(0xFFFFD75E);

Color get kAccent => palette.accent;
Color get kOnAccent => palette.onAccent;

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// The accent for text and icons: lightened until it reaches 3:1 on the page.
Color get kAccentText {
  var h = HSLColor.fromColor(palette.accent);
  while (_contrast(h.toColor(), kBg) < 3 && h.lightness < 0.95) {
    h = h.withLightness(math.min(0.95, h.lightness + 0.05));
  }
  return h.toColor();
}

// ---------------------------------------------------------------- shape and size

/// Containers: sheets, dialogs, panels, settings groups. Follows the server's roundness.
double get kRadius => palette.radius.clamp(0.0, 20.0).toDouble();

/// Controls: buttons, inputs, menus.
double get kRadiusControl => (palette.radius * 0.6).clamp(0.0, 12.0).toDouble();

/// Artwork: posters, stills, trickplay. Fixed, so posters always look like posters.
const double kRadiusArt = 4;

/// Width classes shared by every screen.
enum SizeClass { compact, medium, expanded, large }

SizeClass sizeClass(BuildContext c) {
  final w = MediaQuery.sizeOf(c).width;
  if (w < 600) return SizeClass.compact;
  if (w < 800) return SizeClass.medium;
  if (w < 1280) return SizeClass.expanded;
  return SizeClass.large;
}

/// True from 800 px: the side rail or sidebar replaces the bottom bar.
bool isWide(BuildContext c) => MediaQuery.sizeOf(c).width >= 800;

double gutter(BuildContext c) => switch (sizeClass(c)) {
      SizeClass.compact => 16,
      SizeClass.medium => 24,
      _ => MediaQuery.sizeOf(c).width >= 1440 ? 48 : 32,
    };

/// Poster width for rows and grids.
double posterWidth(BuildContext c) => switch (sizeClass(c)) {
      SizeClass.compact => 104,
      SizeClass.medium => 128,
      _ => 144,
    };

// ---------------------------------------------------------------- motion

abstract final class Motion {
  static const micro = Duration(milliseconds: 120);
  static const standard = Duration(milliseconds: 200);
  static const pageIn = Duration(milliseconds: 320);
  static const pageOut = Duration(milliseconds: 220);
  static const curve = Cubic(0.2, 0.8, 0.2, 1);

  /// The system asked for less motion.
  static bool reduced(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;
}

// ---------------------------------------------------------------- type

const String kDisplayFont = 'Archivo';
const String kUiFont = 'Inter';

/// Archivo at a given weight and width (the width axis makes titles tall and narrow).
TextStyle display(double size, {double weight = 700, double width = 88, Color? color, double height = 1.05}) =>
    TextStyle(
      fontFamily: kDisplayFont,
      fontSize: size,
      height: height,
      color: color ?? kText1,
      fontWeight: FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)],
      fontVariations: [FontVariation.weight(weight), FontVariation.width(width)],
      letterSpacing: size >= 28 ? -0.01 * size : 0,
    );

abstract final class T {
  static TextStyle get displayL => display(44, weight: 780, width: 80, height: 1.0);
  static TextStyle get titleL => display(32, weight: 720, width: 85);
  static TextStyle get titleM => display(22, weight: 700, width: 88, height: 1.1);
  static TextStyle get section => display(19, weight: 650, width: 90, height: 1.2);
  static const body = TextStyle(fontSize: 15, height: 1.5, color: kText2);
  static const label = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kText1);
  static const caption = TextStyle(fontSize: 12, color: kText3);
  static TextStyle get overline => const TextStyle(
      fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.66, color: kAccentLight);
  static const timecode = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: kText2,
      fontFeatures: [FontFeature.tabularFigures()]);
}

// ---------------------------------------------------------------- page background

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
  final glow = math.min(p.glowStrength, 0.12);
  if (p.bgMode == 'glow' && glow > 0) {
    const stops = [
      (0, 1.0), (10, 0.87), (20, 0.68), (30, 0.5), (40, 0.34),
      (50, 0.21), (60, 0.11), (70, 0.05), (80, 0.015), (100, 0.0),
    ];
    return BoxDecoration(
      color: kBg,
      gradient: RadialGradient(
        center: const Alignment(0, -1.15),
        radius: 1.25,
        colors: [for (final s in stops) p.glow.withAlpha((glow * s.$2 * 255).round())],
        stops: [for (final s in stops) s.$1 / 100],
      ),
    );
  }
  return BoxDecoration(color: kBg);
}

// ---------------------------------------------------------------- page transition

/// Fade plus a 16 px rise, the same on every platform. Reduced motion: fade only.
class FadeRiseTransitionsBuilder extends PageTransitionsBuilder {
  const FadeRiseTransitionsBuilder();

  @override
  Duration get transitionDuration => Motion.pageIn;

  @override
  Duration get reverseTransitionDuration => Motion.pageOut;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final a = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    if (Motion.reduced(context)) return FadeTransition(opacity: a, child: child);
    return FadeTransition(
      opacity: a,
      child: AnimatedBuilder(
        animation: a,
        builder: (_, c) => Transform.translate(offset: Offset(0, 16 * (1 - a.value)), child: c),
        child: child,
      ),
    );
  }
}

// ---------------------------------------------------------------- theme

ThemeData buildTheme() {
  final bg = kBg, s1 = kSurface, s2 = kSurface2, s3 = kSurface3;
  final rc = BorderRadius.circular(kRadiusControl);
  final big = RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius));
  final phone = Platform.isAndroid || Platform.isIOS;
  final btnH = phone ? 48.0 : 44.0;
  final scheme = ColorScheme.dark(
    primary: kAccent,
    onPrimary: kOnAccent,
    secondary: kAccent,
    onSecondary: kOnAccent,
    surface: bg,
    onSurface: kText1,
    onSurfaceVariant: kText2,
    surfaceContainerLowest: bg,
    surfaceContainerLow: s1,
    surfaceContainer: s1,
    surfaceContainerHigh: s2,
    surfaceContainerHighest: s3,
    outline: Colors.white24,
    outlineVariant: kLine,
    error: kDanger,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: kUiFont);
  return base.copyWith(
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    dividerColor: kLine,
    splashFactory: InkSparkle.splashFactory,
    textTheme: base.textTheme
        .copyWith(
          displayLarge: T.displayL,
          headlineLarge: T.titleL,
          headlineMedium: T.titleL.copyWith(fontSize: 28),
          headlineSmall: T.titleM.copyWith(fontSize: 24),
          titleLarge: T.titleM,
          titleMedium: const TextStyle(fontFamily: kUiFont, fontSize: 15, fontWeight: FontWeight.w600),
          bodyLarge: const TextStyle(fontFamily: kUiFont, fontSize: 15, height: 1.45),
          bodyMedium: const TextStyle(fontFamily: kUiFont, fontSize: 14, height: 1.45),
          bodySmall: const TextStyle(fontFamily: kUiFont, fontSize: 12, color: kText3),
          labelLarge: const TextStyle(fontFamily: kUiFont, fontSize: 14, fontWeight: FontWeight.w600),
        )
        .apply(bodyColor: kText1, displayColor: kText1),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeRiseTransitionsBuilder(),
      TargetPlatform.windows: FadeRiseTransitionsBuilder(),
      TargetPlatform.linux: FadeRiseTransitionsBuilder(),
      TargetPlatform.macOS: FadeRiseTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(), // keeps the swipe back
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: kText1,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: T.titleM,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kText1,
        foregroundColor: const Color(0xFF0B0B0F),
        disabledBackgroundColor: Colors.white12,
        minimumSize: Size(64, btnH),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: RoundedRectangleBorder(borderRadius: rc),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFamily: kUiFont),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white.withValues(alpha: 0.12),
        foregroundColor: kText1,
        side: BorderSide.none,
        minimumSize: Size(64, btnH),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: RoundedRectangleBorder(borderRadius: rc),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFamily: kUiFont),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: kText2,
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: rc),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, fontFamily: kUiFont),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: kText1,
        minimumSize: const Size(44, 44),
        side: BorderSide.none,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: s1,
      hintStyle: const TextStyle(color: kText3),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: rc, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: rc, borderSide: const BorderSide(color: kLine)),
      focusedBorder: OutlineInputBorder(borderRadius: rc, borderSide: BorderSide(color: kAccentText, width: 1.5)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: s2,
      surfaceTintColor: Colors.transparent,
      shape: big,
      titleTextStyle: T.titleM.copyWith(fontSize: 20),
      contentTextStyle: T.body,
      constraints: const BoxConstraints(maxWidth: 440),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: s2,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Colors.black.withValues(alpha: 0.6),
      showDragHandle: true,
      dragHandleColor: Colors.white24,
      dragHandleSize: const Size(36, 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(kRadius))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: s3,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: rc),
      textStyle: const TextStyle(fontSize: 14, color: kText1, fontFamily: kUiFont),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(s3),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: rc)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: s3,
      contentTextStyle: const TextStyle(color: kText1, fontSize: 14, fontFamily: kUiFont),
      actionTextColor: kAccentText,
      shape: RoundedRectangleBorder(borderRadius: rc),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: s3, borderRadius: BorderRadius.circular(6)),
      textStyle: const TextStyle(color: kText1, fontSize: 12, fontFamily: kUiFont),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: kText2,
      textColor: kText1,
      subtitleTextStyle: TextStyle(color: kText3, fontSize: 13, fontFamily: kUiFont),
      minVerticalPadding: 12,
    ),
    dividerTheme: const DividerThemeData(color: kLine, space: 1, thickness: 1),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.white : kText2),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? kAccent : Colors.white12),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: kAccent,
      inactiveTrackColor: Colors.white24,
      thumbColor: Colors.white,
      overlayColor: kAccent.withValues(alpha: 0.2),
      trackHeight: 4,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: kAccent,
      linearTrackColor: Colors.white.withValues(alpha: 0.22),
      circularTrackColor: Colors.transparent,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white.withValues(alpha: 0.08),
      selectedColor: kAccent.withValues(alpha: 0.22),
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kText1, fontFamily: kUiFont),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: Colors.white24,
        selectedForegroundColor: kText1,
        foregroundColor: kText2,
        side: const BorderSide(color: kLine),
      ),
    ),
    navigationRailTheme: const NavigationRailThemeData(backgroundColor: Colors.transparent),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: bg, indicatorColor: Colors.transparent),
    cardTheme: CardThemeData(
      color: s1,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: big,
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(s3),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: rc)),
      ),
    ),
  );
}

/// Kept for the few layouts that still size by device class. Layout is no longer shrunk on phones:
/// text is scaled once in main.dart and posters use [posterWidth].
double phoneScale(BuildContext c) => 1.0;
