import 'jellyfin_api.dart';

/// One season of a show with the episodes that are really on the server.
typedef SeasonGroup = ({String id, String name, int? number, List<Item> episodes});

String seasonKey(Item e) => e.seasonId ?? 'season-${e.seasonNo}';

bool _special(Item e) => e.seasonNo == 0;

/// Drops placeholders of episodes nobody has, and puts the rest in watching order: specials last.
List<Item> inWatchingOrder(List<Item> all) {
  int season(Item e) => _special(e) ? 1 << 21 : e.seasonNo ?? 1 << 20;
  final list = [for (final e in all) if (!e.isMissing) e];
  final at = {for (var i = 0; i < list.length; i++) list[i]: i}; // List.sort is not stable
  return list
    ..sort((a, b) {
      var c = season(a).compareTo(season(b));
      if (c == 0) c = (a.episodeNo ?? 1 << 20).compareTo(b.episodeNo ?? 1 << 20);
      return c != 0 ? c : at[a]!.compareTo(at[b]!);
    });
}

List<SeasonGroup> bySeason(List<Item> episodes) {
  final map = <String, List<Item>>{};
  for (final e in episodes) {
    (map[seasonKey(e)] ??= []).add(e);
  }
  return [
    for (final MapEntry(:key, value: eps) in map.entries)
      (
        id: key,
        name: eps.first.seasonName ??
            switch (eps.first.seasonNo) { null => 'Episodes', 0 => 'Specials', final n => 'Season $n' },
        number: eps.first.seasonNo,
        episodes: eps,
      ),
  ];
}

/// What plays after [id]: the rest of its season, then the season that follows it. Never jumps
/// over a season that is not here, nor between specials and the show itself.
Item? episodeAfter(List<Item> episodes, String id) {
  final i = episodes.indexWhere((e) => e.id == id);
  if (i < 0 || i + 1 >= episodes.length) return null;
  final cur = episodes[i], next = episodes[i + 1];
  if (seasonKey(cur) == seasonKey(next)) return next;
  return cur.seasonNo != null && cur.seasonNo != 0 && next.seasonNo == cur.seasonNo! + 1 ? next : null;
}

/// "4 seasons · 89 episodes". Specials count only when a show has nothing else.
String episodeTotals(List<Item> episodes) {
  String n(int c, String one) => c == 1 ? '1 $one' : '$c ${one}s';
  final main = [for (final e in episodes) if (!_special(e)) e];
  if (main.isEmpty) return episodes.isEmpty ? '' : n(episodes.length, 'special');
  final seasons = {for (final e in main) if (e.seasonId != null || e.seasonNo != null) seasonKey(e)}.length;
  return [if (seasons > 0) n(seasons, 'season'), n(main.length, 'episode')].join(' · ');
}
