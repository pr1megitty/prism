import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../server_config.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

const Color _gold = Color(0xFFFFD36B);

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

/// A 3D poster carousel: the middle title is large, the ones beside it tilt away.
class ExclusivesCarousel extends StatefulWidget {
  final List<Item> items;
  final String heading;
  final int autoplaySec;
  const ExclusivesCarousel({
    super.key,
    required this.items,
    required this.heading,
    required this.autoplaySec,
  });

  @override
  State<ExclusivesCarousel> createState() => _ExclusivesCarouselState();
}

class _ExclusivesCarouselState extends State<ExclusivesCarousel> {
  static const int _loops = 2000; // lets the carousel wrap around forever
  PageController? _pc;
  bool? _wide;
  Timer? _timer;
  bool _hover = false;
  DateTime _pausedUntil = DateTime.fromMillisecondsSinceEpoch(0);

  int get _n => widget.items.length;
  int get _initialPage => (_loops ~/ 2) * _n;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wide = MediaQuery.of(context).size.width >= 800;
    if (_pc == null || _wide != wide) {
      _pc?.dispose();
      _wide = wide;
      _pc = PageController(viewportFraction: wide ? 0.2 : 0.52, initialPage: _initialPage);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.autoplaySec > 0 && widget.items.length > 1) {
      _timer = Timer.periodic(Duration(seconds: widget.autoplaySec), (_) {
        if (!mounted || _hover || DateTime.now().isBefore(_pausedUntil)) return;
        _pc?.nextPage(duration: const Duration(milliseconds: 700), curve: Curves.easeInOutCubic);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pc?.dispose();
    super.dispose();
  }

  void _pause() => _pausedUntil = DateTime.now().add(const Duration(seconds: 8));

  void _step(int dir) {
    _pause();
    final pc = _pc;
    if (pc == null) return;
    if (dir > 0) {
      pc.nextPage(duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    } else {
      pc.previousPage(duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  Widget _heading() {
    Widget line(bool left) => Container(
          width: 110,
          height: 1,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: left ? Alignment.centerLeft : Alignment.centerRight,
              end: left ? Alignment.centerRight : Alignment.centerLeft,
              colors: [Colors.transparent, _gold],
            ),
          ),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        line(true),
        const SizedBox(width: 18),
        Flexible(
          child: Text(
            widget.heading.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _gold,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: 8,
              shadows: [Shadow(color: _gold.withAlpha(120), blurRadius: 16)],
            ),
          ),
        ),
        const SizedBox(width: 18),
        line(false),
      ],
    );
  }

  Widget _page(int index) {
    final pc = _pc!;
    return AnimatedBuilder(
      animation: pc,
      builder: (context, _) {
        final page = (pc.hasClients && pc.position.haveDimensions)
            ? (pc.page ?? _initialPage.toDouble())
            : _initialPage.toDouble();
        final delta = (index - page).clamp(-3.0, 3.0);
        final a = delta.abs();
        final scale = (1.0 - a * 0.17).clamp(0.55, 1.0);
        final opacity = (1.0 - a * 0.42).clamp(0.22, 1.0);
        final it = widget.items[index % _n];
        final center = a < 0.5;

        final m = Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..rotateY(-delta * 0.42)
          ..scale(scale);

        return Transform(
          alignment: Alignment.center,
          transform: m,
          child: Opacity(
            opacity: opacity,
            child: RepaintBoundary(
              child: LayoutBuilder(builder: (context, c) {
                final ph = math.max(120.0, c.maxHeight - 58);
                final pw = math.min(ph * 2 / 3, c.maxWidth * 0.94);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (center) {
                      openItem(context, it);
                    } else {
                      _pause();
                      _pc?.animateToPage(index,
                          duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
                    }
                  },
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: pw,
                        height: pw * 1.5,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: center ? _gold.withAlpha(70) : Colors.black54,
                              blurRadius: center ? 30 : 14,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.network(
                            api.imageUrl(it.id, h: 520),
                            fit: BoxFit.cover,
                            cacheWidth: 420,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) => Container(color: kSurface),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: pw + 30,
                        child: Text(
                          it.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: center ? 17 : 13,
                            fontWeight: center ? FontWeight.w800 : FontWeight.w500,
                            color: center ? Colors.white : Colors.white60,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
        );
      },
    );
  }

  Widget _arrow(bool left) => Positioned(
        top: 0,
        bottom: 40,
        left: left ? 14 : null,
        right: left ? null : 14,
        child: Center(
          child: AnimatedOpacity(
            opacity: _hover ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: IgnorePointer(
              ignoring: !_hover,
              child: IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                onPressed: () => _step(left ? -1 : 1),
                icon: Icon(left ? Icons.chevron_left : Icons.chevron_right),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 800;
    final h = wide ? 470.0 : 400.0;
    if (_pc == null || _n == 0) return SizedBox(height: h);

    return Container(
      height: h,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF3A0B14), Color(0xFF240913), kBg],
          stops: [0, 0.65, 1],
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 22),
          _heading(),
          const SizedBox(height: 10),
          Expanded(
            child: MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: Stack(
                children: [
                  NotificationListener<ScrollStartNotification>(
                    onNotification: (_) {
                      _pause();
                      return false;
                    },
                    child: PageView.builder(
                      controller: _pc,
                      clipBehavior: Clip.none,
                      itemCount: _n * _loops,
                      itemBuilder: (_, i) => _page(i),
                    ),
                  ),
                  if (_n > 1) ...[_arrow(true), _arrow(false)],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
