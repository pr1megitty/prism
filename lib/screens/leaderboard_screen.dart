import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

/// This week's watch-time ranking, read from the server's Weekly Leaderboard plugin
/// (GET /WeeklyLeaderboard). The same board as the trophy in the Jellyfin web client.
class LeaderboardScreen extends StatefulWidget {
  /// Its place in the app's main tabs: it refreshes and ticks only while shown.
  final int tab;
  const LeaderboardScreen({super.key, required this.tab});
  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

const _gold = Color(0xFFE3B85C);
const _medals = {1: (_gold, 72.0, 62.0), 2: (Color(0xFFC9CED6), 58.0, 44.0), 3: (Color(0xFFCD8B5A), 58.0, 32.0)};
const _grads = [
  [Color(0xFFF59E0B), Color(0xFFB45309)],
  [Color(0xFF60A5FA), Color(0xFF1E3A8A)],
  [Color(0xFFF472B6), Color(0xFF9D174D)],
  [Color(0xFF34D399), Color(0xFF065F46)],
  [Color(0xFFA78BFA), Color(0xFF4C1D95)],
  [Color(0xFFF87171), Color(0xFF7F1D1D)],
  [Color(0xFF2DD4BF), Color(0xFF134E4A)],
];

String _pad(int n) => n.toString().padLeft(2, '0');

/// 1h 05m, 4m 09s or 12s, like the web board.
String leaderDur(num sec) {
  final s = sec < 0 ? 0 : sec.floor();
  if (s >= 3600) return '${s ~/ 3600}h ${_pad(s ~/ 60 % 60)}m';
  if (s >= 60) return '${s ~/ 60}m ${_pad(s % 60)}s';
  return '${s}s';
}

String _countdown(int ms) {
  final s = ms < 0 ? 0 : ms ~/ 1000;
  return '${s ~/ 86400}d ${s ~/ 3600 % 24}h ${_pad(s ~/ 60 % 60)}m ${_pad(s % 60)}s';
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  Map<String, dynamic>? _d;
  bool _loaded = false, _missing = false;
  String? _error;
  DateTime _fetchedAt = DateTime.now();
  int _clockOffset = 0; // server clock minus ours, in ms
  Timer? _tick, _refresh;

  bool get _shown => shellTab.value == widget.tab;

  @override
  void initState() {
    super.initState();
    shellTab.addListener(_onTab);
    _onTab();
  }

  @override
  void dispose() {
    shellTab.removeListener(_onTab);
    _tick?.cancel();
    _refresh?.cancel();
    super.dispose();
  }

  void _onTab() {
    _tick?.cancel();
    _refresh?.cancel();
    if (!_shown) return;
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _d != null) setState(() {});
    });
    _refresh = Timer.periodic(const Duration(seconds: 60), (_) => _load());
  }

  Future<void> _load() async {
    try {
      final d = await api.weeklyLeaderboard();
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _error = null;
        _missing = d == null;
        _d = d;
        _fetchedAt = DateTime.now();
        final now = d?['now'];
        if (now is num) _clockOffset = now.toInt() - _fetchedAt.millisecondsSinceEpoch;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _error = '$e'.replaceFirst('Exception: ', '');
        });
      }
    }
  }

  double get _elapsed => DateTime.now().difference(_fetchedAt).inMilliseconds / 1000;

  /// Seconds watched, still counting up for whoever is watching right now.
  double _secs(Map u) => ((u['seconds'] as num?) ?? 0).toDouble() + (u['live'] == true ? _elapsed : 0);

  List<Color> _grad(String id) {
    var n = 0;
    for (final c in id.codeUnits) {
      n = (n * 31 + c) % 9973;
    }
    return _grads[n % _grads.length];
  }

  Widget _live({double size = 8}) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(color: Color(0xFF4ADE80), shape: BoxShape.circle),
      );

  Widget _avatar(Map u, double size, {Color? ring, bool me = false, bool showLive = false}) {
    final id = '${u['id']}';
    final name = '${u['name'] ?? '?'}';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(colors: _grad(id), begin: Alignment.topLeft, end: Alignment.bottomRight),
            boxShadow: [
              if (ring != null) BoxShadow(color: ring, spreadRadius: 3),
              if (me) BoxShadow(color: kAccent, spreadRadius: ring != null ? 6 : 2),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          child: u['image'] == true
              ? Image.network(api.userImageUrl(id, h: (size * 2).round()),
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _initial(name, size))
              : _initial(name, size),
        ),
        if (showLive && u['live'] == true) Positioned(right: 2, bottom: 2, child: _live(size: 11)),
      ],
    );
  }

  Widget _initial(String name, double size) => Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: TextStyle(fontSize: size / 2.6, fontWeight: FontWeight.w800, color: Colors.white),
      );

  String _hm(Map u) {
    final s = _secs(u).floor();
    return '${s ~/ 3600}h ${_pad(s ~/ 60 % 60)}m';
  }

  Widget _podium(Map u, String meId) {
    final rank = (u['rank'] as num).toInt();
    final (color, size, plinth) = _medals[rank]!;
    final me = u['id'] == meId;
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rank == 1) const Icon(Icons.emoji_events, color: _gold, size: 24),
          const SizedBox(height: 6),
          _avatar(u, size, ring: color, me: me, showLive: true),
          const SizedBox(height: 10),
          Text(me ? 'You' : '${u['name']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontWeight: FontWeight.w700, fontSize: rank == 1 ? 15 : 13, color: me ? kAccent : Colors.white)),
          Text('${_hm(u)} ${_pad(_secs(u).floor() % 60)}s',
              style: const TextStyle(fontSize: 12, color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(height: 6),
          Container(
            height: plinth,
            width: double.infinity,
            alignment: Alignment.topCenter,
            padding: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color, Colors.white.withValues(alpha: 0.04)],
              ),
            ),
            child: Text('$rank',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: Colors.black87)),
          ),
        ],
      ),
    );
  }

  /// The gap to the next place: shrinks while you watch, grows while they do.
  String _gap(Map me) {
    final g = me['gap'] as Map;
    final rate = (me['live'] == true ? 1 : 0) - (g['live'] == true ? 1 : 0);
    final base = (g['seconds'] as num).toDouble();
    return leaderDur(g['kind'] == 'ahead' ? base + rate * _elapsed : base - rate * _elapsed);
  }

  Widget _row(Map u, {required bool me, Map? top}) {
    final rank = u['rank'];
    final meData = _d!['me'] as Map;
    Widget? sub;
    if (me && rank == null) {
      sub = Text(meData['hidden'] == true ? 'Hidden from the leaderboard' : 'Watch something to join the board',
          style: const TextStyle(fontSize: 12, color: Colors.white60));
    } else if (me && (rank as num) > 5 && meData['gap'] != null) {
      sub = Text('${_gap(meData)} behind #${(meData['gap'] as Map)['rank']}',
          style: const TextStyle(fontSize: 12, color: Colors.white60));
    } else if (top != null) {
      final f = (_secs(u) / _secs(top).clamp(1, double.infinity)).clamp(0.02, 1.0);
      sub = Padding(
        padding: const EdgeInsets.only(top: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: f, minHeight: 3, color: _gold, backgroundColor: Colors.white10),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: me ? kAccent.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: me ? Border.all(color: kAccent.withValues(alpha: 0.45)) : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text(rank == null ? '–' : '$rank',
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w800, color: me ? kAccent : Colors.white60)),
          ),
          const SizedBox(width: 8),
          _avatar(u, 34, me: me),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(
                      child: Text(me ? 'You' : '${u['name']}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                  if (u['live'] == true) ...[const SizedBox(width: 6), _live()],
                ]),
                if (sub != null) sub,
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(_hm(u), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
        ],
      ),
    );
  }

  Widget _message(String text, {bool retry = false}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.emoji_events_outlined, size: 48, color: Colors.white38),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.5)),
            if (retry) ...[const SizedBox(height: 12), TextButton(onPressed: _load, child: const Text('Try again'))],
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    if (_missing) {
      return _message('This server has no Weekly Leaderboard.\nAn admin can install the Weekly Leaderboard plugin.');
    }
    if (_d == null) return _message(_error ?? 'The leaderboard did not load', retry: true);
    final d = _d!;
    final me = Map<String, dynamic>.from(d['me'] as Map);
    final top = [for (final u in (d['top'] as List? ?? const [])) Map<String, dynamic>.from(u as Map)];
    final meRank = (me['rank'] as num?)?.toInt();
    final champ = d['champion'] as Map?;
    final resetsIn = ((d['resetsAt'] as num?) ?? 0).toInt() - (DateTime.now().millisecondsSinceEpoch + _clockOffset);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('WEEKLY LEADERBOARD',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _gold, letterSpacing: 4, fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 6,
                    children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        _live(),
                        const SizedBox(width: 6),
                        Text(d['showLive'] == true ? 'Live · ${d['watchingNow'] ?? 0} watching now' : 'Live',
                            style: const TextStyle(fontSize: 12, color: Colors.white60)),
                      ]),
                      Text('Resets in ${_countdown(resetsIn)}',
                          style: const TextStyle(fontSize: 12, color: Colors.white60)),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (top.isEmpty)
                    _message('Nobody has watched anything yet this week.\nPress play and take #1.')
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final i in const [1, 0, 2])
                          if (i < top.length) _podium(top[i], '${me['id']}') else const Expanded(child: SizedBox()),
                      ],
                    ),
                  if (meRank != null && meRank <= 5 && me['gap'] != null)
                    Container(
                      margin: const EdgeInsets.only(top: 14),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: kAccent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: kAccent.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        (me['gap'] as Map)['kind'] == 'ahead'
                            ? '${_gap(me)} ahead of ${(me['gap'] as Map)['name']}'
                            : '${_gap(me)} to overtake ${(me['gap'] as Map)['name']} for #${(me['gap'] as Map)['rank']}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  for (final u in top.skip(3)) _row(u, me: u['id'] == me['id'], top: top.first),
                  if (meRank == null || meRank > 5) ...[
                    if (top.isNotEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('···', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38)),
                      ),
                    _row(me, me: true),
                  ],
                  if (champ != null) ...[
                    const SizedBox(height: 16),
                    const Divider(color: Colors.white10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.emoji_events, size: 14, color: _gold),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text.rich(
                            TextSpan(children: [
                              const TextSpan(text: "Last week's champion: "),
                              TextSpan(text: '${champ['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              TextSpan(text: ' · ${leaderDur((champ['seconds'] as num?) ?? 0)}'),
                            ]),
                            style: const TextStyle(fontSize: 12, color: Colors.white60),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
