import 'dart:convert';

import 'package:flutter/material.dart';

import '../settings.dart';
import '../theme.dart';
import '../theme_sync.dart';
import '../widgets/colour_picker.dart';
import '../widgets/seg.dart';

/// PR1ME's own theme, with the options of the PR1ME Jelly Theme plugin (no gradient angle,
/// no web-only modules or login page). Everything happens on this device: every change is
/// applied to the whole app at once as a live preview, and nothing is sent to the server.
class ThemeEditorScreen extends StatefulWidget {
  const ThemeEditorScreen({super.key});
  @override
  State<ThemeEditorScreen> createState() => _ThemeEditorScreenState();
}

/// Builds a palette from the editor's choices, the way the plugin derives its CSS.
Palette customPalette({
  required Color accent,
  required String bgMode,
  required Color bg,
  required Color gradFrom,
  required Color gradTo,
  required bool glowFollowsAccent,
  required Color glow,
  required double glowStrength,
  required double glass,
  required double radius,
}) =>
    Palette(
      bg: bg,
      surface: Color.alphaBlend(Colors.white.withValues(alpha: glass), bg),
      accent: accent,
      onAccent: accent.computeLuminance() > 0.45 ? const Color(0xFF0B0B0C) : Colors.white,
      glow: glowFollowsAccent ? accent : glow,
      bgMode: bgMode,
      glowStrength: glowStrength,
      gradFrom: gradFrom,
      gradTo: gradTo,
      gradAngle: 180,
      radius: radius,
      glassAlpha: glass,
    );

class _ThemeEditorScreenState extends State<ThemeEditorScreen> {
  // what the app looked like before, put back if the user leaves without saving
  final Palette _before = palette;
  bool _saved = false;

  // the plugin's accent presets, plus PR1ME's own violet first
  static const _accents = [
    Color(0xFF7C5CFF), Color(0xFFC6F432), Color(0xFF00A4DC), Color(0xFFFF5A5F), Color(0xFFFFB020),
    Color(0xFFB388FF), Color(0xFF2EE6A6), Color(0xFFFF7AB6), Color(0xFFFFFFFF),
  ];
  static const _backgrounds = [
    Color(0xFF09090C), Color(0xFF0B0B0C), Color(0xFF1A1D26), Color(0xFF101418), Color(0xFF140D1A),
    Color(0xFF1B0A10),
  ];

  late Color _accent, _bg, _from, _to, _glow;
  late String _mode;
  late bool _glowFollows;
  late double _glowStrength, _glass, _radius;

  @override
  void initState() {
    super.initState();
    final p = themeSync.custom ?? Palette.defaults;
    _accent = p.accent;
    _bg = p.bg;
    _from = p.gradFrom;
    _to = p.gradTo;
    _glow = p.glow;
    _mode = p.bgMode;
    _glowFollows = p.glow == p.accent;
    _glowStrength = p.glowStrength == 0 ? 0.08 : p.glowStrength.clamp(0.0, 0.12);
    _glass = p.glassAlpha.clamp(0.04, 0.10);
    _radius = p.radius.clamp(0.0, 20.0);
    _preview();
  }

  Palette get _draft => customPalette(
        accent: _accent,
        bgMode: _mode,
        bg: _bg,
        gradFrom: _from,
        gradTo: _to,
        glowFollowsAccent: _glowFollows,
        glow: _glow,
        glowStrength: _glowStrength,
        glass: _glass,
        radius: _radius,
      );

  /// Live preview: the whole app switches to the draft. Local only.
  void _preview() {
    palette = _draft;
    paletteVersion.value++;
  }

  void _set(VoidCallback fn) {
    setState(fn);
    _preview();
  }

  Future<void> _save() async {
    settings.customPalette = jsonEncode(_draft.toJson());
    settings.customTheme = true;
    settings.syncTheme = false; // one or the other
    await settings.save();
    _saved = true;
    await themeSync.refresh();
    if (mounted) Navigator.pop(context);
  }

  void _resetToPr1me() => _set(() {
        const d = Palette.defaults;
        _accent = d.accent;
        _bg = d.bg;
        _from = d.gradFrom;
        _to = d.gradTo;
        _mode = d.bgMode;
        _glowFollows = true;
        _glowStrength = 0.08;
        _glass = d.glassAlpha;
        _radius = d.radius;
      });

  @override
  void dispose() {
    if (!_saved) {
      // left without saving: back to the theme from before
      final b = _before;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        palette = b;
        paletteVersion.value++;
      });
    }
    super.dispose();
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Text(t, style: T.label.copyWith(color: kText3)),
      );

  Widget _group(List<Widget> children) => Material(
        color: kSurface,
        borderRadius: BorderRadius.circular(kRadius),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      );

  Widget _swatches(List<Color> colors, Color value, ValueChanged<Color> onPick) => Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final c in colors)
            Semantics(
              button: true,
              selected: c.toARGB32() == value.toARGB32(),
              label: hexOf(c),
              child: InkResponse(
                onTap: () => onPick(c),
                radius: 22,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: c.toARGB32() == value.toARGB32() ? Colors.white : Colors.white24,
                      width: c.toARGB32() == value.toARGB32() ? 3 : 1,
                    ),
                  ),
                ),
              ),
            ),
          // any colour: the picker fills in the hex code below
          ColourPickerButton(value: value, onPicked: onPick),
        ],
      );

  Widget _slider(String label, double value, double min, double max, String Function(double) show,
          ValueChanged<double> onDone) =>
      _SliderRow(label: label, value: value, min: min, max: max, show: show, onDone: onDone);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final controls = ListView(
      padding: EdgeInsets.fromLTRB(gutter(context), 0, gutter(context), 40),
      children: [
        if (!wide) ...[const SizedBox(height: 4), const _Preview()],
        _label('Accent colour'),
        _group([
          _swatches(_accents, _accent, (c) => _set(() => _accent = c)),
          const SizedBox(height: 12),
          _HexField(value: _accent, onChanged: (c) => _set(() => _accent = c)),
        ]),
        _label('Page background'),
        _group([
          Seg<String>(
            value: _mode,
            options: const [('solid', Text('Solid')), ('glow', Text('Glow')), ('gradient', Text('Gradient'))],
            onChanged: (v) => _set(() => _mode = v),
          ),
          const SizedBox(height: 14),
          if (_mode != 'gradient') ...[
            _swatches(_backgrounds, _bg, (c) => _set(() => _bg = c)),
            const SizedBox(height: 12),
            _HexField(value: _bg, onChanged: (c) => _set(() => _bg = c)),
          ] else ...[
            Text('From (top)', style: T.caption),
            const SizedBox(height: 6),
            _HexField(value: _from, onChanged: (c) => _set(() => _from = c)),
            const SizedBox(height: 12),
            Text('To (bottom)', style: T.caption),
            const SizedBox(height: 6),
            _HexField(value: _to, onChanged: (c) => _set(() => _to = c)),
          ],
          if (_mode == 'glow') ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Glow follows the accent colour'),
              value: _glowFollows,
              onChanged: (v) => _set(() => _glowFollows = v),
            ),
            if (!_glowFollows) _HexField(value: _glow, onChanged: (c) => _set(() => _glow = c)),
            _slider('Glow strength', _glowStrength, 0, 0.12, (v) => '${(v * 100).round()} %',
                (v) => _set(() => _glowStrength = v)),
          ],
        ]),
        _label('Shape and surfaces'),
        _group([
          _slider('Surface brightness', _glass, 0.04, 0.10, (v) => '${(v * 100).round()} %',
              (v) => _set(() => _glass = v)),
          _slider('Corner roundness', _radius, 0, 20, (v) => '${v.round()} px',
              (v) => _set(() => _radius = v.roundToDouble())),
        ]),
        const SizedBox(height: 24),
        Wrap(spacing: 12, runSpacing: 12, children: [
          FilledButton(onPressed: _save, child: const Text('Save and use this theme')),
          TextButton(onPressed: _resetToPr1me, child: const Text('Start from PR1ME default')),
        ]),
        const SizedBox(height: 12),
        Text('Changes show right away across the app. Leave without saving to undo them. '
            'Your theme stays on this device; nothing is sent to the server.',
            style: T.caption),
      ],
    );
    return DecoratedBox(
      decoration: pageBackground(),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(backgroundColor: Colors.transparent, title: const Text('Customize theme')),
        body: wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: controls),
                SizedBox(
                  width: 380,
                  child: Padding(
                    padding: EdgeInsets.only(right: gutter(context), top: 8),
                    child: const _Preview(),
                  ),
                ),
              ])
            : controls,
      ),
    );
  }
}

/// A miniature Home: banner button, posters with progress, a chip, a switch and a card,
/// drawn with the live palette.
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    Widget poster(double progress, Color tint) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 78,
              height: 112,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(kRadiusArt),
                border: Border.all(color: kLine),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [tint, Colors.black],
                ),
              ),
              alignment: Alignment.bottomCenter,
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              child: progress > 0
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(value: progress, minHeight: 3),
                    )
                  : null,
            ),
            const SizedBox(height: 6),
            SizedBox(width: 78, child: Text('Title', style: T.label, overflow: TextOverflow.ellipsis)),
          ],
        );
    return Semantics(
      label: 'Theme preview',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kRadius),
        child: DecoratedBox(
          decoration: pageBackground(),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: kLine),
              borderRadius: BorderRadius.circular(kRadius),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('PREVIEW', style: T.overline.copyWith(color: kAccentText)),
                const SizedBox(height: 4),
                Text('THE ODYSSEY', style: display(26, weight: 800, width: 80)),
                const SizedBox(height: 10),
                Row(children: [
                  FilledButton.icon(
                      onPressed: () {}, icon: const Icon(Icons.play_arrow_rounded), label: const Text('Play')),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () {}, child: const Text('Details')),
                ]),
                const SizedBox(height: 16),
                Text('Continue watching', style: T.section),
                const SizedBox(height: 8),
                Row(children: [
                  poster(0.6, const Color(0xFF3B4A6B)),
                  const SizedBox(width: 10),
                  poster(0.25, const Color(0xFF6B3B4A)),
                  const SizedBox(width: 10),
                  poster(0, const Color(0xFF3B6B5A)),
                ]),
                const SizedBox(height: 14),
                Material(
                  color: kSurface,
                  borderRadius: BorderRadius.circular(kRadius),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Row(children: [
                      Expanded(child: Text('Skip intro buttons', style: T.body)),
                      Switch(value: true, onChanged: (_) {}),
                    ]),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, children: [
                  FilterChip(label: const Text('Movies'), selected: true, onSelected: (_) {}),
                  FilterChip(label: const Text('Shows'), selected: false, onSelected: (_) {}),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// #RRGGBB input that applies when the text is a valid colour.
class _HexField extends StatefulWidget {
  final Color value;
  final ValueChanged<Color> onChanged;
  const _HexField({required this.value, required this.onChanged});
  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  late final TextEditingController _t = TextEditingController(text: hexOf(widget.value));

  @override
  void didUpdateWidget(_HexField old) {
    super.didUpdateWidget(old);
    final h = hexOf(widget.value);
    if (old.value != widget.value && _t.text.toUpperCase() != h) _t.text = h;
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _t,
        maxLength: 7,
        decoration: InputDecoration(
          labelText: '#RRGGBB',
          counterText: '',
          suffixIcon: Padding(
            padding: const EdgeInsets.all(8),
            child: ColourPickerButton(value: widget.value, onPicked: widget.onChanged, size: 28),
          ),
          prefixIcon: Padding(
            padding: const EdgeInsets.all(12),
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                  color: widget.value, shape: BoxShape.circle, border: Border.all(color: Colors.white24)),
            ),
          ),
        ),
        onChanged: (v) {
          final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(v.trim());
          if (m != null) widget.onChanged(Color(0xFF000000 | int.parse(m.group(1)!, radix: 16)));
        },
      );
}

/// A slider that moves freely and applies the theme when let go (rebuilding the whole app
/// on every pixel of a drag would stutter on phones).
class _SliderRow extends StatefulWidget {
  final String label;
  final double value, min, max;
  final String Function(double) show;
  final ValueChanged<double> onDone;
  const _SliderRow(
      {required this.label,
      required this.value,
      required this.min,
      required this.max,
      required this.show,
      required this.onDone});
  @override
  State<_SliderRow> createState() => _SliderRowState();
}

class _SliderRowState extends State<_SliderRow> {
  late double _v = widget.value;

  @override
  void didUpdateWidget(_SliderRow old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _v = widget.value;
  }

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox(width: 150, child: Text(widget.label, style: T.body)),
        Expanded(
          child: Slider(
            value: _v.clamp(widget.min, widget.max),
            min: widget.min,
            max: widget.max,
            onChanged: (v) => setState(() => _v = v),
            onChangeEnd: widget.onDone,
          ),
        ),
        SizedBox(width: 52, child: Text(widget.show(_v), textAlign: TextAlign.end, style: T.timecode)),
      ]);
}
