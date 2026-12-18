import 'package:flutter/material.dart';

/// How text subtitles look. Used by the player, the settings preview and the server default.
class SubStyle {
  final double scale; // 0.8 / 1.0 / 1.3 / 1.7
  final String color; // white | yellow | gray
  final String outline; // off | thin | normal
  final bool shadow;
  final bool background;
  final String position; // bottom | higher

  const SubStyle({
    this.scale = 1.0,
    this.color = 'white',
    this.outline = 'normal',
    this.shadow = true,
    this.background = false,
    this.position = 'bottom',
  });

  static const defaults = SubStyle();
  static const sizes = [0.8, 1.0, 1.3, 1.7];

  SubStyle copyWith({
    double? scale,
    String? color,
    String? outline,
    bool? shadow,
    bool? background,
    String? position,
  }) =>
      SubStyle(
        scale: scale ?? this.scale,
        color: color ?? this.color,
        outline: outline ?? this.outline,
        shadow: shadow ?? this.shadow,
        background: background ?? this.background,
        position: position ?? this.position,
      );

  Map<String, dynamic> toJson() => {
        'scale': scale,
        'color': color,
        'outline': outline,
        'shadow': shadow,
        'background': background,
        'position': position,
      };

  factory SubStyle.fromJson(Map<dynamic, dynamic> j) => SubStyle(
        scale: (j['scale'] as num?)?.toDouble() ?? 1.0,
        color: '${j['color'] ?? 'white'}',
        outline: '${j['outline'] ?? 'normal'}',
        shadow: j['shadow'] != false,
        background: j['background'] == true,
        position: '${j['position'] ?? 'bottom'}',
      );

  Color get textColor {
    switch (color) {
      case 'yellow':
        return const Color(0xFFFFE15A);
      case 'gray':
        return const Color(0xFFD2D2D2);
      default:
        return Colors.white;
    }
  }

  /// Space between the subtitle and the bottom edge of the screen.
  double get bottomPadding => position == 'higher' ? 120 : 48;

  /// Text sized in proportion to the screen height, like streaming apps: a landscape phone
  /// (~360 dp) gets ~20 dp at Normal and ~26 dp at Large; big screens stop at 48.
  TextStyle textStyleFor(double h) => textStyle(base: (h * 0.055).clamp(16.0, 48.0));

  /// Gap under the subtitle, proportional to the picture height.
  double bottomFor(double h) => h * (position == 'higher' ? 0.15 : 0.028);

  TextStyle textStyle({double base = 32}) {
    final shadows = <Shadow>[];
    final r = outline == 'normal' ? 1.8 : (outline == 'thin' ? 1.0 : 0.0);
    if (r > 0) {
      for (final o in const [
        Offset(1, 0),
        Offset(-1, 0),
        Offset(0, 1),
        Offset(0, -1),
        Offset(0.7, 0.7),
        Offset(-0.7, 0.7),
        Offset(0.7, -0.7),
        Offset(-0.7, -0.7),
      ]) {
        shadows.add(Shadow(color: Colors.black, offset: o * r, blurRadius: 0));
      }
    }
    if (shadow) {
      shadows.add(const Shadow(color: Colors.black87, offset: Offset(0, 2), blurRadius: 6));
    }
    return TextStyle(
      fontSize: base * scale,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: textColor,
      backgroundColor: background ? const Color(0xB3000000) : null,
      shadows: shadows,
    );
  }
}
