import 'package:flutter/material.dart';

import '../theme.dart';

/// Opens a colour picker: a saturation/brightness square, a hue bar and the hex code.
/// Returns the chosen colour, or null when cancelled.
Future<Color?> pickColour(BuildContext context, Color initial) =>
    showDialog<Color>(context: context, builder: (_) => _PickerDialog(initial));

String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// The round rainbow button that opens [pickColour].
class ColourPickerButton extends StatelessWidget {
  final Color value;
  final ValueChanged<Color> onPicked;
  final double size;
  const ColourPickerButton({super.key, required this.value, required this.onPicked, this.size = 34});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Pick any colour',
        child: Semantics(
          button: true,
          label: 'Pick any colour',
          child: InkResponse(
            radius: size * 0.65,
            onTap: () async {
              final c = await pickColour(context, value);
              if (c != null) onPicked(c);
            },
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white24),
                gradient: const SweepGradient(colors: [
                  Color(0xFFFF0000), Color(0xFFFFFF00), Color(0xFF00FF00), Color(0xFF00FFFF),
                  Color(0xFF0000FF), Color(0xFFFF00FF), Color(0xFFFF0000),
                ]),
              ),
              child: Icon(Icons.colorize_rounded, size: size * 0.5, color: Colors.white,
                  shadows: const [Shadow(color: Colors.black87, blurRadius: 4)]),
            ),
          ),
        ),
      );
}

class _PickerDialog extends StatefulWidget {
  final Color initial;
  const _PickerDialog(this.initial);
  @override
  State<_PickerDialog> createState() => _PickerDialogState();
}

class _PickerDialogState extends State<_PickerDialog> {
  late HSVColor _c = HSVColor.fromColor(widget.initial);

  @override
  Widget build(BuildContext context) {
    final colour = _c.toColor();
    return AlertDialog(
      title: const Text('Pick a colour'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 1.6,
              child: _SvBox(hsv: _c, onChanged: (v) => setState(() => _c = v)),
            ),
            const SizedBox(height: 18),
            _HueBar(hue: _c.hue, onChanged: (h) => setState(() => _c = _c.withHue(h))),
            const SizedBox(height: 18),
            Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colour,
                  borderRadius: BorderRadius.circular(kRadiusControl),
                  border: Border.all(color: Colors.white24),
                ),
              ),
              const SizedBox(width: 14),
              Text(hexOf(colour), style: T.timecode.copyWith(fontSize: 18, color: kText1)),
            ]),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, colour), child: const Text('Use colour')),
      ],
    );
  }
}

/// Left to right: saturation; top to bottom: brightness.
class _SvBox extends StatelessWidget {
  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;
  const _SvBox({required this.hsv, required this.onChanged});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        void at(Offset p) => onChanged(hsv
            .withSaturation((p.dx / w).clamp(0.0, 1.0))
            .withValue(1 - (p.dy / h).clamp(0.0, 1.0)));
        return GestureDetector(
          onPanDown: (d) => at(d.localPosition),
          onPanUpdate: (d) => at(d.localPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(kRadiusControl),
            child: Stack(children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                        colors: [Colors.white, HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor()]),
                  ),
                ),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black]),
                  ),
                ),
              ),
              Positioned(
                left: hsv.saturation * w - 11,
                top: (1 - hsv.value) * h - 11,
                child: IgnorePointer(
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 4)],
                    ),
                  ),
                ),
              ),
            ]),
          ),
        );
      });
}

class _HueBar extends StatelessWidget {
  final double hue;
  final ValueChanged<double> onChanged;
  const _HueBar({required this.hue, required this.onChanged});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        void at(Offset p) => onChanged((p.dx / w).clamp(0.0, 1.0) * 359.9);
        return GestureDetector(
          onPanDown: (d) => at(d.localPosition),
          onPanUpdate: (d) => at(d.localPosition),
          child: SizedBox(
            height: 28,
            child: Stack(alignment: Alignment.centerLeft, children: [
              Container(
                height: 14,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  gradient: LinearGradient(colors: [
                    for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h % 360 * 1.0, 1, 1).toColor(),
                  ]),
                ),
              ),
              Positioned(
                left: hue / 360 * w - 14,
                child: IgnorePointer(
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 4)],
                    ),
                  ),
                ),
              ),
            ]),
          ),
        );
      });
}
