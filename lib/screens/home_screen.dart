import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../home/exclusives_carousel.dart';
import '../server_config.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'player_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final Future<List<Item>> _views = api.views();

  @override
  void initState() {
    super.initState();
    serverConfig.load();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: libraryChanged,
      builder: (context, v, _) => ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          _Banner(key: ValueKey('banner$v')),
          ItemRow(
            key: ValueKey('resume$v'),
            title: 'Continue watching',
            loader: api.resume,
            wide: true,
            removable: true,
          ),
          ItemRow(title: 'Libraries', loader: api.views, wide: true),
          FutureBuilder<List<Item>>(
            future: _views,
            builder: (context, snap) => Column(
              children: [
                for (final lib in snap.data ?? const <Item>[])
                  ItemRow(
                    key: ValueKey('${lib.id}-$v'),
                    title: 'Latest in ${lib.name}',
                    loader: () => api.latest(lib.id),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The home banner. What it shows is decided by the admin (Settings > Admin > Home banner).
class _Banner extends StatelessWidget {
  const _Banner({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: serverConfigChanged,
      builder: (context, _, __) {
        if (!serverConfig.loaded) return const SizedBox(height: 120);
        final c = serverConfig.hero;
        switch (c.mode) {
          case 'off':
            return const SizedBox(height: 12);
          case 'continue':
            return const _ContinueHero();
          default:
            return _ExclusivesLoader(key: ValueKey('${c.toJson()}'), config: c);
        }
      },
    );
  }
}

class _ExclusivesLoader extends StatefulWidget {
  final HeroConfig config;
  const _ExclusivesLoader({super.key, required this.config});
  @override
  State<_ExclusivesLoader> createState() => _ExclusivesLoaderState();
}

class _ExclusivesLoaderState extends State<_ExclusivesLoader> {
  late final Future<List<Item>> _f = loadHeroItems(widget.config);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 800;
    return FutureBuilder<List<Item>>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return SizedBox(height: widget.config.height + 40);
        }
        final items = snap.data ?? const <Item>[];
        if (items.isEmpty) return const SizedBox(height: 16);
        return ExclusivesCarousel(
          items: items,
          heading: widget.config.heading,
          autoplaySec: widget.config.autoplay,
          bannerHeight: widget.config.height * phoneScale(context),
        );
      },
    );
  }
}

/// The classic banner: your next title to continue.
class _ContinueHero extends StatefulWidget {
  const _ContinueHero();
  @override
  State<_ContinueHero> createState() => _ContinueHeroState();
}

class _ContinueHeroState extends State<_ContinueHero> {
  late final Future<Item?> _f = _load();

  Future<Item?> _load() async {
    try {
      final r = await api.resume();
      if (r.isNotEmpty) return r.first;
      final views = await api.views();
      for (final v in views) {
        final l = await api.latest(v.id);
        if (l.isNotEmpty) return l.first;
      }
    } catch (_) {}
    return null;
  }

  void _play(BuildContext context, Item item) {
    final r = item.resumePosition;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
            item: item, start: r > const Duration(seconds: 10) ? r : Duration.zero),
      ),
    ).then((_) => libraryChanged.value++);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 800;
    final h = (wide ? 380.0 : 300.0) * phoneScale(context);
    return FutureBuilder<Item?>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Container(height: h, color: kSurface);
        }
        final item = snap.data;
        if (item == null) return const SizedBox(height: 24);
        return _hero(context, item, h);
      },
    );
  }

  Widget _hero(BuildContext context, Item item, double h) {
    final isEp = item.type == 'Episode';
    final title = isEp ? (item.seriesName ?? item.name) : item.name;
    final sub = isEp ? '${item.subtitle.split(' · ').first}  ·  ${item.name}' : item.subtitle;
    final resumable = item.resumePosition > const Duration(seconds: 10);
    final label = item.progress != null ? 'CONTINUE WATCHING' : 'FEATURED';
    final img = item.hasBackdrop || item.hasPrimary
        ? api.imageUrl(item.id, type: item.hasBackdrop ? 'Backdrop' : 'Primary', h: 900)
        : null;

    return SizedBox(
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: kSurface),
          if (img != null)
            Image.network(img,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                errorBuilder: (_, __, ___) => const SizedBox()),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [kBg.withAlpha(235), kBg.withAlpha(120), Colors.transparent],
                stops: const [0, 0.5, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, kBg],
                stops: [0.6, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 28),
            child: Align(
              alignment: Alignment.bottomLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: TextStyle(
                            color: kAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.4)),
                    const SizedBox(height: 6),
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
                    if (sub.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(sub, style: const TextStyle(color: Colors.white70)),
                      ),
                    if ((item.overview ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(item.overview!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white60, height: 1.4)),
                      ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        if (item.isPlayable)
                          FilledButton.icon(
                            onPressed: () => _play(context, item),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(resumable ? 'Resume' : 'Play'),
                            style: FilledButton.styleFrom(minimumSize: const Size(130, 46)),
                          ),
                        if (item.isPlayable) const SizedBox(width: 12),
                        OutlinedButton(
                          onPressed: () => openItem(context, item),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(110, 46)),
                          child: Text(item.isPlayable ? 'Details' : 'Open'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
