import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../seerr/seerr_client.dart';
import '../seerr/seerr_widgets.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import '../widgets/title_header.dart';
import 'player_screen.dart';

String _count(int n) => n == 1 ? '1 title' : '$n titles';

/// "2009 to 2025", or one year.
String? yearSpan(Iterable<int?> years) {
  final y = years.nonNulls.toList()..sort();
  if (y.isEmpty) return null;
  return y.first == y.last ? '${y.first}' : '${y.first} to ${y.last}';
}

/// What Play starts: a film you are in the middle of, else the first one you have not seen, in
/// release order. When all are seen it starts over.
Item? nextInCollection(List<Item> items) {
  final films = items.where((i) => i.isPlayable).toList();
  return films.where((i) => i.resumePosition > const Duration(seconds: 10)).firstOrNull ??
      films.where((i) => !i.played).firstOrNull ??
      films.firstOrNull;
}

/// The page both kinds of collection share: header, facts, description and a grid of titles.
class _CollectionPage extends StatelessWidget {
  final String name;
  final String? overview, backdrop, poster;
  final List<Widget> facts;
  final List<String> genres;
  final Widget? buttons;
  final int count;
  final Widget Function(int i, double width) card;
  final Widget? instead; // loading, empty or failed: shown where the grid would be
  const _CollectionPage({
    required this.name,
    this.overview,
    this.backdrop,
    this.poster,
    this.facts = const [],
    this.genres = const [],
    this.buttons,
    required this.count,
    required this.card,
    this.instead,
  });

  Widget _info(bool wide) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('COLLECTION',
              style: TextStyle(
                  color: kAccentLight, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.66)),
          const SizedBox(height: 6),
          Text(name,
              style: display(wide ? 48 : 34, weight: 780, width: 80, height: 1.0)
                  .copyWith(shadows: const [Shadow(color: Colors.black54, blurRadius: 12)])),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: facts),
          ],
          if (genres.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final g in genres) metaChip(g)]),
          ],
          if (buttons != null) ...[const SizedBox(height: 20), buttons!],
          if ((overview ?? '').isNotEmpty) ...[
            const SizedBox(height: 20),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Text(overview!,
                  maxLines: wide ? 4 : null,
                  overflow: wide ? TextOverflow.ellipsis : null,
                  style: const TextStyle(height: 1.5, color: kText2, fontSize: 15)),
            ),
          ],
        ],
      );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final pad = wide ? 56.0 : gutter(context);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: overlayBar(context),
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: TitleHeader(
              backdrop: backdrop, poster: TitlePoster(url: poster), info: wide ? _info(true) : null),
        ),
        if (!wide)
          SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, 0), sliver: SliverToBoxAdapter(child: _info(false))),
        if (instead != null)
          SliverPadding(padding: const EdgeInsets.all(40), sliver: SliverToBoxAdapter(child: instead))
        else ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 28, pad, 12),
            sliver: SliverToBoxAdapter(child: Text('In release order', style: T.section)),
          ),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            sliver: SliverGrid(
              gridDelegate: posterGrid(context),
              delegate: SliverChildBuilderDelegate(
                (_, i) => LayoutBuilder(builder: (_, c) => card(i, c.maxWidth)),
                childCount: count,
              ),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 48)),
      ]),
    );
  }
}

Widget _fact(String text) => Text(text, style: const TextStyle(color: kText2, fontSize: 15));

/// A collection on your server.
class CollectionScreen extends StatefulWidget {
  final Item item;
  const CollectionScreen({super.key, required this.item});
  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  late Item _set = widget.item;
  late bool _fav = _set.isFavorite;
  List<Item>? _items;
  Object? _error;

  @override
  void initState() {
    super.initState();
    libraryChanged.addListener(_load); // back from a film: its tick or progress may have changed
    _load();
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    api.item(widget.item.id).then((i) {
      if (mounted) {
        setState(() {
          _set = i;
          _fav = i.isFavorite;
        });
      }
    }, onError: (_) {}); // the page works without the description
    try {
      final l = await api.collectionItems(widget.item.id);
      if (mounted) setState(() => _items = l);
    } catch (e) {
      if (mounted && _items == null) setState(() => _error = e);
    }
  }

  void _failed(Object e) =>
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(friendlyError(e))));

  Future<void> _toggleFav() async {
    final next = !_fav;
    setState(() => _fav = next);
    try {
      await api.setFavorite(_set.id, next);
    } catch (e) {
      if (!mounted) return;
      setState(() => _fav = !next);
      _failed(e);
    }
  }

  Future<void> _markAll(bool seen) async {
    final ok = await confirmAction(
      context,
      title: seen ? 'Mark everything as watched?' : 'Mark everything as unwatched?',
      message: 'This changes all ${_count(_items!.length)} in ${_set.name}, and clears where you stopped.',
      confirm: seen ? 'Mark watched' : 'Mark unwatched',
    );
    if (!ok) return;
    try {
      await api.setPlayed(_set.id, seen);
    } catch (e) {
      if (mounted) _failed(e);
    }
    libraryChanged.value++;
  }

  Future<void> _play(Item i) async {
    final r = i.resumePosition;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                PlayerScreen(item: i, start: r > const Duration(seconds: 10) ? r : Duration.zero)));
    libraryChanged.value++;
  }

  Widget _buttons(List<Item> items) {
    final next = nextInCollection(items), seen = items.every((i) => i.played);
    final round = IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: Colors.white.withValues(alpha: 0.12),
        foregroundColor: kText1);
    return Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (next != null)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: FilledButton.icon(
            onPressed: () => _play(next),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
                '${next.resumePosition > const Duration(seconds: 10) ? 'Resume' : 'Play'} ${next.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            style: FilledButton.styleFrom(minimumSize: const Size(170, 48)),
          ),
        ),
      IconButton.filledTonal(
        tooltip: seen ? 'Mark all as unwatched' : 'Mark all as watched',
        onPressed: () => _markAll(!seen),
        icon: Icon(seen ? Icons.check_circle : Icons.check_circle_outline, color: seen ? kAccentText : null),
        style: round,
      ),
      IconButton.filledTonal(
        tooltip: _fav ? 'Remove from favourites' : 'Add to favourites',
        onPressed: _toggleFav,
        icon: Icon(_fav ? Icons.favorite : Icons.favorite_border, color: kText1),
        style: round,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items ?? const <Item>[];
    final span = yearSpan(items.map((i) => i.year));
    final seen = items.where((i) => i.played).length;
    // a series' length is one episode, which says nothing about the whole
    final films = items.where((i) => i.isPlayable);
    final length = films.length == items.length ? films.fold(Duration.zero, (d, i) => d + i.runtime) : Duration.zero;
    final often = <String, int>{};
    for (final g in items.expand((i) => i.genres)) {
      often[g] = (often[g] ?? 0) + 1;
    }
    final genres = often.keys.toList()..sort((a, b) => often[b]!.compareTo(often[a]!));
    final back = _set.backdropOwnerId ?? items.map((i) => i.backdropOwnerId).nonNulls.firstOrNull;
    return _CollectionPage(
      name: _set.name,
      overview: _set.overview,
      backdrop: back == null ? null : api.imageUrl(back, type: 'Backdrop', h: 1000),
      poster: _set.hasPrimary ? api.imageUrl(_set.id, h: 600) : null,
      facts: [
        if (items.isNotEmpty) _fact(_count(items.length)),
        if (span != null) _fact(span),
        if (length > Duration.zero) _fact(fmtRuntime(length)),
        if (seen > 0) _fact(seen == items.length ? 'All watched' : '$seen of ${items.length} watched'),
      ],
      genres: genres.take(4).toList(),
      buttons: items.isEmpty ? null : _buttons(items),
      count: items.length,
      card: (i, w) => PosterCard(
        key: ValueKey(items[i].id),
        item: items[i],
        width: w,
        caption: [
          if (items[i].year != null) '${items[i].year}',
          if (items[i].isPlayable && items[i].runtime > Duration.zero) fmtRuntime(items[i].runtime)
          else if (!items[i].isPlayable) items[i].typeLabel,
        ].join(' · '),
      ),
      instead: _error != null
          ? EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'This didn’t load',
              message: friendlyError(_error!),
              onAction: _load)
          : _items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? const EmptyState(icon: Icons.movie_filter_outlined, title: 'Nothing here')
                  : null,
    );
  }
}

/// A collection found on Seerr: request all of it or single films, or open what is on the server.
class SeerrCollectionScreen extends StatefulWidget {
  final SeerrItem item;
  const SeerrCollectionScreen({super.key, required this.item});
  @override
  State<SeerrCollectionScreen> createState() => _SeerrCollectionScreenState();
}

class _SeerrCollectionScreenState extends State<SeerrCollectionScreen> {
  late var _f = seerr.collection(widget.item.id);
  bool _busy = false; // requesting the whole collection

  @override
  void initState() {
    super.initState();
    seerrChanged.addListener(_reload); // a film was requested: its badge changes
  }

  @override
  void dispose() {
    seerrChanged.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (_busy) return;
    setState(() {
      _f = seerr.collection(widget.item.id);
    });
  }

  /// Not on the server, not asked for yet and not blocked by the admin.
  static bool _missing(SeerrItem p) => !const {2, 3, 5, 6}.contains(p.status);

  Future<void> _requestAll(String name, List<SeerrItem> films) async {
    final ok = await confirmAction(
      context,
      title: 'Request the collection?',
      message: 'This requests ${_count(films.length)} from $name.',
      confirm: 'Request',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    var done = 0;
    Object? error;
    // one at a time, so Seerr counts each against the person's request limit
    for (final f in films) {
      if (!mounted || !seerr.connected) break;
      try {
        await seerr.request('movie', f.id);
        done++;
      } catch (e) {
        error = e;
      }
    }
    if (!mounted) return;
    _busy = false;
    _reload();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(error == null
            ? 'Requested ${_count(done)}'
            : 'Requested $done of ${films.length}. ${'$error'.replaceFirst('Exception: ', '')}')));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _f,
        builder: (context, snap) {
          final it = snap.data?.about ?? widget.item;
          final parts = snap.data?.parts ?? const <SeerrItem>[];
          final span = yearSpan(parts.map((p) => p.year)), have = parts.where((p) => p.status == 5).length;
          final missing = parts.where(_missing).toList();
          return _CollectionPage(
            name: it.title,
            overview: it.overview,
            backdrop: it.backdrop(w: 1280),
            poster: it.poster(w: 500),
            facts: [
              if (parts.isNotEmpty) _fact(_count(parts.length)),
              if (span != null) _fact(span),
              if (parts.isNotEmpty) _fact('$have of ${parts.length} on your server'),
            ],
            buttons: missing.isEmpty && !_busy
                ? null
                : FilledButton.icon(
                    onPressed: _busy ? null : () => _requestAll(it.title, missing),
                    icon: const Icon(Icons.add),
                    label: Text(_busy
                        ? 'Requesting…'
                        : missing.length == parts.length
                            ? 'Request collection'
                            : 'Request the other ${missing.length}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(170, 48)),
                  ),
            count: parts.length,
            card: (i, w) => SeerrCard(item: parts[i], width: w),
            instead: snap.hasError
                ? EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: 'This didn’t load',
                    message: friendlyError(snap.error!),
                    onAction: _reload)
                : !snap.hasData
                    ? const Center(child: CircularProgressIndicator())
                    : null,
          );
        },
      );
}
