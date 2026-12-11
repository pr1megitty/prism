import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

/// What you watched or started, newest first, grouped by day.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _Group {
  final DateTime? day;
  final List<Item> items = [];
  _Group(this.day);
}

class _HistoryScreenState extends State<HistoryScreen> {
  static const int _page = 40;
  final ScrollController _sc = ScrollController();
  final List<Item> _items = [];
  String _filter = 'all'; // all | movies | episodes
  int _start = 0;
  bool _done = false;
  bool _loading = false;
  String? _error;

  String get _types =>
      _filter == 'movies' ? 'Movie' : (_filter == 'episodes' ? 'Episode' : 'Movie,Episode');

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.hasClients && _sc.position.pixels > _sc.position.maxScrollExtent - 600) {
        _load();
      }
    });
    libraryChanged.addListener(_reload);
    _load(reset: true);
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_reload);
    _sc.dispose();
    super.dispose();
  }

  void _reload() => _load(reset: true);

  Future<void> _load({bool reset = false}) async {
    if (_loading || (_done && !reset)) return;
    _loading = true;
    if (reset) {
      _start = 0;
      _done = false;
    }
    if (mounted) setState(() => _error = null);
    try {
      final p = await api.history(start: _start, limit: _page, types: _types);
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _start += p.fetched;
        _items.addAll(p.items);
        _done = p.items.length < p.fetched || p.fetched < _page;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      _loading = false;
      if (mounted) setState(() {});
    }
  }

  void _setFilter(String f) {
    if (f == _filter) return;
    _filter = f;
    _load(reset: true);
  }

  List<_Group> _groups() {
    final out = <_Group>[];
    String? lastKey;
    for (final it in _items) {
      final d = it.lastPlayed?.toLocal();
      final key = d == null ? 'none' : '${d.year}-${d.month}-${d.day}';
      if (key != lastKey) {
        out.add(_Group(d == null ? null : DateTime(d.year, d.month, d.day)));
        lastKey = key;
      }
      out.last.items.add(it);
    }
    return out;
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];
  static const _days = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
  ];

  ({String big, String mid, String small}) _dateParts(DateTime? d) {
    if (d == null) return (big: 'Earlier', mid: '', small: '');
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(d).inDays;
    final weekday = _days[d.weekday - 1];
    if (diff == 0) return (big: 'Today', mid: weekday, small: '${_months[d.month - 1]} ${d.day}');
    if (diff == 1) {
      return (big: 'Yesterday', mid: weekday, small: '${_months[d.month - 1]} ${d.day}');
    }
    return (big: '${d.day}', mid: weekday, small: '${_months[d.month - 1]} ${d.year}');
  }

  Widget _dateColumn(_Group g, bool wide) {
    final p = _dateParts(g.day);
    return SizedBox(
      width: wide ? 150 : double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.big,
              style: TextStyle(fontSize: wide ? 30 : 22, fontWeight: FontWeight.w800)),
          if (p.mid.isNotEmpty)
            Text(p.mid, style: const TextStyle(color: Colors.white70, fontSize: 14)),
          if (p.small.isNotEmpty)
            Text(p.small, style: const TextStyle(color: Colors.white38, fontSize: 13)),
        ],
      ),
    );
  }

  Widget _card(Item it) {
    final isEp = it.type == 'Episode';
    final inProgress = !it.played && (it.positionTicks ?? 0) > 0;
    final pct = it.progress;
    final time = it.lastPlayed == null
        ? ''
        : TimeOfDay.fromDateTime(it.lastPlayed!.toLocal()).format(context);
    final title = isEp ? (it.seriesName ?? it.name) : it.name;
    final sub = isEp
        ? 'S${it.seasonNo ?? '?'}:E${it.episodeNo ?? '?'} · ${it.name}'
        : (it.year?.toString() ?? 'Movie');
    final meta = inProgress
        ? '${pct != null ? '${(pct * 100).round()}% watched' : 'In progress'}${time.isEmpty ? '' : ' · $time'}'
        : 'Watched${time.isEmpty ? '' : ' · $time'}';
    const h = 150.0;
    final w = isEp ? h * 16 / 9 : h * 2 / 3;

    return SizedBox(
      width: w,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => openItem(context, it),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: w,
                height: h,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(color: kSurface),
                    if (it.hasPrimary)
                      Image.network(api.imageUrl(it.id, h: 320),
                          fit: BoxFit.cover,
                          cacheWidth: 520,
                          errorBuilder: (_, __, ___) => const SizedBox()),
                    if (inProgress && pct != null)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: LinearProgressIndicator(value: pct, minHeight: 4),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
            Text(sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
            Text(meta, style: const TextStyle(color: Colors.white38, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 760;
    final groups = _groups();

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 16, 4),
            child: Row(
              children: [
                const Text('Watch history',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                const Spacer(),
                IconButton(
                    tooltip: 'Refresh',
                    onPressed: () => _load(reset: true),
                    icon: const Icon(Icons.refresh)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final f in const [
                  ('all', 'All'),
                  ('movies', 'Movies'),
                  ('episodes', 'TV episodes'),
                ])
                  ChoiceChip(
                    label: Text(f.$2),
                    selected: _filter == f.$1,
                    onSelected: (_) => _setFilter(f.$1),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _items.isEmpty && !_loading
                ? Center(
                    child: Text(
                      _error ?? 'Nothing watched yet. Titles you start or finish will show up here.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white38),
                    ),
                  )
                : ListView(
                    controller: _sc,
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
                    children: [
                      for (final g in groups)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _dateColumn(g, true),
                                    Expanded(
                                      child: Wrap(
                                        spacing: 16,
                                        runSpacing: 20,
                                        children: [for (final it in g.items) _card(it)],
                                      ),
                                    ),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _dateColumn(g, false),
                                    const SizedBox(height: 12),
                                    Wrap(
                                      spacing: 16,
                                      runSpacing: 20,
                                      children: [for (final it in g.items) _card(it)],
                                    ),
                                  ],
                                ),
                        ),
                      if (_loading)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (_done && _items.isNotEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                              child: Text('That is everything.',
                                  style: TextStyle(color: Colors.white38))),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
