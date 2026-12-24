import 'package:flutter/material.dart';

import '../api/episodes.dart';
import '../disk_cache.dart';
import '../api/jellyfin_api.dart';
import '../seerr/seerr_client.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'player_screen.dart';

/// The page of a TV show: big picture, one Play button that knows where you are, a season
/// picker, the episodes, the cast and similar shows. Seasons that are not in the library yet
/// can be requested right here through Seerr.
class SeriesScreen extends StatefulWidget {
  /// A Series, or a Season (then that season is shown first).
  final Item item;
  const SeriesScreen({super.key, required this.item});

  @override
  State<SeriesScreen> createState() => _SeriesScreenState();
}

class _SeriesScreenState extends State<SeriesScreen> {
  late Item _series = widget.item;
  List<Item> _seasons = const [];
  Item? _season;
  List<Item> _eps = const [];
  List<Item>? _all; // every season, only for the totals in the header
  Item? _next;
  List<Item> _similar = const [];
  SeerrItem? _sr;
  bool _loading = true, _epsLoading = false, _moreText = false, _busyRequest = false;
  int _tab = 0; // 0 episodes, 1 cast, 2 similar
  late bool _fav = widget.item.isFavorite;
  late bool _played = widget.item.played;
  String? _error;

  String get _seriesId =>
      widget.item.type == 'Season' ? (widget.item.seriesId ?? widget.item.id) : widget.item.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final id = _seriesId;
      final results = await Future.wait<Object?>([
        api.item(id),
        api.seasons(id),
        api.nextUp(id).then<Item?>((v) => v, onError: (_) => null),
        api.similar(id).then<List<Item>>((v) => v, onError: (_) => <Item>[]),
      ]);
      final s = results[0] as Item;
      final seasons = results[1] as List<Item>;
      final next = results[2] as Item?;
      if (!mounted) return;

      Item? pick;
      if (widget.item.type == 'Season') {
        for (final x in seasons) {
          if (x.id == widget.item.id) pick = x;
        }
      }
      if (pick == null && next?.seasonId != null) {
        for (final x in seasons) {
          if (x.id == next!.seasonId) pick = x;
        }
      }
      pick ??= seasons.isEmpty
          ? null
          : seasons.firstWhere((x) => (x.episodeNo ?? 0) > 0, orElse: () => seasons.first);

      setState(() {
        _series = s;
        _fav = s.isFavorite;
        _played = s.played;
        _seasons = seasons;
        _next = next;
        _similar = results[3] as List<Item>;
        _season = pick;
        _loading = false;
      });
      _loadSeerr(s);
      api.allEpisodes(id).then((v) {
        if (mounted) setState(() => _all = v);
      }, onError: (_) {}); // the header then shows the seasons alone
      if (pick != null) _loadEpisodes(pick);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e'.replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadEpisodes(Item season) async {
    setState(() {
      _season = season;
      _epsLoading = true;
    });
    try {
      final e = await api.episodes(_seriesId, seasonId: season.id);
      if (mounted && _season?.id == season.id) {
        setState(() {
          _eps = e;
          _epsLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _epsLoading = false);
    }
  }

  Future<void> _loadSeerr(Item s, {bool fresh = false}) async {
    try {
      await seerr.load();
      final tmdb = int.tryParse(s.tmdbId ?? '');
      if (!seerr.connected || tmdb == null) return;
      final d = await seerr.details('tv', tmdb, fresh: fresh);
      if (mounted) setState(() => _sr = d);
    } catch (_) {
      // Seerr is optional: without it the page simply has no request buttons
    }
  }

  /// Quietly refreshes what to play next and the watched marks after watching something.
  Future<void> _refreshProgress() async {
    try {
      final next = await api.nextUp(_seriesId);
      final s = _season;
      final eps = s == null ? null : await api.episodes(_seriesId, seasonId: s.id);
      if (!mounted) return;
      setState(() {
        _next = next;
        if (eps != null && _season?.id == s?.id) _eps = eps;
      });
    } catch (_) {}
  }

  // ------------------------------------------------------------------ actions

  Future<void> _play(Item e) async {
    Item full = e;
    try {
      full = await api.item(e.id); // brings the audio, subtitle and version details
    } catch (_) {}
    if (!mounted) return;
    final start = Duration(milliseconds: (full.positionTicks ?? 0) ~/ 10000);
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PlayerScreen(item: full, start: start)),
    );
    if (mounted) _refreshProgress();
  }

  Future<void> _toggleFav() async {
    setState(() => _fav = !_fav);
    try {
      await api.setFavorite(_series.id, _fav);
    } catch (_) {
      if (mounted) setState(() => _fav = !_fav);
    }
  }

  Future<void> _toggleWatched() async {
    setState(() => _played = !_played);
    try {
      await api.setPlayed(_series.id, _played);
      _refreshProgress();
    } catch (_) {
      if (mounted) setState(() => _played = !_played);
    }
  }

  Future<void> _toggleEpisodeWatched(Item e) async {
    try {
      await api.setPlayed(e.id, !e.played);
      _refreshProgress();
    } catch (_) {}
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  // ------------------------------------------------------------------ Seerr

  int? get _tmdb => int.tryParse(_series.tmdbId ?? '');

  /// Seasons Seerr knows about that are not in this library.
  List<int> get _missingSeasons {
    final have = {for (final s in _seasons) if ((s.episodeNo ?? 0) > 0) s.episodeNo!};
    return [
      for (final n in (_sr?.seasons ?? const <int>[]))
        if (!have.contains(n)) n,
    ]..sort();
  }

  /// Missing seasons nobody has asked for yet.
  List<int> get _requestable {
    final st = _sr?.seasonStatus ?? const <int, int>{};
    return [
      for (final n in _missingSeasons)
        if ((st[n] ?? 0) < 2) n,
    ];
  }

  String _statusText(int? s) {
    switch (s) {
      case 2:
        return 'Waiting for approval';
      case 3:
        return 'Requested, downloading';
      case 4:
        return 'Partly available';
      case 5:
        return 'Available';
    }
    return '';
  }

  Future<void> _requestSeasons(List<int> nums) async {
    final id = _tmdb;
    if (id == null || nums.isEmpty || _busyRequest) return;
    setState(() => _busyRequest = true);
    try {
      await seerr.request('tv', id, seasons: nums);
      _snack(nums.length == 1 ? 'Season ${nums.first} requested' : '${nums.length} seasons requested');
      await _loadSeerr(_series, fresh: true);
    } catch (e) {
      _snack('Could not request: ${'$e'.replaceFirst('Exception: ', '')}');
    }
    if (mounted) setState(() => _busyRequest = false);
  }

  Future<void> _openRequestSheet() async {
    final options = _requestable;
    if (options.isEmpty) {
      _snack('Every season is already in your library or requested');
      return;
    }
    final chosen = {...options};
    final result = await showModalBottomSheet<List<int>>(
      context: context,
      backgroundColor: kSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Request more seasons',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final n in options)
                        CheckboxListTile(
                          value: chosen.contains(n),
                          contentPadding: EdgeInsets.zero,
                          title: Text('Season $n'),
                          onChanged: (v) => setSheet(() => v == true ? chosen.add(n) : chosen.remove(n)),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx, chosen.toList()..sort()),
                    child: Text(chosen.length == 1 ? 'Request 1 season' : 'Request ${chosen.length} seasons'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (result != null && result.isNotEmpty) _requestSeasons(result);
  }

  // ------------------------------------------------------------------ season picker

  Future<void> _openSeasonSheet() async {
    final st = _sr?.seasonStatus ?? const <int, int>{};
    final rows = <({int n, String label, Item? lib})>[
      for (final s in _seasons) (n: s.episodeNo ?? 0, label: s.name, lib: s),
      for (final n in _missingSeasons) (n: n, label: 'Season $n', lib: null),
    ]..sort((a, b) => a.n.compareTo(b.n));

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: kSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 6),
                child: Text('Choose a season', style: T.titleM),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in rows)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                        leading: SizedBox(
                          width: 28,
                          child: r.lib != null && r.lib!.id == _season?.id ? const Icon(Icons.check) : null,
                        ),
                        title: Text(r.label,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: r.lib != null && r.lib!.id == _season?.id ? FontWeight.w800 : FontWeight.w500,
                              color: r.lib == null ? kText3 : null,
                            )),
                        trailing: r.lib != null
                            ? null
                            : (st[r.n] ?? 0) >= 2
                                ? Text(_statusText(st[r.n]),
                                    style: const TextStyle(color: kText3, fontSize: 13))
                                : _sr == null
                                    ? null
                                    : IconButton.filledTonal(
                                        tooltip: 'Request this season',
                                        icon: const Icon(Icons.add, size: 20),
                                        onPressed: () {
                                          Navigator.pop(ctx);
                                          _requestSeasons([r.n]);
                                        },
                                      ),
                        onTap: r.lib == null
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                _loadEpisodes(r.lib!);
                                setState(() => _tab = 0);
                              },
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Text('Cancel')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ pieces

  String? get _backdrop {
    final owner = _series.backdropOwnerId;
    return owner == null ? null : api.imageUrl(owner, type: 'Backdrop', h: 1080);
  }

  Widget _chip(Widget child, {Color? bg}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: bg ?? Colors.white.withAlpha(22),
          borderRadius: BorderRadius.circular(10),
        ),
        child: child,
      );

  Widget _chips() {
    final s = _series;
    final seerrStatus = _sr == null ? '' : _statusText(_sr!.status);
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        if (s.communityRating != null)
          _chip(Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.star_rounded, size: 18, color: Colors.amber),
            const SizedBox(width: 5),
            Text(s.communityRating!.toStringAsFixed(1), style: const TextStyle(fontWeight: FontWeight.w600)),
          ])),
        if ((s.officialRating ?? '').isNotEmpty)
          _chip(Text(s.officialRating!, style: const TextStyle(fontWeight: FontWeight.w600))),
        _chip(
          const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.check, size: 16, color: kDirect),
            SizedBox(width: 5),
            Text('Direct Play', style: TextStyle(color: kDirect, fontWeight: FontWeight.w600)),
          ]),
          bg: kDirect.withAlpha(30),
        ),
        if (seerrStatus.isNotEmpty && _sr!.status != 5)
          _chip(Text(seerrStatus, style: const TextStyle(color: kAccentLight, fontWeight: FontWeight.w600)),
              bg: kAccentLight.withAlpha(30)),
      ],
    );
  }

  String get _metaLine {
    final s = _series;
    final seasons = _seasons.where((x) => (x.episodeNo ?? 0) > 0).length;
    final totals = _all != null
        ? episodeTotals(_all!)
        : (seasons == 0 ? '' : (seasons == 1 ? '1 season' : '$seasons seasons'));
    return [
      if (s.year != null) '${s.year}',
      if (totals.isNotEmpty) totals,
      if (s.genres.isNotEmpty) s.genres.take(3).join(', '),
    ].join(' · ');
  }

  String get _playLabel {
    final n = _next;
    if (n == null) {
      return _eps.isEmpty ? 'Play' : 'Play S${_eps.first.seasonNo ?? 1} · E${_eps.first.episodeNo ?? 1}';
    }
    final tag = 'S${n.seasonNo ?? 1} · E${n.episodeNo ?? 1}';
    return (n.positionTicks ?? 0) > 0 ? 'Resume $tag' : 'Play $tag';
  }

  Widget _playButton() => SizedBox(
        height: 52,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadiusControl)),
            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFamily: kUiFont),
          ),
          onPressed: (_next ?? (_eps.isEmpty ? null : _eps.first)) == null
              ? null
              : () => _play(_next ?? _eps.first),
          icon: const Icon(Icons.play_arrow_rounded, size: 26),
          label: Text(_playLabel),
        ),
      );

  Widget _action(IconData icon, String label, VoidCallback onTap, {bool on = false, bool busy = false}) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            busy
                ? const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(icon, size: 28, color: on ? kAccentText : null),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 13, color: on ? kText1 : kText2)),
          ],
        ),
      ),
    );
  }

  Widget _actions() {
    return Wrap(
      alignment: WrapAlignment.spaceEvenly,
      children: [
        _action(_fav ? Icons.bookmark : Icons.bookmark_border, _fav ? 'In watchlist' : 'Add to watchlist', _toggleFav,
            on: _fav),
        _action(Icons.check_circle_outline, _played ? 'Watched' : 'Mark watched', _toggleWatched, on: _played),
        if (_sr != null && _requestable.isNotEmpty)
          _action(Icons.add_circle_outline, 'Request more', _openRequestSheet, busy: _busyRequest),
      ],
    );
  }

  Widget _overview() {
    final o = _series.overview ?? '';
    if (o.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(o,
            maxLines: _moreText ? null : 3,
            overflow: _moreText ? TextOverflow.visible : TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, height: 1.45, color: kText2)),
        if (o.length > 140)
          GestureDetector(
            onTap: () => setState(() => _moreText = !_moreText),
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_moreText ? 'Less' : 'More',
                  style: TextStyle(color: kAccentText, fontWeight: FontWeight.w700)),
            ),
          ),
      ],
    );
  }

  Widget _tabs() {
    Widget tab(String label, int i, {bool dropdown = false}) {
      final sel = _tab == i;
      return InkWell(
        onTap: () {
          if (dropdown && sel) {
            _openSeasonSheet();
          } else {
            setState(() => _tab = i);
          }
        },
        child: Container(
          padding: const EdgeInsets.fromLTRB(0, 10, 0, 12),
          margin: const EdgeInsets.only(right: 28),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(width: 3, color: sel ? Colors.white : Colors.transparent)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: sel ? FontWeight.w800 : FontWeight.w500,
                    color: sel ? Colors.white : kText2)),
            if (dropdown) ...[
              const SizedBox(width: 4),
              Icon(Icons.keyboard_arrow_down, size: 22, color: sel ? Colors.white : kText2),
            ],
          ]),
        ),
      );
    }

    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Colors.white12))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          InkWell(
            onTap: _seasons.isEmpty && _missingSeasons.isEmpty ? null : _openSeasonSheet,
            child: Container(
              padding: const EdgeInsets.fromLTRB(0, 10, 0, 12),
              margin: const EdgeInsets.only(right: 28),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(width: 3, color: _tab == 0 ? Colors.white : Colors.transparent)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_season?.name ?? 'Episodes',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: _tab == 0 ? FontWeight.w800 : FontWeight.w500,
                        color: _tab == 0 ? Colors.white : kText2)),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_arrow_down, size: 22),
              ]),
            ),
          ),
          if (_series.people.isNotEmpty) tab('Cast', 1),
          if (_similar.isNotEmpty) tab('Similar', 2),
        ]),
      ),
    );
  }

  Widget _episodeTile(Item e, bool wide) {
    final mins = (e.runtimeTicks ?? 0) ~/ 600000000;
    final p = e.progress;
    return InkWell(
      borderRadius: BorderRadius.circular(kRadiusArt),
      onTap: () => _play(e),
      onLongPress: () => _toggleEpisodeWatched(e),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: wide ? 260 : 170,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(kRadiusArt),
                  child: Stack(fit: StackFit.expand, children: [
                    e.hasPrimary
                        ? serverImage(api.imageUrl(e.id, h: 300), fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(color: Colors.white10))
                        : Container(color: Colors.white10),
                    if (p != null)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: LinearProgressIndicator(
                            value: p, minHeight: 3),
                      ),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: const BoxDecoration(color: Colors.black38, shape: BoxShape.circle),
                        child: const Icon(Icons.play_arrow_rounded, size: 24),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${e.episodeNo ?? ''}. ${e.name}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Row(children: [
                    if (mins > 0) Text(fmtRuntime(Duration(minutes: mins)), style: T.caption.copyWith(fontSize: 13)),
                    if (e.played) ...[
                      const SizedBox(width: 10),
                      const Icon(Icons.check_circle, size: 16, color: kText3),
                    ],
                  ]),
                  if (wide && (e.overview ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(e.overview!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, color: kText2, height: 1.35)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _episodes(bool wide) {
    if (_epsLoading) {
      return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    }
    if (_eps.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: Text('No episodes in this season yet', style: TextStyle(color: kText3))),
      );
    }
    return Column(children: [for (final e in _eps) _episodeTile(e, wide)]);
  }

  Widget _cast() {
    final cast = _series.people
        .where((p) => p.type == 'Actor' || p.type == 'GuestStar')
        .take(40)
        .toList();
    if (cast.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Wrap(
        spacing: 18,
        runSpacing: 20,
        children: [
          for (final p in cast)
            SizedBox(
              width: 96,
              child: Column(children: [
                CircleAvatar(
                  radius: 44,
                  backgroundColor: Colors.white10,
                  backgroundImage: p.hasImage ? NetworkImage(api.personImageUrl(p.id)) : null,
                  child: p.hasImage ? null : const Icon(Icons.person, size: 36, color: kText3),
                ),
                const SizedBox(height: 8),
                Text(p.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                if ((p.role ?? '').isNotEmpty)
                  Text(p.role!,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: kText3)),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _similarRow() => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Wrap(
          spacing: 14,
          runSpacing: 18,
          children: [for (final s in _similar) PosterCard(item: s, width: 130)],
        ),
      );

  Widget _body(bool wide) {
    switch (_tab) {
      case 1:
        return _cast();
      case 2:
        return _similarRow();
      default:
        return _episodes(wide);
    }
  }

  // ------------------------------------------------------------------ layouts

  Widget _backButton() => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Material(
            color: kBg.withValues(alpha: 0.55),
            shape: const CircleBorder(),
            child: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.maybePop(context),
            ),
          ),
        ),
      );

  Widget _hero({required double height, Widget? overlay}) {
    final url = _backdrop;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(fit: StackFit.expand, children: [
        if (url != null)
          serverImage(url, fit: BoxFit.cover, alignment: Alignment.topCenter,
              errorBuilder: (_, __, ___) => Container(color: Colors.white10))
        else if (_series.hasPrimary)
          serverImage(api.imageUrl(_series.id, h: 900), fit: BoxFit.cover, alignment: Alignment.topCenter,
              errorBuilder: (_, __, ___) => Container(color: Colors.white10))
        else
          Container(color: Colors.white10),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black26, Colors.transparent, kBg.withAlpha(235), kBg],
              stops: const [0.0, 0.35, 0.88, 1.0],
            ),
          ),
        ),
        if (overlay != null) overlay,
        Align(alignment: Alignment.topLeft, child: _backButton()),
      ]),
    );
  }

  Widget _narrow() {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        _hero(height: 380),
        Transform.translate(
          offset: const Offset(0, -60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_series.name, style: display(38, weight: 780, width: 80, height: 1.0)),
                const SizedBox(height: 10),
                Text(_metaLine, style: T.timecode.copyWith(fontSize: 15)),
                const SizedBox(height: 16),
                _chips(),
                const SizedBox(height: 20),
                SizedBox(width: double.infinity, child: _playButton()),
                const SizedBox(height: 10),
                _actions(),
                const SizedBox(height: 14),
                _overview(),
                const SizedBox(height: 22),
                _tabs(),
                const SizedBox(height: 6),
                _body(false),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _wide() {
    final poster = _series.hasPrimary
        ? ClipRRect(
            borderRadius: BorderRadius.circular(kRadiusArt),
            child: serverImage(api.imageUrl(_series.id, h: 700), width: 240, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox(width: 240, height: 360)),
          )
        : const SizedBox(width: 240, height: 360);
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        _hero(height: 360),
        Transform.translate(
          offset: const Offset(0, -150),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(kRadiusArt),
                    boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 24)],
                  ),
                  child: poster,
                ),
                const SizedBox(width: 36),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 120),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_series.name,
                            style: display(52, weight: 780, width: 80, height: 1.0)),
                        const SizedBox(height: 10),
                        Text(_metaLine, style: T.timecode.copyWith(fontSize: 15)),
                        const SizedBox(height: 14),
                        _chips(),
                        const SizedBox(height: 18),
                        Row(children: [
                          SizedBox(width: 280, child: _playButton()),
                          const SizedBox(width: 16),
                          Flexible(child: _actions()),
                        ]),
                        const SizedBox(height: 16),
                        _overview(),
                        const SizedBox(height: 22),
                        _tabs(),
                        const SizedBox(height: 6),
                        _body(true),
                        const SizedBox(height: 40),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: _loading
          ? Stack(children: [
              const Center(child: CircularProgressIndicator()),
              Align(alignment: Alignment.topLeft, child: _backButton()),
            ])
          : _error != null
              ? Stack(children: [
                  Center(child: Text(_error!)),
                  Align(alignment: Alignment.topLeft, child: _backButton()),
                ])
              : LayoutBuilder(
                  builder: (context, c) => c.maxWidth >= 900 ? _wide() : _narrow(),
                ),
    );
  }
}
