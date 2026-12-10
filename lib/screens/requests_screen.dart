import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../seerr/seerr_client.dart';
import '../seerr/seerr_widgets.dart';
import '../theme.dart';

class RequestsScreen extends StatefulWidget {
  const RequestsScreen({super.key});
  @override
  State<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends State<RequestsScreen> {
  bool _ready = false;
  final _q = TextEditingController();
  final _pw = TextEditingController();
  Timer? _deb;
  int _seq = 0;
  int _reload = 0;
  List<SeerrItem>? _results;
  String? _searchError;
  bool _searching = false;
  bool _connecting = false;
  String? _connectError;
  Future<List<SeerrRequest>>? _reqF;

  @override
  void initState() {
    super.initState();
    seerrChanged.addListener(_onChanged);
    _init();
  }

  @override
  void dispose() {
    seerrChanged.removeListener(_onChanged);
    _deb?.cancel();
    _q.dispose();
    _pw.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await seerr.load();
    await api.refreshUser();
    await seerr.syncServerConfig();
    if (mounted) setState(() => _ready = true);
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {
      _reload++;
      _reqF = null;
    });
  }

  Future<void> _refresh() async {
    await seerr.syncServerConfig();
    if (mounted) {
      setState(() {
        _reload++;
        _reqF = null;
      });
    }
  }

  void _onSearch(String q) {
    _deb?.cancel();
    if (q.trim().isEmpty) {
      _seq++;
      setState(() {
        _results = null;
        _searching = false;
        _searchError = null;
      });
      return;
    }
    setState(() {});
    _deb = Timer(const Duration(milliseconds: 350), () => _runSearch(q.trim()));
  }

  Future<void> _runSearch(String q) async {
    final my = ++_seq;
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final r = await seerr.search(q);
      if (!mounted || my != _seq) return;
      setState(() => _results = r);
    } catch (e) {
      if (!mounted || my != _seq) return;
      setState(() => _searchError = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && my == _seq) setState(() => _searching = false);
    }
  }

  Future<void> _connect() async {
    setState(() {
      _connecting = true;
      _connectError = null;
    });
    try {
      await seerr.login(api.userName ?? '', _pw.text);
      _pw.clear();
    } catch (e) {
      if (mounted) setState(() => _connectError = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Widget _center(List<Widget> children) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      );

  Widget _notConfigured() => _center([
        const Icon(Icons.cloud_off_outlined, size: 56, color: Colors.white38),
        const SizedBox(height: 16),
        const Text('Requests are not set up',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(
          api.isAdmin
              ? 'Add your Seerr address once and everyone on this server can request movies and shows.'
              : 'Ask the server admin to connect Seerr in Prism settings.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white60, height: 1.4),
        ),
        const SizedBox(height: 20),
        if (api.isAdmin)
          FilledButton.icon(
            onPressed: () => showSeerrServerDialog(context),
            icon: const Icon(Icons.link),
            label: const Text('Set up Seerr'),
            style: FilledButton.styleFrom(minimumSize: const Size(180, 48)),
          ),
        TextButton(onPressed: _refresh, child: const Text('Check again')),
      ]);

  Widget _connectCard() => _center([
        const Icon(Icons.link, size: 56, color: kAccent),
        const SizedBox(height: 16),
        const Text('Connect to Seerr',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(
          'Prism signs you in to Seerr with your Jellyfin account (${api.userName}). '
          'Enter your Jellyfin password once. It is not stored.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white60, height: 1.4),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _pw,
          obscureText: true,
          onSubmitted: (_) => _connect(),
          decoration: const InputDecoration(labelText: 'Jellyfin password'),
        ),
        if (_connectError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_connectError!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.redAccent)),
          ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: _connecting ? null : _connect,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          child: _connecting
              ? const SizedBox(
                  width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Connect'),
        ),
      ]);

  Widget _discover() => ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          SeerrRow(key: ValueKey('trend$_reload'), title: 'Trending', loader: seerr.trending),
          SeerrRow(
              key: ValueKey('movies$_reload'),
              title: 'Popular movies',
              loader: seerr.popularMovies),
          SeerrRow(
              key: ValueKey('shows$_reload'),
              title: 'Popular shows',
              loader: seerr.popularShows),
        ],
      );

  Widget _myRequests() {
    _reqF ??= seerr.myRequests();
    return FutureBuilder<List<SeerrRequest>>(
      future: _reqF,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(
            child: Text('${snap.error}'.replaceFirst('Exception: ', ''),
                style: const TextStyle(color: Colors.white54)),
          );
        }
        final list = snap.data ?? const <SeerrRequest>[];
        if (list.isEmpty) {
          return const Center(
            child: Text('You have not requested anything yet',
                style: TextStyle(color: Colors.white38)),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (_, i) => _RequestTile(request: list[i]),
        );
      },
    );
  }

  Widget _searchView() {
    if (_searchError != null) {
      return Center(child: Text(_searchError!, style: const TextStyle(color: Colors.white54)));
    }
    final r = _results;
    if (r == null || (_searching && r.isEmpty)) {
      return const Center(child: CircularProgressIndicator());
    }
    if (r.isEmpty) {
      return const Center(
          child: Text('No results', style: TextStyle(color: Colors.white38)));
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 170,
        childAspectRatio: 0.55,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: r.length,
      itemBuilder: (_, i) => SeerrCard(item: r[i], width: 170),
    );
  }

  Widget _main() {
    final searching = _q.text.trim().isNotEmpty;
    return DefaultTabController(
      length: 2,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 0),
              child: Row(
                children: [
                  const Text('Requests',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  if (seerr.displayName != null)
                    statusChip('Signed in as ${seerr.displayName}', Colors.white70),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: TextField(
                controller: _q,
                onChanged: _onSearch,
                decoration: InputDecoration(
                  hintText: 'Search movies and shows to request',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _q.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _q.clear();
                            _onSearch('');
                          },
                        ),
                ),
              ),
            ),
            Expanded(
              child: searching
                  ? _searchView()
                  : Column(
                      children: [
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: TabBar(
                            isScrollable: true,
                            tabAlignment: TabAlignment.start,
                            tabs: [Tab(text: 'Discover'), Tab(text: 'My requests')],
                          ),
                        ),
                        Expanded(
                          child: TabBarView(children: [_discover(), _myRequests()]),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Center(child: CircularProgressIndicator());
    if (!seerr.configured) return _notConfigured();
    if (!seerr.connected) return _connectCard();
    return _main();
  }
}

class _RequestTile extends StatelessWidget {
  final SeerrRequest request;
  const _RequestTile({required this.request});

  String _date(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final st = requestStatusInfo(request);
    return FutureBuilder<SeerrItem>(
      future: seerr.details(request.mediaType, request.tmdbId),
      builder: (context, snap) {
        final it = snap.data;
        final poster = it?.poster(w: 185);
        return Material(
          color: kSurface,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: it == null ? null : () => showSeerrDetail(context, it),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 52,
                      height: 78,
                      color: Colors.white10,
                      child: poster == null
                          ? const Icon(Icons.movie_outlined, color: Colors.white24)
                          : Image.network(poster,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox()),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(it?.title ?? (snap.hasError ? 'Unknown title' : 'Loading...'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(
                          [
                            request.mediaType == 'tv' ? 'Series' : 'Movie',
                            if (request.createdAt != null) 'requested ${_date(request.createdAt)}',
                          ].join('  ·  '),
                          style: const TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  statusChip(st.label, st.color),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
