import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../api/jellyfin_api.dart';

/// Bumped whenever the Seerr connection or the request list changes.
final ValueNotifier<int> seerrChanged = ValueNotifier<int>(0);

/// A movie or show from Seerr (TMDB data plus what Seerr knows about it).
class SeerrItem {
  final int id; // TMDB id
  final String mediaType; // 'movie', 'tv' or 'collection'
  final String title;
  final String? overview, posterPath, backdropPath, jellyfinMediaId;
  final int? year;

  /// 0 = not requested, 2 = pending, 3 = processing, 4 = partly available, 5 = available.
  final int status;
  final List<int> seasons;

  /// Season number -> status (2 pending, 3 processing, 4 partly, 5 available). Missing = not requested.
  final Map<int, int> seasonStatus;

  /// The collection a film belongs to. Only [SeerrClient.details] knows it.
  final SeerrItem? partOf;

  SeerrItem({
    required this.id,
    required this.mediaType,
    required this.title,
    this.overview,
    this.posterPath,
    this.backdropPath,
    this.jellyfinMediaId,
    this.year,
    this.status = 0,
    this.seasons = const [],
    this.seasonStatus = const {},
    this.partOf,
  });

  factory SeerrItem.fromJson(Map<String, dynamic> j, {String? type}) {
    final mt = '${j['mediaType'] ?? type ?? 'movie'}';
    final date = '${j['releaseDate'] ?? j['firstAirDate'] ?? ''}';
    final info = j['mediaInfo'] as Map?;
    final rawSeasons = (j['seasons'] as List?) ?? const [];
    final seasons = <int>[];
    for (final s in rawSeasons) {
      final n = (s is Map ? s['seasonNumber'] : null);
      if (n is int && n > 0) seasons.add(n);
    }
    final seasonStatus = <int, int>{};
    for (final s in (info?['seasons'] as List?) ?? const []) {
      if (s is Map && s['seasonNumber'] is int && s['status'] is int) {
        seasonStatus[s['seasonNumber'] as int] = s['status'] as int;
      }
    }
    return SeerrItem(
      id: j['id'] as int,
      mediaType: mt,
      title: '${j['title'] ?? j['name'] ?? ''}',
      overview: j['overview'] as String?,
      posterPath: j['posterPath'] as String?,
      backdropPath: j['backdropPath'] as String?,
      year: date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
      status: (info?['status'] is int) ? info!['status'] as int : 0,
      jellyfinMediaId: info?['jellyfinMediaId']?.toString(),
      seasons: seasons,
      seasonStatus: seasonStatus,
      partOf: j['collection'] is Map
          ? SeerrItem.fromJson(Map<String, dynamic>.from(j['collection'] as Map), type: 'collection')
          : null,
    );
  }

  bool get isCollection => mediaType == 'collection';
  String get typeLabel => switch (mediaType) { 'tv' => 'Series', 'collection' => 'Collection', _ => 'Movie' };

  String? poster({int w = 342}) =>
      posterPath == null ? null : 'https://image.tmdb.org/t/p/w$w$posterPath';
  String? backdrop({int w = 780}) =>
      backdropPath == null ? null : 'https://image.tmdb.org/t/p/w$w$backdropPath';
}

/// One request made by a user.
class SeerrRequest {
  final int id;

  /// 1 = pending approval, 2 = approved, 3 = declined, 4 = failed, 5 = completed.
  final int status;
  final String mediaType;
  final int tmdbId;
  final int mediaStatus;
  final String? jellyfinMediaId;
  final DateTime? createdAt;

  SeerrRequest({
    required this.id,
    required this.status,
    required this.mediaType,
    required this.tmdbId,
    required this.mediaStatus,
    this.jellyfinMediaId,
    this.createdAt,
  });

  factory SeerrRequest.fromJson(Map<String, dynamic> j) {
    final media = (j['media'] as Map?) ?? const {};
    return SeerrRequest(
      id: j['id'] as int,
      status: (j['status'] as int?) ?? 1,
      mediaType: '${j['type'] ?? media['mediaType'] ?? 'movie'}',
      tmdbId: (media['tmdbId'] as int?) ?? 0,
      mediaStatus: (media['status'] as int?) ?? 0,
      jellyfinMediaId: media['jellyfinMediaId']?.toString(),
      createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}'),
    );
  }
}

/// Talks to Seerr using the person's own Jellyfin sign-in. No API key is ever stored
/// on a device, so nobody can get more rights in Seerr than their account already has.
class SeerrClient {
  String? baseUrl, cookie, displayName;
  int? userId;
  late SharedPreferences _p;
  Future<void>? _loading;
  final Map<String, Future<SeerrItem>> _detailCache = {};

  bool get configured => (baseUrl ?? '').isNotEmpty;
  bool get connected => configured && cookie != null;

  Future<void> load() => _loading ??= _doLoad();

  Future<void> _doLoad() async {
    _p = await SharedPreferences.getInstance();
    baseUrl = _p.getString('seerrUrl');
    cookie = _p.getString('seerrCookie');
    userId = _p.getInt('seerrUserId');
    displayName = _p.getString('seerrName');
  }

  Future<void> _save() async {
    Future<void> put(String k, String? v) async {
      if (v == null) {
        await _p.remove(k);
      } else {
        await _p.setString(k, v);
      }
    }
    await put('seerrUrl', baseUrl);
    await put('seerrCookie', cookie);
    await put('seerrName', displayName);
    if (userId == null) {
      await _p.remove('seerrUserId');
    } else {
      await _p.setInt('seerrUserId', userId!);
    }
  }

  void _bump() => seerrChanged.value++;

  String? normalizeUrl(String? u) {
    if (u == null) return null;
    var s = u.trim();
    if (s.isEmpty) return null;
    if (!s.contains('://')) s = 'https://$s';
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// Changes the Seerr address. A different address means a different Seerr, so the session is dropped.
  Future<void> setUrl(String? url) async {
    await load();
    final clean = normalizeUrl(url);
    if (clean == baseUrl) return;
    baseUrl = clean;
    cookie = null;
    userId = null;
    displayName = null;
    _detailCache.clear();
    await _save();
    _bump();
  }

  /// Checks that an address really is a Seerr server. Returns its version.
  Future<String> test(String url) async {
    final s = normalizeUrl(url);
    if (s == null) throw Exception('Enter the Seerr address first');
    final http.Response r;
    try {
      r = await http.get(Uri.parse('$s/api/v1/status')).timeout(const Duration(seconds: 10));
    } catch (_) {
      throw Exception('Could not reach $s');
    }
    if (r.statusCode != 200) {
      throw Exception('That address did not answer like Seerr (HTTP ${r.statusCode})');
    }
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      return '${j['version'] ?? 'unknown'}';
    } catch (_) {
      throw Exception('That address is not a Seerr server');
    }
  }

  /// Signs in to Seerr with the Jellyfin username and password.
  Future<void> login(String username, String password) async {
    await load();
    if (!configured) throw Exception('Seerr is not set up on this server');
    final r = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/jellyfin'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'username': username, 'password': password}),
    );
    if (r.statusCode != 200) {
      throw Exception(r.statusCode == 401 || r.statusCode == 403
          ? 'Seerr did not accept your Jellyfin sign-in. Ask the admin to import you in Seerr or turn on new Jellyfin sign-ins.'
          : 'Seerr replied ${r.statusCode}');
    }
    final raw = r.headers['set-cookie'] ?? '';
    final m = RegExp(r'connect\.sid=[^;,\s]+').firstMatch(raw);
    final c = m?.group(0) ?? (raw.isNotEmpty ? raw.split(';').first.trim() : null);
    if (c == null || c.isEmpty) {
      throw Exception('Seerr did not start a session. Check the Seerr address.');
    }
    cookie = c;
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    userId = j is Map ? j['id'] as int? : null;
    displayName = '${(j is Map ? (j['displayName'] ?? j['jellyfinUsername'] ?? j['username']) : null) ?? username}';
    await _save();
    _bump();
  }

  Future<void> disconnect() async {
    await load();
    cookie = null;
    userId = null;
    displayName = null;
    await _save();
    _bump();
  }

  /// Reads the address the admin saved on the Jellyfin server.
  Future<void> syncServerConfig() async {
    await load();
    final url = await api.serverSeerrUrl(); // null = could not check, '' = none saved
    if (url == null) return;
    await setUrl(url.isEmpty ? null : url);
  }

  /// Called right after a PR1ME sign-in, while the password is still at hand.
  Future<void> autoConnect(String username, String password) async {
    try {
      await syncServerConfig();
      if (configured) await login(username, password);
    } catch (_) {}
  }

  Map<String, String> get _h => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (cookie != null) 'Cookie': cookie!,
      };

  void _check(http.Response r) {
    if (r.statusCode >= 200 && r.statusCode < 300) return;
    if (r.statusCode == 401) {
      cookie = null;
      _save();
      _bump();
      throw Exception('Your Seerr session ended. Connect again from the Requests page.');
    }
    var msg = 'Seerr replied ${r.statusCode}';
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map && j['message'] != null) msg = '${j['message']}';
    } catch (_) {}
    if (r.statusCode == 403) msg = 'Your Seerr account is not allowed to do that.';
    throw Exception(msg);
  }

  Future<dynamic> _get(String path) async {
    final r = await http.get(Uri.parse('$baseUrl/api/v1$path'), headers: _h);
    _check(r);
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<List<SeerrItem>> _list(String path, {String? type}) async {
    final j = await _get(path);
    final res = (j is Map ? j['results'] as List? : null) ?? const [];
    final out = <SeerrItem>[];
    for (final e in res) {
      if (e is! Map) continue;
      final mt = '${e['mediaType'] ?? type}';
      if (mt != 'movie' && mt != 'tv' && mt != 'collection') continue; // the rest is people
      out.add(SeerrItem.fromJson(Map<String, dynamic>.from(e), type: mt));
    }
    return out;
  }

  Future<List<SeerrItem>> trending() => _list('/discover/trending?page=1');
  Future<List<SeerrItem>> popularMovies() => _list('/discover/movies?page=1', type: 'movie');
  Future<List<SeerrItem>> popularShows() => _list('/discover/tv?page=1', type: 'tv');
  Future<List<SeerrItem>> search(String q) =>
      _list('/search?query=${Uri.encodeComponent(q)}&page=1');

  /// Search results with each collection after its first film. Seerr's search doesn't list them,
  /// but every film says which one it belongs to.
  Future<List<SeerrItem>> withCollections(List<SeerrItem> found) async {
    final sets = await Future.wait([
      for (final x in found)
        x.mediaType == 'movie'
            ? details('movie', x.id).then<SeerrItem?>((d) => d.partOf).catchError((_) => null)
            : Future<SeerrItem?>.value(),
    ]);
    final seen = {for (final x in found) if (x.isCollection) x.id};
    return [
      for (final (i, x) in found.indexed) ...[
        x,
        if (sets[i] != null && seen.add(sets[i]!.id)) sets[i]!,
      ],
    ];
  }

  /// A film collection and its films, oldest first.
  Future<({SeerrItem about, List<SeerrItem> parts})> collection(int id) async {
    final j = Map<String, dynamic>.from(await _get('/collection/$id') as Map);
    final films = [
      for (final e in (j['parts'] as List?) ?? const [])
        if (e is Map) e,
    ]..sort((a, b) => _released(a).compareTo(_released(b)));
    return (
      about: SeerrItem.fromJson(j, type: 'collection'),
      parts: [for (final e in films) SeerrItem.fromJson(Map<String, dynamic>.from(e), type: 'movie')],
    );
  }

  static String _released(Map e) {
    final d = '${e['releaseDate'] ?? ''}';
    return d.isEmpty ? '9999' : d; // not announced yet: last
  }

  Future<SeerrItem> details(String type, int id, {bool fresh = false}) {
    final key = '$type$id';
    if (fresh) _detailCache.remove(key);
    return _detailCache.putIfAbsent(key, () async {
      try {
        final j = await _get('/${type == 'tv' ? 'tv' : 'movie'}/$id');
        return SeerrItem.fromJson(Map<String, dynamic>.from(j as Map), type: type);
      } catch (e) {
        _detailCache.remove(key);
        rethrow;
      }
    });
  }

  Future<List<SeerrRequest>> myRequests() async {
    final who = userId != null ? '&requestedBy=$userId' : '';
    final j = await _get('/request?take=50&skip=0&sort=added$who');
    final res = (j is Map ? j['results'] as List? : null) ?? const [];
    return [
      for (final e in res)
        if (e is Map) SeerrRequest.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  Future<void> request(String type, int id, {List<int>? seasons}) async {
    final body = type == 'tv'
        ? {'mediaType': 'tv', 'mediaId': id, 'seasons': seasons ?? 'all'}
        : {'mediaType': 'movie', 'mediaId': id};
    final r = await http.post(
      Uri.parse('$baseUrl/api/v1/request'),
      headers: _h,
      body: jsonEncode(body),
    );
    _check(r);
    _detailCache.remove('$type$id');
    _bump();
  }
}

final SeerrClient seerr = SeerrClient();
