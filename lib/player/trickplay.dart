import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';

/// One seek-preview thumbnail, cut out of the server's tiled trickplay sheet.
class TrickThumb extends StatelessWidget {
  final String itemId;
  final TrickplayInfo trick;
  final Duration at;
  final double width;
  const TrickThumb({
    super.key,
    required this.itemId,
    required this.trick,
    required this.at,
    this.width = 160,
  });

  @override
  Widget build(BuildContext context) {
    final idx = (at.inMilliseconds ~/ trick.intervalMs).clamp(0, math.max(0, trick.count - 1)).toInt();
    final per = trick.tileW * trick.tileH;
    final sheet = idx ~/ per;
    final inSheet = idx % per;
    final col = inSheet % trick.tileW;
    final row = inSheet ~/ trick.tileW;
    final scale = width / trick.thumbW;
    final h = trick.thumbH * scale;
    final sheetW = trick.tileW * trick.thumbW * scale;
    final sheetH = trick.tileH * trick.thumbH * scale;

    return ClipRRect(
      borderRadius: BorderRadius.circular(kRadiusArt),
      child: SizedBox(
        width: width,
        height: h,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            minHeight: 0,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Transform.translate(
              offset: Offset(-col * trick.thumbW * scale, -row * trick.thumbH * scale),
              child: Image.network(
                api.trickplayUrl(itemId, trick, sheet),
                width: sheetW,
                height: sheetH,
                fit: BoxFit.fill,
                cacheWidth: sheetW.round(),
                filterQuality: FilterQuality.low,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => const SizedBox(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
