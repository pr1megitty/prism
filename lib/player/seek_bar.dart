import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'trickplay.dart';

/// Seek bar with chapter gaps, buffered range and a trickplay preview on hover or drag.
class SeekBar extends StatefulWidget {
  final Duration position, duration, buffered;
  final List<Duration> chapterStarts;

  /// Chapters with pictures serve as the preview when the server has no trickplay sheets.
  final List<Chapter> chapters;
  final String itemId;
  final TrickplayInfo? trick;
  final ValueChanged<Duration> onSeek;

  const SeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.chapterStarts,
    this.chapters = const [],
    required this.itemId,
    required this.trick,
    required this.onSeek,
  });

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _hover;
  double? _drag;

  Duration _at(double f) =>
      Duration(milliseconds: (f * widget.duration.inMilliseconds).round());

  @override
  Widget build(BuildContext context) {
    final durMs = widget.duration.inMilliseconds;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      double frac(double dx) => (dx / w).clamp(0.0, 1.0);
      final playedFrac =
          durMs <= 0 ? 0.0 : (widget.position.inMilliseconds / durMs).clamp(0.0, 1.0);
      final bufFrac =
          durMs <= 0 ? 0.0 : (widget.buffered.inMilliseconds / durMs).clamp(0.0, 1.0);
      final shown = _drag ?? _hover;

      return MouseRegion(
        onHover: (e) => setState(() => _hover = frac(e.localPosition.dx)),
        onExit: (_) => setState(() => _hover = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (durMs > 0) widget.onSeek(_at(frac(d.localPosition.dx)));
          },
          onHorizontalDragStart: (d) => setState(() => _drag = frac(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) => setState(() => _drag = frac(d.localPosition.dx)),
          onHorizontalDragEnd: (_) {
            final f = _drag;
            setState(() => _drag = null);
            if (f != null && durMs > 0) widget.onSeek(_at(f));
          },
          onHorizontalDragCancel: () => setState(() => _drag = null),
          child: SizedBox(
            height: 34,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _BarPainter(
                      played: _drag ?? playedFrac,
                      buffered: bufFrac,
                      active: shown != null,
                      chapters: [
                        for (final s in widget.chapterStarts)
                          if (durMs > 0) s.inMilliseconds / durMs,
                      ],
                    ),
                  ),
                ),
                if (shown != null && durMs > 0) _preview(w, shown),
              ],
            ),
          ),
        ),
      );
    });
  }

  /// The last chapter that starts at or before [t] and has a picture.
  Chapter? _chapterAt(Duration t) {
    Chapter? best;
    for (final c in widget.chapters) {
      if (c.imageTag == null || c.imageTag!.isEmpty) continue;
      if (c.start <= t) best = c;
    }
    return best;
  }

  Widget _preview(double w, double f) {
    final t = _at(f);
    const tw = 176.0;
    final left = (f * w - tw / 2).clamp(0.0, math.max(0.0, w - tw)).toDouble();
    return Positioned(
      left: left,
      bottom: 40,
      width: tw,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.trick != null)
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(kRadiusArt + 1),
                  border: Border.all(color: Colors.white24),
                ),
                child: TrickThumb(itemId: widget.itemId, trick: widget.trick!, at: t, width: tw - 2),
              )
            else if (_chapterAt(t) != null)
              Container(
                width: tw,
                height: (tw - 2) * 9 / 16 + 2,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(kRadiusArt + 1),
                  border: Border.all(color: Colors.white24),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(kRadiusArt),
                  child: Image.network(
                    api.chapterImageUrl(widget.itemId, _chapterAt(t)!.index, _chapterAt(t)!.imageTag!),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black54),
                  ),
                ),
              ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(fmt(t),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ],
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  final double played, buffered;
  final bool active;
  final List<double> chapters;
  _BarPainter(
      {required this.played,
      required this.buffered,
      required this.active,
      required this.chapters});

  @override
  void paint(Canvas canvas, Size size) {
    final h = active ? 6.0 : 4.0;
    final cy = size.height / 2;
    final track = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, cy - h / 2, size.width, h), Radius.circular(h / 2));

    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRect(track.outerRect, Paint()..color = Colors.white24);
    canvas.drawRect(
        Rect.fromLTWH(0, cy - h / 2, size.width * buffered, h), Paint()..color = Colors.white.withValues(alpha: 0.38));
    canvas.drawRect(
        Rect.fromLTWH(0, cy - h / 2, size.width * played, h), Paint()..color = kAccent);
    final gap = Paint()
      ..color = Colors.black54
      ..strokeWidth = 2;
    for (final f in chapters) {
      if (f <= 0.001 || f >= 0.999) continue;
      final x = f * size.width;
      canvas.drawLine(Offset(x, cy - h / 2), Offset(x, cy + h / 2), gap);
    }
    canvas.restore();

    if (active) {
      canvas.drawCircle(Offset(size.width * played, cy), 11, Paint()..color = kAccent.withValues(alpha: 0.35));
      canvas.drawCircle(Offset(size.width * played, cy), 7, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_BarPainter o) =>
      o.played != played || o.buffered != buffered || o.active != active || o.chapters != chapters;
}

/// The time beside the seek bar: at least [minWidth] wide, wider when "-1:29:20" needs it, never two lines.
class TimeLabel extends StatelessWidget {
  final String text;
  final double minWidth;
  final TextStyle style;
  final bool end;
  const TimeLabel(this.text, {super.key, required this.minWidth, required this.style, this.end = false});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth),
        child: Padding(
          padding: EdgeInsets.only(left: end ? 6 : 0, right: end ? 0 : 6),
          child: Text(text,
              maxLines: 1,
              softWrap: false,
              textAlign: end ? TextAlign.right : TextAlign.left,
              style: style),
        ),
      );
}
