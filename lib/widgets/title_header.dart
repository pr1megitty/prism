import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../disk_cache.dart';
import '../theme.dart';

/// The top of a title's or collection's page: its backdrop, fading into the page. On wide windows
/// the poster and [info] lie over it; on phones [info] is null and follows under the picture.
class TitleHeader extends StatelessWidget {
  final String? backdrop;
  final Widget poster;
  final Widget? info;
  const TitleHeader({super.key, this.backdrop, required this.poster, this.info});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = info != null;
    final h = wide ? math.max(480.0, math.min(size.height * 0.66, 600.0)) : size.width * 9 / 16;
    return SizedBox(
      height: h,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: kSurface),
          if (backdrop != null)
            serverImage(backdrop!,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.35),
                errorBuilder: (_, __, ___) => const SizedBox()),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [kBg.withAlpha(wide ? 235 : 60), kBg.withAlpha(wide ? 130 : 0), Colors.transparent],
                stops: const [0, 0.55, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black38, Colors.transparent, kBg],
                stops: const [0, 0.4, 1],
              ),
            ),
          ),
          if (wide)
            Padding(
              padding: const EdgeInsets.fromLTRB(56, 0, 56, 30),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  poster,
                  const SizedBox(width: 36),
                  Expanded(
                    child: SingleChildScrollView(
                      reverse: true,
                      physics: const NeverScrollableScrollPhysics(),
                      child: info,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class TitlePoster extends StatelessWidget {
  final String? url;
  final bool wide; // an episode's still
  const TitlePoster({super.key, this.url, this.wide = false});

  @override
  Widget build(BuildContext context) => Container(
        width: wide ? 320 : 210,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kRadiusArt),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 28, offset: Offset(0, 12))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(kRadiusArt),
          child: AspectRatio(
            aspectRatio: wide ? 16 / 9 : 2 / 3,
            child: url == null
                ? Container(color: kSurface)
                : serverImage(url!,
                    fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: kSurface)),
          ),
        ),
      );
}

/// A small fact beside a title: a resolution, a genre, or (outlined) the age rating.
Widget metaChip(String text, {bool outlined = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: outlined ? null : Colors.white12,
        border: outlined ? Border.all(color: kText3) : null,
        borderRadius: BorderRadius.circular(outlined ? 3 : 20),
      ),
      child: Text(text,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kText2)),
    );
