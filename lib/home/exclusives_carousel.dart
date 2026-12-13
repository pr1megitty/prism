import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../server_config.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

/// Picks the titles for the banner, following what the admin set on the server.
Future<List<Item>> loadHeroItems(HeroConfig c) async {
  List<Item> items;
  switch (c.mode) {
    case 'favourites':
      items = await api.byIds(c.ids);
      break;
    case 'collection':
      if (c.collectionId == null) {
        items = [];
      } else {
        items = (await api.children(c.collectionId!))
            .where((i) => i.type == 'Movie' || i.type == 'Series')
            .toList()
          ..shuffle();
      }
      break;
    case 'random':
      items = await api.randomPicks(c.count * 2, unplayedOnly: !c.showPlayed);
      break;
    default:
      items = await api.recentlyAdded(c.count * 2, unplayedOnly: !c.showPlayed);
  }
  if (!c.showPlayed) items = items.where((i) => !i.played).toList();
  items = items.where((i) => i.hasPrimary).toList();
  return items.take(c.count).toList();
}

/// The "Exclusives" poster coverflow. This follows the TBD Exclusive Style plugin's layout
/// number for number: perspective 500, five visible posters, centre poster 1.08x,
/// spacing 1.4 / 0.8 card widths (0.74 / 0.52 on narrow screens), 0.45 s ease, gold shimmer heading.
/// It has no background of its own, so your theme shows through.
class ExclusivesCarousel extends StatefulWidget {
  final List<Item> items;
  final String heading;
  final int autoplaySec;
  final double bannerHeight;
  const ExclusivesCarousel({
    super.key,
    required this.items,
    required this.heading,
    required this.autoplaySec,
    this.bannerHeight = 360,
  });

  @override
  State<ExclusivesCarousel> createState() => _ExclusivesCarouselState();
}

class _ExclusivesCarouselState extends State<ExclusivesCarousel> with TickerProviderStateMixin {
  late final AnimationController _move =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 450));
  late final AnimationController _shine =
      AnimationController(vsync: this, duration: const Duration(seconds: 3));

  double _from = 0, _to = 0;
  Timer? _timer;
  bool _hover = false;
  double? _downX;

  int get _n => widget.items.length;

  double get _pos => _from + (_to - _from) * Curves.ease.transform(_move.value);

  @override
  void initState() {
    super.initState();
    shellTab.addListener(_onTab);
    _onTab();
    if (widget.autoplaySec > 0 && _n > 1) {
      final ms = math.max(1500, widget.autoplaySec * 1000);
      _timer = Timer.periodic(Duration(milliseconds: ms), (_) {
        if (!mounted || _hover || shellTab.value != 0) return;
        _go(1);
      });
    }
  }

  void _onTab() {
    // the shimmer only runs while Home is showing
    if (shellTab.value == 0) {
      if (!_shine.isAnimating) _shine.repeat();
    } else {
      _shine.stop();
    }
  }

  @override
  void dispose() {
    shellTab.removeListener(_onTab);
    _timer?.cancel();
    _move.dispose();
    _shine.dispose();
    super.dispose();
  }

  void _go(double delta) {
    if (_n < 2) return;
    _from = _pos;
    _to = _to + delta;
    _move.forward(from: 0);
  }

  // ------------------------------------------------------------------ heading

  Widget _line(bool left) => Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 90),
          child: Container(
            height: 1,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: left
                    ? const [Colors.transparent, Color(0xFFE0A420)]
                    : const [Color(0xFFE0A420), Colors.transparent],
              ),
            ),
          ),
        ),
      );

  Widget _heading() {
    const letter = 22 * 0.42;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _line(true),
          const SizedBox(width: 18),
          Flexible(
            flex: 0,
            child: AnimatedBuilder(
              animation: _shine,
              builder: (context, _) => ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (rect) => const LinearGradient(
                  colors: [
                    Color(0xFFC98A0B),
                    Color(0xFFFFD75E),
                    Color(0xFFFFF6C8),
                    Color(0xFFFFD75E),
                    Color(0xFFC98A0B),
                  ],
                  stops: [0, 0.25, 0.5, 0.75, 1],
                  tileMode: TileMode.repeated,
                ).createShader(Rect.fromLTWH(
                    -_shine.value * 2 * rect.width, 0, 2 * rect.width, rect.height)),
                child: Padding(
                  padding: const EdgeInsets.only(left: letter),
                  child: Text(
                    widget.heading.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: letter,
                      color: Colors.white,
                      shadows: [Shadow(color: Color(0x8CFFC83C), blurRadius: 6)],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          _line(false),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ posters

  static double _opacity(double a) {
    if (a <= 1) return 1 - 0.28 * a;
    if (a <= 2) return 0.72 - 0.35 * (a - 1);
    if (a <= 2.5) return 0.37 * (1 - (a - 2) / 0.5);
    return 0;
  }

  Widget _poster(Item it, double d, double cardW, double cardH, double first, double next) {
    final a = d.abs();
    final x = (a <= 1 ? a * first : first + (a - 1) * next) * cardW * (d < 0 ? -1 : 1);
    final z = -a * 110;
    final s = 1 + 0.08 * math.max(0.0, 1 - a);
    final centre = a < 0.5;
    const metaH = 41.6; // the 2.6em the plugin reserves under each poster

    final m = Matrix4.identity()
      ..setEntry(3, 2, -1 / 500)
      ..translate(x, 0.0, z)
      ..scale(s, s, 1.0);

    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      bottom: 0,
      child: Center(
        child: Transform(
          alignment: Alignment.center,
          transform: m,
          child: Opacity(
            opacity: _opacity(a).clamp(0.0, 1.0),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (a < 0.5) {
                  openItem(context, it);
                } else {
                  _go(d.roundToDouble());
                }
              },
              child: SizedBox(
                width: cardW,
                height: cardH,
                child: Column(
                  children: [
                    Container(
                      width: cardW,
                      height: cardH - metaH,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        boxShadow: const [
                          BoxShadow(color: Color(0x8C000000), blurRadius: 18, offset: Offset(0, 6)),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.network(
                          api.imageUrl(it.id, h: 560),
                          fit: BoxFit.cover,
                          cacheWidth: (cardW * 2).round(),
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => Container(color: Colors.white10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Opacity(
                      opacity: centre ? 1 : 0.8,
                      child: Text(
                        it.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: centre ? 16.8 : 13.6,
                          fontWeight: centre ? FontWeight.w600 : FontWeight.w400,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _arrow(bool left) => Positioned(
        left: left ? 8 : null,
        right: left ? null : 8,
        top: 0,
        bottom: 0,
        child: Center(
          child: AnimatedOpacity(
            opacity: _hover ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: IgnorePointer(
              ignoring: !_hover,
              child: IconButton(
                onPressed: () => _go(left ? -1 : 1),
                icon: Icon(left ? Icons.chevron_left : Icons.chevron_right, size: 26),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0x73000000),
                  foregroundColor: Colors.white,
                  fixedSize: const Size(41.6, 41.6),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_n == 0) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final bannerH = widget.bannerHeight;
      final cardH = (bannerH * 0.85).roundToDouble();
      final cardW = ((cardH - 40) * 2 / 3).roundToDouble();
      final wide = w >= 900;
      final first = wide ? 1.4 : 0.74;
      final next = wide ? 0.8 : 0.52;

      return Column(
        children: [
          _heading(),
          SizedBox(
            height: bannerH,
            child: MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: Listener(
                onPointerDown: (e) => _downX = e.position.dx,
                onPointerUp: (e) {
                  final x0 = _downX;
                  _downX = null;
                  if (x0 == null) return;
                  final dx = e.position.dx - x0;
                  if (dx.abs() > 40) _go(dx < 0 ? 1 : -1);
                },
                child: ClipRect(
                  child: AnimatedBuilder(
                    animation: _move,
                    builder: (context, _) {
                      final pos = _pos;
                      final entries = <(double, Item)>[];
                      for (var i = 0; i < _n; i++) {
                        final raw = i - pos;
                        final d = raw - _n * (raw / _n).roundToDouble();
                        if (d.abs() <= 2.5) entries.add((d, widget.items[i]));
                      }
                      entries.sort((p, q) => q.$1.abs().compareTo(p.$1.abs())); // far ones first
                      return Stack(
                        children: [
                          for (final e in entries) _poster(e.$2, e.$1, cardW, cardH, first, next),
                          if (_n > 1 && w > 500) ...[_arrow(true), _arrow(false)],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    });
  }
}
