import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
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
  int _seq = 0, _shown = 0;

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
        _shown = my;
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
        List<SeerrItem> missing(List<SeerrItem> l) => [for (final x in l) if (x.status != 5) x];
        setState(() => _seerr = missing(found));
        final all = await seerr.withCollections(found);
        if (!mounted || my != _seq) return;
        setState(() => _seerr = missing(all));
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

  Widget _row(String title, List<Item> items, {bool wide = false}) => SideRow(
        key: ValueKey('$title$_shown'), // a new search starts at the first card again
        title: title,
        count: items.length,
        wide: wide,
        itemCount: items.length,
        itemBuilder: (_, i) => PosterCard(item: items[i], width: posterWidth(context), showType: !wide),
      );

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
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        if (movies.isNotEmpty) _row('Movies', movies),
        if (series.isNotEmpty) _row('Series', series),
        if (sets.isNotEmpty) _row('Collections', sets),
        if (_episodes.isNotEmpty) _row('Episodes', _episodes, wide: true),
        if (_seerr.isNotEmpty)
          SideRow(
            key: ValueKey('Seerr$_shown'),
            title: 'Discover on Seerr',
            note: r.isEmpty && _episodes.isEmpty ? 'Not in your library yet. Tap a title to request it.' : null,
            itemCount: _seerr.length,
            itemBuilder: (_, i) => SeerrCard(item: _seerr[i], width: posterWidth(context)),
          ),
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
              // or the keyboard comes back up on returning from a result
              onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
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
