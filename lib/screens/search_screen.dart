import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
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
  Timer? _deb;
  List<Item>? _results;
  List<Item> _episodes = const [];
  List<SeerrItem> _seerr = const [];
  bool _loading = false;
  String? _error;
  int _seq = 0;

  @override
  void dispose() {
    _deb?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    _deb?.cancel();
    setState(() {});
    if (q.trim().isEmpty) {
      _seq++;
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
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 18,
              decoration: BoxDecoration(
                color: kAccent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 10),
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            Text('$count', style: const TextStyle(color: Colors.white38, fontSize: 14)),
          ],
        ),
      );

  SliverGridDelegateWithMaxCrossAxisExtent get _grid =>
      const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 170,
        childAspectRatio: 0.55,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      );

  List<Widget> _section(String title, List<Item> items) {
    if (items.isEmpty) return const [];
    return [
      SliverToBoxAdapter(child: _header(title, items.length)),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        sliver: SliverGrid(
          gridDelegate: _grid,
          delegate: SliverChildBuilderDelegate(
            (_, i) => PosterCard(item: items[i], width: 170, showType: true),
            childCount: items.length,
          ),
        ),
      ),
    ];
  }

  Widget _body() {
    if (_error != null) return Center(child: Text(_error!));
    final r = _results;
    if (r == null) {
      return const Center(
        child: Text('Search your movies, shows and collections',
            style: TextStyle(color: Colors.white38)),
      );
    }
    final movies = r.where((i) => i.type == 'Movie').toList();
    final series = r.where((i) => i.type == 'Series').toList();
    final sets = r.where((i) => i.type == 'BoxSet').toList();
    if (r.isEmpty && _episodes.isEmpty && _seerr.isEmpty && !_loading) {
      return const Center(child: Text('No results', style: TextStyle(color: Colors.white38)));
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
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
                  onTap: () => openItem(context, e),
                  leading: SizedBox(
                    width: 130,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: e.hasPrimary
                            ? Image.network(api.imageUrl(e.id, h: 240), fit: BoxFit.cover)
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
              padding: const EdgeInsets.fromLTRB(24, 26, 24, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      width: 4,
                      height: 18,
                      decoration: BoxDecoration(color: const Color(0xFFC4B5FD), borderRadius: BorderRadius.circular(2)),
                    ),
                    const SizedBox(width: 10),
                    const Text('Discover on Seerr', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ]),
                  if (r.isEmpty && _episodes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('Not in your library yet. Tap a title to request it.',
                          style: TextStyle(color: Colors.white54, fontSize: 13)),
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
            sliver: SliverGrid(
              gridDelegate: _grid,
              delegate: SliverChildBuilderDelegate(
                (_, i) => SeerrCard(item: _seerr[i], width: 170),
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
