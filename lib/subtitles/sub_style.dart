import 'package:flutter/material.dart';

/// How text subtitles look. Used by the player, the settings preview and the server default.
class SubStyle {
  final double scale; // text size multiplier, [minScale]..[maxScale]
  final String color; // white | yellow | gray
  final String outline; // off | thin | normal
  final bool shadow;
  final bool background;
  /// Gap under the subtitle as a share of the picture height, [0, maxLift].
  final double lift;

  const SubStyle({
    this.scale = 1.0,
    this.color = 'white',
    this.outline = 'normal',
    this.shadow = true,
    this.background = false,
    this.lift = 0.03,
  });

  static const defaults = SubStyle();
  static const minScale = 0.6, maxScale = 2.0, maxLift = 0.45;

  SubStyle copyWith({
    double? scale,
    String? color,
    String? outline,
    bool? shadow,
    bool? background,
    double? lift,
  }) =>
      SubStyle(
        scale: scale ?? this.scale,
        color: color ?? this.color,
        outline: outline ?? this.outline,
        shadow: shadow ?? this.shadow,
        background: background ?? this.background,
        lift: lift ?? this.lift,
      );

  Map<String, dynamic> toJson() => {
        'scale': scale,
        'color': color,
        'outline': outline,
        'shadow': shadow,
        'background': background,
        'lift': lift,
        // read by PR1ME 0.14 and older
        'position': lift >= 0.08 ? 'higher' : 'bottom',
      };

  factory SubStyle.fromJson(Map<dynamic, dynamic> j) => SubStyle(
        scale: ((j['scale'] as num?)?.toDouble() ?? 1.0).clamp(minScale, maxScale),
        color: '${j['color'] ?? 'white'}',
        outline: '${j['outline'] ?? 'normal'}',
        shadow: j['shadow'] != false,
        background: j['background'] == true,
        lift: ((j['lift'] as num?)?.toDouble() ?? (j['position'] == 'higher' ? 0.15 : 0.03))
            .clamp(0.0, maxLift),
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

  /// Text sized in proportion to the screen height, like streaming apps: a landscape phone
  /// (~360 dp) gets ~20 dp at Normal and ~26 dp at Large; big screens stop at 48.
  TextStyle textStyleFor(double h) => textStyle(base: (h * 0.055).clamp(16.0, 48.0));

  /// Gap under the subtitle, proportional to the picture height.
  double bottomFor(double h) => h * lift;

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

/// Subtitle size, 60% to 200%. Shared by Settings and the player panel.
Widget sizeSlider(SubStyle s, ValueChanged<SubStyle> set) => Slider(
      value: s.scale,
      min: SubStyle.minScale,
      max: SubStyle.maxScale,
      divisions: 28,
      inactiveColor: Colors.white24,
      label: '${(s.scale * 100).round()}%',
      onChanged: (v) => set(s.copyWith(scale: v)),
    );

/// How high the subtitle sits, as a share of the picture height from the bottom.
Widget liftSlider(SubStyle s, ValueChanged<SubStyle> set) => Slider(
      value: s.lift,
      max: SubStyle.maxLift,
      divisions: 45,
      inactiveColor: Colors.white24,
      label: liftLabel(s),
      onChanged: (v) => set(s.copyWith(lift: v)),
    );

String liftLabel(SubStyle s) => s.lift < 0.005 ? 'Bottom' : '${(s.lift * 100).round()}%';
