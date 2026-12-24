import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../disk_cache.dart';
import '../server_config.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

/// Picks the titles for the banner, following what the admin set on the server.
Future<List<Item>> loadHeroItems(HeroConfig c) async => _pick(
    c,
    switch (c.mode) {
      'favourites' => await api.byIds(c.ids, keep: 'hero'),
      'collection' =>
        c.collectionId == null ? <Item>[] : await api.children(c.collectionId!, keep: 'hero'),
      'random' => await api.randomPicks(c.count * 2, unplayedOnly: !c.showPlayed, keep: 'hero'),
      _ => await api.recentlyAdded(c.count * 2, unplayedOnly: !c.showPlayed, keep: 'hero'),
    });

List<Item> _pick(HeroConfig c, List<Item> items) {
  if (c.mode == 'favourites') items = JellyfinApi.inOrder(c.ids, items);
  if (c.mode == 'collection') {
    items = items.where((i) => i.type == 'Movie' || i.type == 'Series').toList()..shuffle();
  }
  if (!c.showPlayed) items = items.where((i) => !i.played).toList();
  items = items.where((i) => i.hasPrimary).toList();
  return items.take(c.count).toList();
}

/// What the banner shows: the titles, the settings to draw them with, and for seasons and
/// episodes the poster and label to use (the plugin shows the season or series poster).
class HeroLoad {
  final List<Item> items;
  final HeroConfig config;
  final Map<String, String> images, names; // by item id without dashes
  const HeroLoad(this.items, this.config, {this.images = const {}, this.names = const {}});
}

/// Mode "server": exactly what the TBD Exclusive Style plugin serves Jellyfin Web, in its order
/// (custom or shuffled) and with its heading, autoplay and height. Other modes: PR1ME's own.
Future<HeroLoad> loadHero(HeroConfig c) async {
  if (c.mode != 'server') return HeroLoad(await loadHeroItems(c), c);
  final j = await api.tbdExclusive();
  if (j == null) return HeroLoad(const [], c);
  return _plugin(c, j, await api.byIds([for (final e in _entries(j)) '${e['id']}'], keep: 'hero'));
}

/// The banner as it was at the last start, or null.
HeroLoad? keptHero(HeroConfig c) {
  try {
    final items = api.kept('hero');
    if (items == null) return null;
    if (c.mode != 'server') return HeroLoad(_pick(c, items), c);
    final j = diskCache.kept('heroPlugin');
    if (j is! Map<String, dynamic>) return null;
    return _plugin(c, j, JellyfinApi.inOrder([for (final e in _entries(j)) '${e['id']}'], items));
  } catch (_) {
    return null;
  }
}

List<Map> _entries(Map<String, dynamic> j) =>
    [for (final e in (j['favourites'] as List?) ?? const []) if (e is Map) e];

HeroLoad _plugin(HeroConfig c, Map<String, dynamic> j, List<Item> items) {
  String key(Object? id) => '$id'.replaceAll('-', '');
  final list = _entries(j);
  final heading = '${j['heading'] ?? ''}'.trim();
  return HeroLoad(
    items,
    c.copyWith(
      heading: heading.isEmpty ? 'Exclusives' : heading,
      autoplay: j['autoplay'] == false ? 0 : (((j['autoplayInterval'] as num?) ?? 10000) / 1000).round(),
      height: ((j['bannerHeight'] as num?) ?? c.height).toDouble().clamp(240.0, 560.0).toDouble(),
      count: items.length,
    ),
    images: {for (final e in list) key(e['id']): '${e['imageId'] ?? e['id']}'},
    names: {for (final e in list) key(e['id']): '${e['name'] ?? ''}'},
  );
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
  final Map<String, String> images, names;
  const ExclusivesCarousel({
    super.key,
    required this.items,
    this.images = const {},
    this.names = const {},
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

  double _from = 0, _to = 0;
  Timer? _timer;
  bool _hover = false;
  double? _downX;

  int get _n => widget.items.length;

  double get _pos => _from + (_to - _from) * Curves.ease.transform(_move.value);

  @override
  void initState() {
    super.initState();
    if (widget.autoplaySec > 0 && _n > 1) {
      final ms = math.max(1500, widget.autoplaySec * 1000);
      _timer = Timer.periodic(Duration(milliseconds: ms), (_) {
        // rests while you point at it, while Home is hidden, and when the system asks for less motion
        if (!mounted || _hover || shellTab.value != 0 || Motion.reduced(context)) return;
        _go(1);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _move.dispose();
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
                colors: left ? const [Colors.transparent, kGold] : const [kGold, Colors.transparent],
              ),
            ),
          ),
        ),
      );

  /// Static warm gold, as the jellyfin-tbd-exclusive-style heading looks at rest: no shimmer.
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
            child: ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [kGoldLight, kGold],
              ).createShader(rect),
              child: Padding(
                padding: const EdgeInsets.only(left: letter),
                child: Text(
                  widget.heading.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: display(22, weight: 800, width: 100).copyWith(
                    letterSpacing: letter,
                    color: Colors.white,
                    shadows: const [Shadow(color: Color(0x59FFC83C), blurRadius: 6)],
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
                        borderRadius: BorderRadius.circular(kRadiusArt),
                        boxShadow: const [
                          BoxShadow(color: Color(0x8C000000), blurRadius: 18, offset: Offset(0, 6)),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(kRadiusArt),
                        child: serverImage(
                          api.imageUrl(widget.images[it.id] ?? it.id, h: 560),
                          fit: BoxFit.cover,
                          cacheWidth: (cardW * 2).round(),
                          errorBuilder: (_, __, ___) => ColoredBox(color: kSurface),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Opacity(
                      opacity: centre ? 1 : 0.8,
                      child: Text(
                        widget.names[it.id] ?? it.name,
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
