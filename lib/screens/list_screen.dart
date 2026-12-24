import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../disk_cache.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

class ListScreen extends StatefulWidget {
  final Item? parent; // null = favourites
  const ListScreen({super.key, required Item this.parent});
  const ListScreen.favorites({super.key}) : parent = null;
  @override
  State<ListScreen> createState() => _ListScreenState();
}

const _sorts = {
  'SortName': 'Name',
  'DateCreated': 'Date added',
  'PremiereDate': 'Release date',
  'CommunityRating': 'Rating',
  'Runtime': 'Length',
};
const _filters = {'all': 'All', 'unplayed': 'Unwatched', 'played': 'Watched', 'favorite': 'Favourites'};

class _ListScreenState extends State<ListScreen> {
  final _sc = ScrollController();
  final List<Item> _items = [];
  String _sort = 'SortName';
  bool _desc = false;
  String _filter = 'all';
  String? _genre;
  String? _letter;
  int _total = 0;
  bool _loading = false;
  Object? _error;
  int _gen = 0;

  String? get _pid => widget.parent?.id;
  bool get _dirty =>
      _sort != 'SortName' || _desc || _filter != 'all' || _genre != null || _letter != null;

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 600) _loadMore();
    });
    _reload();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _gen++;
    setState(() {
      _items.clear();
      _total = 0;
      _error = null;
    });
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || (_items.isNotEmpty && _items.length >= _total)) return;
    final gen = _gen;
    setState(() => _loading = true);
    try {
      if (widget.parent?.type == 'Season') {
        final l = await api.children(widget.parent!.id);
        if (gen != _gen || !mounted) return;
        setState(() {
          _items.addAll(l);
          _total = l.length;
        });
        return;
      }
      final r = await api.browse(
        parentId: _pid,
        sortBy: _sort,
        descending: _desc,
        filter: _filter,
        genre: _genre,
        letter: _letter,
        start: _items.length,
      );
      if (gen != _gen || !mounted) return;
      setState(() {
        _items.addAll(r.items);
        _total = r.total;
      });
    } catch (e) {
      if (gen == _gen && mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _reset() {
    _sort = 'SortName';
    _desc = false;
    _filter = 'all';
    _genre = null;
    _letter = null;
    _reload();
  }

  Future<void> _pickGenre() async {
    List<String> g;
    try {
      g = await api.genres(_pid);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final r = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => ListView(
        children: [
          ListTile(title: const Text('All genres'), onTap: () => Navigator.pop(context, '')),
          for (final x in g)
            ListTile(
              title: Text(x),
              selected: x == _genre,
              onTap: () => Navigator.pop(context, x),
            ),
        ],
      ),
    );
    if (r == null) return;
    _genre = r.isEmpty ? null : r;
    _reload();
  }

  Widget _chip(String label, VoidCallback onTap, {bool active = false, IconData? icon}) =>
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ActionChip(
          avatar: icon == null ? null : Icon(icon, size: 16),
          label: Text(label),
          onPressed: onTap,
          backgroundColor: active ? kAccent.withValues(alpha: 0.22) : null,
          side: BorderSide.none,
        ),
      );

  Widget _bar() {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter(context) - 4),
        children: [
          PopupMenuButton<String>(
            onSelected: (v) {
              _sort = v;
              _reload();
            },
            itemBuilder: (_) => [
              for (final e in _sorts.entries)
                PopupMenuItem(value: e.key, child: Text(e.value)),
            ],
            child: IgnorePointer(
              child: _chip(_sorts[_sort]!, () {}, icon: Icons.sort, active: _sort != 'SortName'),
            ),
          ),
          _chip(_desc ? 'Descending' : 'Ascending', () {
            _desc = !_desc;
            _reload();
          }, icon: _desc ? Icons.arrow_downward : Icons.arrow_upward, active: _desc),
          PopupMenuButton<String>(
            onSelected: (v) {
              _filter = v;
              _reload();
            },
            itemBuilder: (_) => [
              for (final e in _filters.entries)
                PopupMenuItem(value: e.key, child: Text(e.value)),
            ],
            child: IgnorePointer(
              child: _chip(_filters[_filter]!, () {},
                  icon: Icons.filter_list, active: _filter != 'all'),
            ),
          ),
          _chip(_genre ?? 'Genre', _pickGenre, icon: Icons.category_outlined, active: _genre != null),
          if (_dirty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.restart_alt, size: 16, color: kText1),
                label: const Text('Reset'),
                side: BorderSide.none,
                onPressed: _reset,
              ),
            ),
        ],
      ),
    );
  }

  Widget _alphabet() {
    const letters = ['#', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'];
    final primary = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: 26,
      child: LayoutBuilder(
        builder: (_, box) => Column(
          children: [
            for (final l in letters)
              Expanded(
                child: InkWell(
                  onTap: () {
                    _letter = _letter == l ? null : l;
                    _reload();
                  },
                  child: Center(
                    child: Text(
                      l,
                      style: TextStyle(
                        fontSize: (box.maxHeight / letters.length * 0.62).clamp(10.0, 13.0),
                        fontWeight: _letter == l ? FontWeight.w900 : FontWeight.w500,
                        color: _letter == l ? primary : kText2,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _episodes() => ListView.builder(
        controller: _sc,
        padding: const EdgeInsets.all(12),
        itemCount: _items.length,
        itemBuilder: (_, i) {
          final e = _items[i];
          return ListTile(
            onTap: () => openItem(context, e),
            contentPadding: const EdgeInsets.symmetric(vertical: 6),
            leading: SizedBox(
              width: 130,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(kRadiusArt),
                  child: e.hasPrimary
                      ? serverImage(api.imageUrl(e.id, h: 240), fit: BoxFit.cover)
                      : Container(color: Colors.white10),
                ),
              ),
            ),
            title: Text('${e.episodeNo ?? ''}. ${e.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(e.overview ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: e.played ? const Icon(Icons.check_circle, size: 18) : null,
          );
        },
      );

  Widget _grid() {
    return GridView.builder(
      controller: _sc,
      padding: EdgeInsets.fromLTRB(gutter(context), 8, 4, 24),
      gridDelegate: posterGrid(context),
      itemCount: _items.length,
      itemBuilder: (_, i) => LayoutBuilder(
        builder: (_, c) => PosterCard(item: _items[i], width: c.maxWidth),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.parent;
    final episodes = _items.isNotEmpty && _items.first.type == 'Episode';
    Widget body;
    if (_error != null && _items.isEmpty) {
      body = EmptyState(
          icon: Icons.cloud_off_rounded, title: 'This didn’t load', message: friendlyError(_error!), onAction: _reload);
    } else if (_items.isEmpty && _loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_items.isEmpty) {
      body = EmptyState(
        icon: p == null ? Icons.favorite_border_rounded : Icons.movie_filter_outlined,
        title: p == null ? 'No favourites yet' : 'Nothing here',
        message: _dirty ? 'No titles match these filters.' : (p == null ? 'Tap the heart on any title to keep it here.' : null),
        actionLabel: 'Reset filters',
        onAction: _dirty ? _reset : null,
      );
    } else {
      body = episodes ? _episodes() : _grid();
    }
    return Scaffold(
      appBar: AppBar(title: Text(p?.name ?? 'Favourites')),
      body: Column(
        children: [
          if (!episodes) _bar(),
          Expanded(
            child: Row(
              children: [
                Expanded(child: body),
                if (!episodes) _alphabet(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
