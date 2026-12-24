import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../disk_cache.dart';
import '../search_history.dart';
import '../seerr/seerr_client.dart';
import '../seerr/seerr_widgets.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

/// Searches your own library. Results are grouped (movies, series, collections, episodes)
/// and every card says what it is, like the search on the Requests page.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _c = TextEditingController();
  final _history = SearchHistory(api.userId);
  Timer? _deb, _settled;
  String? _saved; // saved while still typing: a longer version replaces it
  List<Item>? _results;
  List<Item> _episodes = const [];
  List<SeerrItem> _seerr = const [];
  bool _loading = false;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _history.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _deb?.cancel();
    _settled?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    _deb?.cancel();
    _settled?.cancel();
    setState(() {});
    if (q.trim().isEmpty) {
      _seq++;
      _saved = null;
      setState(() {
        _results = null;
        _episodes = const [];
        _seerr = const [];
        _loading = false;
        _error = null;
      });
      return;
    }
    _deb = Timer(const Duration(milliseconds: 300), () => _run(q.trim()));
  }

  void _remember(String q) {
    _settled?.cancel();
    final typed = _saved != null && q.toLowerCase().startsWith(_saved!.toLowerCase()) ? _saved : null;
    _saved = q;
    _history.add(q, replaces: typed);
  }

  /// Enter, or a tap on an earlier search: no waiting for more typing.
  void _search(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    _deb?.cancel();
    _c.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
    _remember(t);
    _run(t);
  }

  Future<void> _run(String q) async {
    final my = ++_seq;
    setState(() => _loading = true);
    try {
      // Seerr suggestions load alongside the library results, like the search on the server
      final wanted = seerr.connected ? seerr.search(q).catchError((_) => <SeerrItem>[]) : null;
      final all = await Future.wait([
        api.search(q),
        api.searchEpisodes(q).catchError((_) => <Item>[]),
      ]);
      if (!mounted || my != _seq) return;
      setState(() {
        _results = all[0];
        _episodes = all[1];
        _error = null;
      });
      // a search counts once its results have been looked at, not on every letter typed
      if (all[0].isNotEmpty || all[1].isNotEmpty) {
        _settled?.cancel();
        _settled = Timer(const Duration(seconds: 2), () => _remember(q));
      }
      if (wanted != null) {
        final found = await wanted;
        if (!mounted || my != _seq) return;
        setState(() => _seerr = [
              for (final x in found)
                if (x.status != 5 && (x.mediaType == 'movie' || x.mediaType == 'tv')) x,
            ].take(18).toList());
      } else if (_seerr.isNotEmpty) {
        setState(() => _seerr = const []);
      }
    } catch (e) {
      if (!mounted || my != _seq) return;
      setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && my == _seq) setState(() => _loading = false);
    }
  }

  Widget _header(String title, int count) => Padding(
        padding: EdgeInsets.fromLTRB(gutter(context), 28, gutter(context), 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(title, style: T.section),
            const SizedBox(width: 8),
            Text('$count', style: T.caption.copyWith(fontSize: 14)),
          ],
        ),
      );

  List<Widget> _section(String title, List<Item> items) {
    if (items.isEmpty) return const [];
    return [
      SliverToBoxAdapter(child: _header(title, items.length)),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter(context)),
        sliver: SliverGrid(
          gridDelegate: posterGrid(context),
          delegate: SliverChildBuilderDelegate(
            (_, i) => LayoutBuilder(
                builder: (_, c) => PosterCard(item: items[i], width: c.maxWidth, showType: true)),
            childCount: items.length,
          ),
        ),
      ),
    ];
  }

  Widget _recent() => ListView(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(gutter(context), 20, gutter(context), 8),
            child: Text('Recent searches', style: T.section),
          ),
          for (final q in _history.items)
            ListTile(
              key: ValueKey(q),
              contentPadding: EdgeInsets.only(left: gutter(context), right: gutter(context) - 8),
              leading: const Icon(Icons.history_rounded, color: kText3),
              title: Text(q, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                FocusScope.of(context).unfocus();
                _search(q);
              },
              trailing: IconButton(
                tooltip: 'Remove from history',
                icon: const Icon(Icons.close_rounded, size: 20, color: kText3),
                onPressed: () {
                  _history.remove(q);
                  setState(() {});
                },
              ),
            ),
        ],
      );

  Widget _body() {
    if (_error != null) {
      return EmptyState(icon: Icons.cloud_off_rounded, title: 'Search didn’t work', message: friendlyError(_error!));
    }
    final r = _results;
    if (r == null) {
      if (_c.text.trim().isNotEmpty) return const SizedBox(); // the field shows it is searching
      if (_history.items.isNotEmpty) return _recent();
      return EmptyState(
        icon: Icons.search_rounded,
        title: 'Find something to watch',
        message: seerr.connected
            ? 'Search your movies, shows and collections, and request what’s missing.'
            : 'Search your movies, shows and collections.',
      );
    }
    final movies = r.where((i) => i.type == 'Movie').toList();
    final series = r.where((i) => i.type == 'Series').toList();
    final sets = r.where((i) => i.type == 'BoxSet').toList();
    if (r.isEmpty && _episodes.isEmpty && _seerr.isEmpty && !_loading) {
      return EmptyState(
          icon: Icons.search_off_rounded, title: 'No results', message: 'Nothing matches “${_c.text.trim()}”.');
    }
    return CustomScrollView(
      slivers: [
        ..._section('Movies', movies),
        ..._section('Series', series),
        ..._section('Collections', sets),
        if (_episodes.isNotEmpty) ...[
          SliverToBoxAdapter(child: _header('Episodes', _episodes.length)),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (_, i) {
                final e = _episodes[i];
                return ListTile(
                  contentPadding: EdgeInsets.symmetric(horizontal: gutter(context), vertical: 4),
                  onTap: () => openItem(context, e),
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
                  title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(e.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                );
              },
              childCount: _episodes.length,
            ),
          ),
        ],
        if (_seerr.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter(context), 28, gutter(context), 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Discover on Seerr', style: T.section),
                  if (r.isEmpty && _episodes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('Not in your library yet. Tap a title to request it.',
                          style: TextStyle(color: kText3, fontSize: 13)),
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter(context), 10, gutter(context), 0),
            sliver: SliverGrid(
              gridDelegate: posterGrid(context),
              delegate: SliverChildBuilderDelegate(
                (_, i) => LayoutBuilder(builder: (_, c) => SeerrCard(item: _seerr[i], width: c.maxWidth)),
                childCount: _seerr.length,
              ),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 40)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: TextField(
              controller: _c,
              onChanged: _onChanged,
              onSubmitted: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: seerr.connected ? 'Search your library and Seerr' : 'Search your library',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _loading
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : (_c.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _c.clear();
                              _onChanged('');
                            })),
              ),
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }
}
