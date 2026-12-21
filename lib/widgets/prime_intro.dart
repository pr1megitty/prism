import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The intro on the sign-in screen: the three pieces of the PR1ME mark fly in and lock
/// together, hold, then the play triangle zooms at the viewer until it fills the screen and
/// dissolves, while the sign-in page (already laid out in [child]) settles in from a soft,
/// slightly zoomed blur. Tap to skip. Shapes are the paths in design/prime_mark.svg.
class PrimeIntro extends StatefulWidget {
  const PrimeIntro({super.key, required this.child});

  /// The sign-in page. It is built and laid out from the first frame; the intro only
  /// transforms it, so nothing moves when the intro ends.
  final Widget child;

  /// Plays once per signed-out visit; sign-out sets it back to false.
  static bool seen = false;

  @override
  State<PrimeIntro> createState() => _PrimeIntroState();
}

const double _totalMs = 2500;

class _PrimeIntroState extends State<PrimeIntro> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2500));
  late bool _done = PrimeIntro.seen;
  Timer? _start;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    if (_done) return;
    PrimeIntro.seen = true;
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed) _finish();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done || _scheduled) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _done = true; // reduced motion: straight to the sign-in form
      return;
    }
    // Begin on a short black beat after the first frame: the phone is still swapping out its
    // launch screen then and drops frames, which would eat the start of the motion.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _start = Timer(const Duration(milliseconds: 300), () {
        if (mounted && !_done) _c.forward();
      });
    });
    _scheduled = true;
  }

  void _finish() {
    if (!mounted || _done) return;
    _c.stop();
    setState(() => _done = true);
  }

  @override
  void dispose() {
    _start?.cancel();
    _c.dispose();
    super.dispose();
  }

  /// 0→1 between [from] and [to] ms, eased.
  static double _phase(double ms, double from, double to, Curve curve) =>
      curve.transform(((ms - from) / (to - from)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final mark = math.min(size.shortestSide * 0.5, 260.0);
    // Triangle's inscribed circle on the 1024 grid: centre (560, 481), radius ~34.
    // Scale it until that circle reaches the farthest screen corner.
    final dx = (560 - 512) / 1024 * mark, dy = (481 - 512) / 1024 * mark;
    final reach = math.sqrt(math.pow(size.width / 2 + dx.abs(), 2) + math.pow(size.height / 2 + dy.abs(), 2));
    final cover = reach / (34 / 1024 * mark) * 1.1;

    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, page) {
        final ms = _done ? _totalMs : _c.value * _totalMs;
        // pieces glide in 0–1250 ms (ease in and out, so nothing starts with a jolt), hold to
        // 1600, zoom to 2050, then the purple dissolves and the page settles by 2500
        final one = _phase(ms, 0, 1000, Curves.easeInOutCubic);
        final oneIn = _phase(ms, 0, 450, Curves.easeOut);
        final arc = _phase(ms, 150, 1150, Curves.easeInOutCubic);
        final arcIn = _phase(ms, 150, 600, Curves.easeOut);
        final play = _phase(ms, 550, 1250, const Cubic(0.34, 1.3, 0.64, 1)); // slight settle
        final zoom = _phase(ms, 1600, 2050, Curves.easeInCubic);
        final backdrop = _phase(ms, 1880, 2050, Curves.easeIn); // black until the triangle covers the screen
        final wash = _phase(ms, 1930, 2300, Curves.easeOut); // then the triangle's purple dissolves
        final reveal = _phase(ms, 1850, 2500, Curves.easeOutCubic);
        final blur = 14 * (1 - reveal);

        return Stack(fit: StackFit.expand, children: [
          ImageFiltered(
            enabled: blur > 0.05,
            imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: Transform.scale(scale: 1 + 0.08 * (1 - reveal), child: page),
          ),
          if (!_done)
            Semantics(
              button: true,
              label: 'Skip intro',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _finish,
                child: Stack(fit: StackFit.expand, children: [
                  Opacity(opacity: 1 - backdrop, child: const ColoredBox(color: Colors.black)),
                  Center(
                    child: SizedBox.square(
                      dimension: mark,
                      child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
                        Opacity(
                          opacity: oneIn * (1 - zoom),
                          child: Transform.translate(
                            offset: Offset(-0.22 * mark, 0.12 * mark) * (1 - one),
                            child: Transform.scale(
                              scale: 0.9 + 0.1 * one,
                              child: const CustomPaint(painter: _PartPainter(_Part.one)),
                            ),
                          ),
                        ),
                        Opacity(
                          opacity: arcIn * (1 - zoom),
                          child: Transform.translate(
                            offset: Offset(0.2 * mark, -0.12 * mark) * (1 - arc),
                            child: Transform.rotate(
                              angle: -0.18 * (1 - arc),
                              child: const CustomPaint(painter: _PartPainter(_Part.reverseC)),
                            ),
                          ),
                        ),
                        Opacity(
                          opacity: 1 - wash,
                          child: Transform.scale(
                            alignment: const Alignment(560 / 512 - 1, 481 / 512 - 1),
                            scale: math.max(play, 0) * (1 + (cover - 1) * zoom),
                            child: const CustomPaint(painter: _PartPainter(_Part.playTriangle)),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
        ]);
      },
    );
  }
}

enum _Part { one, reverseC, playTriangle }

class _PartPainter extends CustomPainter {
  const _PartPainter(this.part);
  final _Part part;

  static Paint _linear(Offset from, Offset to, List<Color> colors, [List<double>? stops]) =>
      Paint()..shader = ui.Gradient.linear(from, to, colors, stops);

  // Corners are rounded with short quadratic fillets (8–10 units) so the edges read smooth.
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1024, size.height / 1024);
    switch (part) {
      case _Part.one:
        final p = Path()
          ..moveTo(245.7, 532.9)
          ..lineTo(336.4, 507.7)
          ..quadraticBezierTo(346, 505, 346, 515)
          ..lineTo(346, 780)
          ..quadraticBezierTo(346, 790, 354.9, 785.5)
          ..lineTo(444.1, 740.5)
          ..quadraticBezierTo(453, 736, 453, 726)
          ..lineTo(453, 392)
          ..quadraticBezierTo(453, 384, 446.5, 388.6)
          ..lineTo(244.5, 530.4)
          ..quadraticBezierTo(238, 535, 245.7, 532.9)
          ..close();
        canvas.drawPath(
            p, _linear(const Offset(238, 384), const Offset(303, 790), const [Color(0xFFA47DFF), Color(0xFF5A2DEB)]));
      case _Part.reverseC:
        // the underside (darker fold, lightening down the leg), then the white top band over it
        final under = Path()
          ..moveTo(234, 430.7)
          ..lineTo(392.5, 289.6)
          ..quadraticBezierTo(400, 283, 410, 283)
          ..lineTo(690, 282)
          ..cubicTo(765, 284, 814, 355, 814, 450)
          ..cubicTo(814, 520, 780, 575, 700, 620)
          ..lineTo(488, 721.7)
          ..quadraticBezierTo(479, 726, 479, 716)
          ..lineTo(479, 635)
          ..quadraticBezierTo(479, 627, 486.1, 623.3)
          ..lineTo(600, 563)
          ..cubicTo(640, 542, 680, 520, 697, 500)
          ..cubicTo(716, 470, 714, 420, 667, 380)
          ..lineTo(480, 376)
          ..cubicTo(400, 377, 300, 405, 235.3, 432.8)
          ..quadraticBezierTo(228, 436, 234, 430.7)
          ..close();
        canvas.drawPath(
            under,
            _linear(const Offset(810, 460), const Offset(480, 720),
                const [Color(0xFF5E4BC8), Color(0xFFB3A6F2), Color(0xFFEEEAFD)], const [0, 0.45, 1]));
        final band = Path()
          ..moveTo(234, 430.7)
          ..lineTo(392.5, 289.6)
          ..quadraticBezierTo(400, 283, 410, 283)
          ..lineTo(690, 282)
          ..cubicTo(765, 284, 814, 355, 814, 450)
          ..lineTo(813, 480)
          ..cubicTo(795, 445, 745, 395, 667, 380)
          ..lineTo(480, 376)
          ..cubicTo(400, 377, 300, 405, 235.3, 432.8)
          ..quadraticBezierTo(228, 436, 234, 430.7)
          ..close();
        canvas.drawPath(
            band,
            _linear(const Offset(800, 300), const Offset(230, 440),
                const [Color(0xFFFFFFFF), Color(0xFFE6E0FB), Color(0xFFB9A4F6)], const [0, 0.5, 1]));
      case _Part.playTriangle:
        final p = Path()
          ..moveTo(520, 428)
          ..quadraticBezierTo(520, 413, 533, 422)
          ..lineTo(628, 472)
          ..quadraticBezierTo(641, 480, 628, 488)
          ..lineTo(533, 543)
          ..quadraticBezierTo(520, 552, 520, 537)
          ..close();
        canvas.drawPath(
            p, _linear(const Offset(520, 413), const Offset(641, 552), const [Color(0xFFA57BFF), Color(0xFF6A35F2)]));
    }
  }

  @override
  bool shouldRepaint(_PartPainter old) => old.part != part;
}
