import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../disk_cache.dart';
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

/// Home opens with what it showed last time (see DiskCache) and every part then updates in place:
/// nothing is taken off the screen while its replacement loads.
class _HomeScreenState extends State<HomeScreen> {
  List<Item>? _views = api.kept('views');
  Object? _error; // the server can't be reached and there is nothing to show
  Timer? _again;

  @override
  void initState() {
    super.initState();
    libraryChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    _again?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _again?.cancel();
    serverConfig.load(force: true); // the app can stay open for days: see what the admin changed
    try {
      final v = await api.views();
      if (!mounted) return;
      final back = _error != null;
      setState(() {
        _views = v;
        _error = null;
      });
      if (back) libraryChanged.value++; // the rows gave up too
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      _again = Timer(const Duration(seconds: 10), _load);
    }
  }

  @override
  Widget build(BuildContext context) {
    final views = _views;
    if (views == null && _error != null) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Home didn’t load',
        message: friendlyError(_error!),
        onAction: _load,
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        const _Banner(),
        ItemRow(
          title: 'Continue watching',
          loader: api.resume,
          keep: 'resume',
          wide: true,
          removable: true,
          playDirect: true,
        ),
        ItemRow(title: 'Libraries', loader: api.views, keep: 'views', wide: true),
        for (final lib in views ?? const <Item>[])
          ItemRow(
            key: ValueKey(lib.id),
            title: 'Latest in ${lib.name}',
            loader: () => api.latest(lib.id),
            keep: 'latest ${lib.id}',
          ),
      ],
    );
  }
}

/// The status bar gap and, on phones and tablets, the PR1ME wordmark (the sidebar has the logo on desktop).
class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter(context), MediaQuery.paddingOf(context).top + 10, 110, 6),
      child: SizedBox(
        height: 44,
        child: isWide(context)
            ? null
            : Row(children: [
                Text('PR1ME', style: display(20, weight: 800, width: 80).copyWith(letterSpacing: 0.8)),
              ]),
      ),
    );
  }
}

/// The home banner. What it shows is decided by the admin (Settings > Admin > Home banner).
class _Banner extends StatelessWidget {
  const _Banner();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: serverConfigChanged,
      builder: (context, _, __) {
        final c = serverConfig.hero;
        if (serverConfig.loaded && c.mode == 'continue') return const _ContinueHero();
        // Everything else sits under a top bar that leaves room for the avatar.
        return Column(children: [
          const _TopBar(),
          if (!serverConfig.loaded)
            const SizedBox(height: 120)
          else if (c.mode != 'off')
            _ExclusivesLoader(key: ValueKey('${c.toJson()}'), config: c),
        ]);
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

class _ExclusivesLoaderState extends State<_ExclusivesLoader> with AutomaticKeepAliveClientMixin {
  late HeroLoad? _r = keptHero(widget.config);
  Timer? _again;

  @override
  bool get wantKeepAlive => true; // see ItemRow

  @override
  void initState() {
    super.initState();
    libraryChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    _again?.cancel();
    super.dispose();
  }

  static String _what(HeroLoad r) => [
        r.config.heading,
        r.config.autoplay,
        r.config.height,
        ...[for (final i in r.items) i.id]..sort(),
      ].join('|');

  Future<void> _load() async {
    _again?.cancel();
    try {
      final r = await loadHero(widget.config);
      final old = _r;
      // The same titles in another order, or another random pick, would swap posters under the
      // viewer's eyes: those wait for the next start.
      if (!mounted || (old != null && old.items.isNotEmpty && (widget.config.mode == 'random' || _what(old) == _what(r)))) {
        return;
      }
      setState(() => _r = r);
    } catch (_) {
      if (mounted) _again = Timer(const Duration(seconds: 10), _load);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final r = _r;
    if (r == null) return SizedBox(height: widget.config.height * phoneScale(context) + 40);
    if (r.items.isEmpty) return const SizedBox(height: 16);
    return ExclusivesCarousel(
      key: ValueKey(_what(r)),
      items: r.items,
      images: r.images,
      names: r.names,
      heading: r.config.heading,
      autoplaySec: r.config.autoplay,
      bannerHeight: r.config.height * phoneScale(context),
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
  late Item? _item = api.kept('resume')?.firstOrNull;
  late bool _loaded = _item != null;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    libraryChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    _again?.cancel();
    super.dispose();
  }

  Future<Item?> _find() async {
    final r = await api.resume();
    if (r.isNotEmpty) return r.first;
    for (final v in await api.views()) {
      final l = await api.latest(v.id);
      if (l.isNotEmpty) return l.first;
    }
    return null;
  }

  Future<void> _load() async {
    _again?.cancel();
    try {
      final it = await _find();
      if (!mounted) return;
      setState(() {
        _item = it;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) _again = Timer(const Duration(seconds: 10), _load);
    }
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
    final size = MediaQuery.sizeOf(context);
    final h = switch (sizeClass(context)) {
      SizeClass.compact => (size.width * 1.1).clamp(320.0, 480.0),
      SizeClass.medium => 400.0,
      _ => (size.height * 0.6).clamp(380.0, 560.0),
    };
    if (!_loaded) return Container(height: h, color: kSurface);
    final item = _item;
    return item == null ? const _TopBar() : _hero(context, item, h);
  }

  Widget _hero(BuildContext context, Item item, double h) {
    final compact = sizeClass(context) == SizeClass.compact;
    final isEp = item.type == 'Episode';
    final title = isEp ? (item.seriesName ?? item.name) : item.name;
    final left = item.runtime - item.resumePosition;
    final meta = [
      if (isEp) item.subtitle.split(' · ').first,
      if (!isEp && item.year != null) '${item.year}',
      if (item.progress != null && left > const Duration(minutes: 1))
        '${fmtRuntime(left)} left'
      else if (item.runtime > Duration.zero)
        fmtRuntime(item.runtime),
    ].where((e) => e.isNotEmpty).join('  ·  ');
    final resumable = item.resumePosition > const Duration(seconds: 10);
    final label = item.progress != null ? 'Continue watching' : 'Featured';
    final img = item.hasBackdrop || item.hasPrimary
        ? api.imageUrl(item.id, type: item.hasBackdrop ? 'Backdrop' : 'Primary', h: 900)
        : null;
    final g = gutter(context);
    final align = compact ? CrossAxisAlignment.center : CrossAxisAlignment.start;

    return SizedBox(
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: kSurface),
          if (img != null)
            serverImage(img,
                fit: BoxFit.cover,
                alignment: compact ? Alignment.center : Alignment.topCenter,
                errorBuilder: (_, __, ___) => const SizedBox()),
          // scrims: only what the text needs
          if (!compact)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [kBg.withValues(alpha: 0.95), kBg.withValues(alpha: 0.55), kBg.withValues(alpha: 0)],
                  stops: const [0, 0.42, 0.78],
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black.withValues(alpha: 0.45), Colors.transparent, Colors.transparent, kBg],
                stops: [0, 0.22, compact ? 0.42 : 0.55, 1],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(g, 0, g, compact ? 20 : 32),
            child: Align(
              alignment: compact ? Alignment.bottomCenter : Alignment.bottomLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: align,
                  children: [
                    Text(label.toUpperCase(), style: T.overline),
                    const SizedBox(height: 6),
                    Text(title.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: compact ? TextAlign.center : TextAlign.start,
                        style: display(compact ? 36 : 48, weight: 780, width: 78, height: 0.98)),
                    if (meta.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(meta, style: T.timecode),
                      ),
                    if (!compact && (item.overview ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(item.overview!, maxLines: 3, overflow: TextOverflow.ellipsis, style: T.body),
                      ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (item.isPlayable)
                          FilledButton.icon(
                            onPressed: () => _play(context, item),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(resumable ? 'Resume' : 'Play'),
                          ),
                        if (item.isPlayable) const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () => openItem(context, item),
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
