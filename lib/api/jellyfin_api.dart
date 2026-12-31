import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../disk_cache.dart';
import '../server_config.dart';
import 'episodes.dart';

class Person {
  final String id, name;
  final String? role, type;
  final bool hasImage;
  Person(this.id, this.name, this.role, this.type, this.hasImage);
}

class Chapter {
  final String name;
  final Duration start;

  /// Position in the chapter list and the picture tag, when the server made chapter pictures.
  final int index;
  final String? imageTag;
  Chapter(this.name, this.start, {this.index = 0, this.imageTag});
}

/// One audio, video or subtitle stream inside the file, as reported by the server.
class StreamInfo {
  final int index;
  final String type; // Video, Audio, Subtitle
  final String? codec, language, title, videoRange;
  final int? width, height, channels, bitDepth;
  final double? fps;
  final bool isDefault, isForced, isExternal;
  StreamInfo({
    required this.index,
    required this.type,
    this.codec,
    this.language,
    this.title,
    this.videoRange,
    this.width,
    this.height,
    this.channels,
    this.fps,
    this.bitDepth,
    this.isDefault = false,
    this.isForced = false,
    this.isExternal = false,
  });
}

/// Seek-preview thumbnails the server generated for a video.
class TrickplayInfo {
  final String mediaSourceId;
  final int width, thumbW, thumbH, tileW, tileH, count, intervalMs;
  TrickplayInfo({
    required this.mediaSourceId,
    required this.width,
    required this.thumbW,
    required this.thumbH,
    required this.tileW,
    required this.tileH,
    required this.count,
    required this.intervalMs,
  });

  static TrickplayInfo? parse(dynamic t) {
    if (t is! Map || t.isEmpty) return null;
    for (final e in t.entries) {
      final inner = e.value;
      if (inner is! Map || inner.isEmpty) continue;
      final keys = inner.keys.map((k) => int.tryParse('$k') ?? 0).where((k) => k > 0).toList()
        ..sort();
      if (keys.isEmpty) continue;
      final w = keys.firstWhere((k) => k >= 200, orElse: () => keys.last);
      final d = inner['$w'];
      if (d is! Map) continue;
      int n(String k) => (d[k] as num?)?.toInt() ?? 0;
      if (n('Width') == 0 || n('Interval') == 0 || n('TileWidth') == 0) continue;
      return TrickplayInfo(
        mediaSourceId: '${e.key}',
        width: w,
        thumbW: n('Width'),
        thumbH: n('Height'),
        tileW: n('TileWidth'),
        tileH: n('TileHeight'),
        count: n('ThumbnailCount'),
        intervalMs: n('Interval'),
      );
    }
    return null;
  }
}

/// One playable version of a title (a movie can have a 4K and a 1080p file).
/// Blu-ray and DVD subtitles are pictures, not text. Only mpv can draw them.
bool isPictureSub(String? codec) => const {
      'hdmv_pgs_subtitle', 'pgssub', 'dvd_subtitle', 'dvdsub', 'dvb_subtitle', //
    }.contains((codec ?? '').toLowerCase());

/// The subtitles a person can pick: first those inside the file, in its own order, as mpv numbers
/// them, then the text files next to it (.srt, .ass...), which come through the server.
List<StreamInfo> subtitleChoices(List<StreamInfo> streams) {
  final subs = streams.where((s) => s.type == 'Subtitle');
  return [...subs.where((s) => !s.isExternal), ...subs.where((s) => s.isExternal && !isPictureSub(s.codec))];
}

class MediaSourceInfo {
  final String id;
  final String? name, container, videoCodec;
  final int? width, height, bitrate, size;
  final double? fps;
  MediaSourceInfo({
    required this.id,
    this.name,
    this.container,
    this.videoCodec,
    this.width,
    this.height,
    this.bitrate,
    this.size,
    this.fps,
  });
}

class Item {
  final String id, name, type;
  final String? overview, seriesName, collectionType;
  final int? year, runtimeTicks, positionTicks, episodeNo, seasonNo;
  final bool hasPrimary, hasBackdrop, played;

  // Extra details, filled when a single item is loaded.
  final List<String> genres;
  final String? officialRating, tagline, seriesId, seasonId, seasonName, parentBackdropItemId;
  final bool isMissing; // a placeholder for an episode that is not on the server
  final double? communityRating;
  final bool isFavorite, hasParentBackdrop;
  final DateTime? lastPlayed;
  final List<Person> people;
  final List<Chapter> chapters;
  final List<StreamInfo> streams;
  final TrickplayInfo? trickplay;
  final List<MediaSourceInfo> sources;
  final DateTime? premiereDate;
  final String? tmdbId;
  final int? childCount;

  Item({
    required this.id,
    required this.name,
    required this.type,
    this.overview,
    this.seriesName,
    this.collectionType,
    this.year,
    this.runtimeTicks,
    this.positionTicks,
    this.episodeNo,
    this.seasonNo,
    this.hasPrimary = false,
    this.hasBackdrop = false,
    this.played = false,
    this.genres = const [],
    this.officialRating,
    this.tagline,
    this.seriesId,
    this.seasonId,
    this.seasonName,
    this.isMissing = false,
    this.parentBackdropItemId,
    this.communityRating,
    this.isFavorite = false,
    this.tmdbId,
    this.childCount,
    this.hasParentBackdrop = false,
    this.lastPlayed,
    this.people = const [],
    this.chapters = const [],
    this.streams = const [],
    this.trickplay,
    this.sources = const [],
    this.premiereDate,
  });

  factory Item.fromJson(Map<String, dynamic> j) {
    final tags = (j['ImageTags'] as Map?) ?? {};
    final ud = (j['UserData'] as Map?) ?? {};

    // Streams: top level for single items, otherwise inside the first media source.
    var rawStreams = j['MediaStreams'] as List?;
    if (rawStreams == null) {
      final src = j['MediaSources'] as List?;
      if (src != null && src.isNotEmpty && src.first is Map) {
        rawStreams = (src.first as Map)['MediaStreams'] as List?;
      }
    }
    final streams = <StreamInfo>[
      for (final s in rawStreams ?? const [])
        if (s is Map)
          StreamInfo(
            index: (s['Index'] as num?)?.toInt() ?? 0,
            type: '${s['Type']}',
            codec: s['Codec'] as String?,
            language: s['Language'] as String?,
            title: s['Title'] as String?,
            videoRange: s['VideoRange'] as String?,
            width: (s['Width'] as num?)?.toInt(),
            height: (s['Height'] as num?)?.toInt(),
            channels: (s['Channels'] as num?)?.toInt(),
            fps: ((s['RealFrameRate'] ?? s['AverageFrameRate']) as num?)?.toDouble(),
            bitDepth: (s['BitDepth'] as num?)?.toInt(),
            isDefault: s['IsDefault'] == true,
            isForced: s['IsForced'] == true,
            isExternal: s['IsExternal'] == true,
          ),
    ];

    final people = <Person>[
      for (final p in (j['People'] as List?) ?? const [])
        if (p is Map && p['Id'] != null)
          Person('${p['Id']}', '${p['Name'] ?? ''}', p['Role'] as String?, p['Type'] as String?,
              p['PrimaryImageTag'] != null),
    ];

    final chapterList = (j['Chapters'] as List?) ?? const [];
    final chapters = <Chapter>[
      for (var ci = 0; ci < chapterList.length; ci++)
        if (chapterList[ci] is Map)
          Chapter(
            '${(chapterList[ci] as Map)['Name'] ?? ''}',
            Duration(
                milliseconds:
                    (((chapterList[ci] as Map)['StartPositionTicks'] as num?) ?? 0) ~/ 10000),
            index: ci,
            imageTag: (chapterList[ci] as Map)['ImageTag']?.toString(),
          ),
    ];

    final sources = <MediaSourceInfo>[
      for (final ms in (j['MediaSources'] as List?) ?? const [])
        if (ms is Map)
          () {
            final vs = ((ms['MediaStreams'] as List?) ?? const [])
                .whereType<Map>()
                .where((x) => x['Type'] == 'Video')
                .toList();
            final v = vs.isEmpty ? null : vs.first;
            return MediaSourceInfo(
              id: '${ms['Id']}',
              name: ms['Name'] as String?,
              container: ms['Container'] as String?,
              size: (ms['Size'] as num?)?.toInt(),
              bitrate: (ms['Bitrate'] as num?)?.toInt(),
              videoCodec: v?['Codec'] as String?,
              width: (v?['Width'] as num?)?.toInt(),
              height: (v?['Height'] as num?)?.toInt(),
              fps: ((v?['RealFrameRate'] ?? v?['AverageFrameRate']) as num?)?.toDouble(),
            );
          }(),
    ];

    return Item(
      id: j['Id'],
      name: j['Name'] ?? '',
      type: j['Type'] ?? '',
      overview: j['Overview'],
      seriesName: j['SeriesName'],
      collectionType: j['CollectionType'],
      year: j['ProductionYear'],
      runtimeTicks: j['RunTimeTicks'],
      positionTicks: ud['PlaybackPositionTicks'],
      episodeNo: j['IndexNumber'],
      seasonNo: j['ParentIndexNumber'],
      hasPrimary: tags['Primary'] != null,
      hasBackdrop: ((j['BackdropImageTags'] as List?) ?? []).isNotEmpty,
      played: ud['Played'] == true,
      genres: [for (final g in (j['Genres'] as List?) ?? const []) '$g'],
      officialRating: j['OfficialRating'] as String?,
      tagline: ((j['Taglines'] as List?) ?? const []).isEmpty ? null : '${(j['Taglines'] as List).first}',
      seriesId: j['SeriesId'] as String?,
      seasonId: j['SeasonId'] as String?,
      seasonName: j['SeasonName'] as String?,
      isMissing: j['LocationType'] == 'Virtual',
      parentBackdropItemId: j['ParentBackdropItemId'] as String?,
      communityRating: (j['CommunityRating'] as num?)?.toDouble(),
      isFavorite: ud['IsFavorite'] == true,
      hasParentBackdrop: ((j['ParentBackdropImageTags'] as List?) ?? []).isNotEmpty,
      lastPlayed: DateTime.tryParse('${ud['LastPlayedDate'] ?? ''}'),
      people: people,
      chapters: chapters,
      streams: streams,
      trickplay: TrickplayInfo.parse(j['Trickplay']),
      sources: sources,
      premiereDate: DateTime.tryParse('${j['PremiereDate'] ?? ''}'),
      tmdbId: ((j['ProviderIds'] as Map?)?['Tmdb'])?.toString(),
      childCount: (j['ChildCount'] as num?)?.toInt(),
    );
  }

  /// How many titles a collection holds; null for anything else, or when it is not known.
  int? get collectionSize => type == 'BoxSet' && (childCount ?? 0) > 0 ? childCount : null;

  /// Movie, Series, Collection, Episode...
  String get typeLabel {
    switch (type) {
      case 'Movie':
        return 'Movie';
      case 'Series':
        return 'Series';
      case 'BoxSet':
        return 'Collection';
      case 'Episode':
        return 'Episode';
      case 'Season':
        return 'Season';
      default:
        return type;
    }
  }

  bool get isPlayable =>
      type == 'Movie' || type == 'Episode' || type == 'Video' || type == 'MusicVideo';

  bool get isWide =>
      type == 'Episode' || type == 'CollectionFolder' || type == 'UserView';

  /// The item whose Backdrop image best represents this one (itself, or its series).
  String? get backdropOwnerId =>
      hasBackdrop ? id : (hasParentBackdrop ? parentBackdropItemId : null);

  double? get progress {
    if ((runtimeTicks ?? 0) > 0 && (positionTicks ?? 0) > 0) {
      return (positionTicks! / runtimeTicks!).clamp(0.0, 1.0);
    }
    return null;
  }

  Duration get resumePosition =>
      Duration(milliseconds: (positionTicks ?? 0) ~/ 10000);

  Duration get runtime => Duration(milliseconds: (runtimeTicks ?? 0) ~/ 10000);

  String get subtitle {
    if (type == 'Episode') {
      final s = seasonNo != null ? 'S$seasonNo' : '';
      final e = episodeNo != null ? 'E$episodeNo' : '';
      return [if (s.isNotEmpty || e.isNotEmpty) '$s$e', if (seriesName != null) seriesName!]
          .join(' · ');
    }
    return year?.toString() ?? '';
  }
}

/// A skippable part of a video (intro, recap, credits...) reported by the server.
/// Filled by Jellyfin's Media Segments API, which plugins such as Intro Skipper write to.
class Segment {
  final String type;
  final Duration start, end;
  Segment(this.type, this.start, this.end);
}

/// PR1ME keeps the server-wide Seerr address as a one-line comment inside Jellyfin's
/// Custom CSS (Dashboard > General). Every client can read it without logging in.
final RegExp _seerrMarker = RegExp(r'/\*\s*prism:seerr=(\S+?)\s*\*/');

/// A server plugin answered with an error.
class PluginError implements Exception {
  final int status;
  const PluginError(this.status);
  @override
  String toString() => 'The server replied $status';
}

class JellyfinApi {
  String server = '';
  String? token, userId, userName;
  String deviceId = '';
  bool isAdmin = false;
  late SharedPreferences _p;

  bool get isLoggedIn => token != null && server.isNotEmpty;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    server = _p.getString('server') ?? '';
    token = _p.getString('token');
    userId = _p.getString('userId');
    userName = _p.getString('userName');
    deviceId = _p.getString('deviceId') ?? _genId();
    await _p.setString('deviceId', deviceId);
    _openCache();
  }

  void _openCache() {
    diskCache.open('$server $userId');
    serverConfig.reset();
  }

  /// Servers that answered an http address by sending us to https.
  final Map<String, String> _moved = {};

  /// The server now insists on https: use that from here on, for this and every later start.
  void movedToHttps(Uri from, Uri to) {
    if (from.path != to.path) return;
    _moved[from.origin] = to.origin;
    if (server == from.origin || server.startsWith('${from.origin}/')) {
      server = server.replaceFirst(from.origin, to.origin);
      _p.setString('server', server);
    }
  }

  String _genId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  String get _authValue =>
      'MediaBrowser Client="PR1ME", Device="${Platform.operatingSystem}", '
      'DeviceId="$deviceId", Version="0.1.0"'
      '${token != null ? ', Token="$token"' : ''}';

  Map<String, String> get _h => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        // Standard header (Jellyfin 10.9+), plus the legacy one for older servers.
        'Authorization': _authValue,
        'X-Emby-Authorization': _authValue,
      };

  Future<void> login(String url, String user, String pw) async {
    var s = url.trim();
    final bare = !s.contains('://');
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (bare) {
      // no http:// or https:// typed: the encrypted one if the server has it
      try {
        final r = await http.get(Uri.parse('https://$s/System/Info/Public')).timeout(const Duration(seconds: 6));
        s = '${r.statusCode == 200 ? 'https' : 'http'}://$s';
      } catch (_) {
        s = 'http://$s';
      }
    }
    final r = await http.post(
      Uri.parse('$s/Users/AuthenticateByName'),
      headers: _h,
      body: jsonEncode({'Username': user, 'Pw': pw}),
    );
    if (r.statusCode != 200) {
      final body = utf8.decode(r.bodyBytes, allowMalformed: true).trim();
      final short = body.length > 200 ? body.substring(0, 200) : body;
      throw Exception(r.statusCode == 401
          ? 'Wrong username or password'
          : 'Server replied ${r.statusCode}${short.isEmpty ? '' : ': $short'}');
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final origin = Uri.parse(s).origin;
    server = s.replaceFirst(origin, _moved[origin] ?? origin);
    token = j['AccessToken'];
    userId = j['User']['Id'];
    userName = j['User']['Name'];
    await _p.setString('server', server);
    await _p.setString('token', token!);
    await _p.setString('userId', userId!);
    await _p.setString('userName', userName ?? '');
    _openCache();
  }

  Future<void> logout() async {
    // end it on the server too, so the old sign-in is useless to anyone; offline, only here
    _post('/Sessions/Logout', {});
    token = null;
    await _p.remove('token');
    await diskCache.clear();
  }

  /// [keep] stores the answer on disk under that name, for [kept] at the next start.
  Future<dynamic> _get(String path, [Map<String, String>? q, String? keep]) async {
    final r = await http.get(
      Uri.parse('$server$path').replace(queryParameters: q),
      headers: _h,
    );
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode} on $path');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (keep != null) diskCache.keep(keep, j);
    return j;
  }

  /// The list a [_get] stored earlier, or null.
  List<Item>? kept(String keep) {
    try {
      final j = diskCache.kept(keep);
      return j == null ? null : _items(j);
    } catch (_) {
      return null;
    }
  }

  Future<void> _post(String path, Map<String, dynamic> body) async {
    try {
      await http.post(Uri.parse('$server$path'), headers: _h, body: jsonEncode(body));
    } catch (_) {}
  }

  /// A call to a server plugin. Returns its JSON, or null when it answers with nothing.
  Future<dynamic> plugin(String method, String path, [Object? body]) async {
    final url = Uri.parse('$server$path');
    final data = body == null ? null : jsonEncode(body);
    final r = switch (method) {
      'POST' => await http.post(url, headers: _h, body: data),
      'DELETE' => await http.delete(url, headers: _h),
      _ => await http.get(url, headers: _h),
    };
    if (r.statusCode >= 300) throw PluginError(r.statusCode);
    return r.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
  }

  /// Jellyfin's live connection. The sign-in goes in a header, so it never shows in a link.
  Future<WebSocket> openSocket() => WebSocket.connect(
      '${server.replaceFirst(RegExp('^http'), 'ws')}/socket?deviceId=$deviceId',
      headers: {'Authorization': _authValue});

  List<Item> _items(dynamic j) =>
      ((j is Map ? j['Items'] : j) as List).map((e) => Item.fromJson(e)).toList();

  Future<List<Item>> views() async => _items(await _get('/Users/$userId/Views', null, 'views'));

  Future<List<Item>> resume() async => _items(await _get(
      '/Users/$userId/Items/Resume',
      {'Limit': '12', 'MediaTypes': 'Video', 'Fields': 'Overview'}, 'resume'));

  Future<List<Item>> latest(String parentId) async => _items(await _get(
      '/Users/$userId/Items/Latest',
      {'ParentId': parentId, 'Limit': '16', 'Fields': 'Overview'}, 'latest $parentId'));

  Future<List<Item>> children(String parentId, {String? keep}) async => _items(await _get(
      '/Users/$userId/Items', {
        'ParentId': parentId,
        'SortBy': 'ParentIndexNumber,IndexNumber,SortName',
        'SortOrder': 'Ascending',
        'Limit': '500',
        'Fields': 'Overview',
      }, keep));

  /// What is in a collection, always oldest release first. The server puts titles without a date
  /// first, so the order is made here.
  Future<List<Item>> collectionItems(String id) async => byRelease(_items(await _get(
      '/Users/$userId/Items', {'ParentId': id, 'Fields': 'Overview,Genres,ChildCount'})));

  static List<Item> byRelease(List<Item> l) {
    DateTime date(Item i) => i.premiereDate ?? DateTime.utc(i.year ?? 9999);
    return [...l]..sort((a, b) {
        final d = date(a).compareTo(date(b));
        return d != 0 ? d : a.name.compareTo(b.name);
      });
  }

  /// Library browsing with sort, filter, genre and starting-letter ('#' = not a letter).
  Future<({List<Item> items, int total})> browse({
    String? parentId,
    String sortBy = 'SortName',
    bool descending = false,
    String filter = 'all',
    String? genre,
    String? letter,
    int start = 0,
    int limit = 60,
  }) async {
    final filters = <String>[
      if (filter == 'unplayed') 'IsUnplayed',
      if (filter == 'played') 'IsPlayed',
      if (filter == 'favorite' || parentId == null) 'IsFavorite',
    ];
    final q = <String, String>{
      if (parentId != null) 'ParentId': parentId,
      'IncludeItemTypes': 'Movie,Series,BoxSet',
      'Recursive': 'true',
      'SortBy': sortBy,
      'SortOrder': descending ? 'Descending' : 'Ascending',
      if (filters.isNotEmpty) 'Filters': filters.join(','),
      if (genre != null) 'Genres': genre,
      if (letter == '#') 'NameLessThan': 'A',
      if (letter != null && letter != '#') 'NameStartsWith': letter,
      'StartIndex': '$start',
      'Limit': '$limit',
      'EnableTotalRecordCount': 'true',
      'Fields': 'Overview,ChildCount',
    };
    final j = await _get('/Users/$userId/Items', q);
    return (items: _items(j), total: (j['TotalRecordCount'] as num?)?.toInt() ?? 0);
  }

  Future<List<String>> genres(String? parentId) async {
    final j = await _get('/Genres', {
      'UserId': userId!,
      if (parentId != null) 'ParentId': parentId,
      'SortBy': 'SortName',
    });
    return [for (final e in (j['Items'] as List)) e['Name'] as String];
  }

  Future<List<Item>> seasons(String seriesId) async => _items(await _get(
      '/Shows/$seriesId/Seasons', {'UserId': '$userId', 'Fields': 'Overview'}));

  /// Episodes of one season (or all of them when [seasonId] is null).
  Future<List<Item>> episodes(String seriesId, {String? seasonId}) async => _items(await _get(
      '/Shows/$seriesId/Episodes', {
        'UserId': '$userId',
        'Fields': 'Overview,MediaSources',
        if (seasonId != null) 'SeasonId': seasonId,
      }));

  /// Every episode of a series that is on the server, in watching order, without the heavy details.
  Future<List<Item>> allEpisodes(String seriesId) async => inWatchingOrder(
      _items(await _get('/Shows/$seriesId/Episodes', {'UserId': '$userId'})));

  /// The episode to watch next in a series (resume or the first unwatched one).
  Future<Item?> nextUp(String seriesId) async {
    final l = _items(await _get('/Shows/NextUp', {
      'UserId': '$userId',
      'SeriesId': seriesId,
      'Limit': '1',
      'Fields': 'Overview',
    }));
    return l.isEmpty ? null : l.first;
  }

  Future<Item> item(String id) async =>
      Item.fromJson(await _get('/Users/$userId/Items/$id'));

  Future<List<Item>> search(String q) async => _items(await _get(
      '/Users/$userId/Items', {
        'SearchTerm': q,
        'Recursive': 'true',
        'IncludeItemTypes': 'Movie,Series,BoxSet',
        'Limit': '80',
        'Fields': 'Overview,ChildCount',
      }));

  Future<List<Item>> searchEpisodes(String q) async => _items(await _get(
      '/Users/$userId/Items', {
        'SearchTerm': q,
        'Recursive': 'true',
        'IncludeItemTypes': 'Episode',
        'Limit': '20',
        'Fields': 'Overview',
      }));

  /// Episodes that have not aired yet, for series in your libraries (needs the library to
  /// keep unaired episodes, which Jellyfin does by default for shows with scheduled episodes).
  Future<List<Item>> upcoming() async => _items(await _get('/Shows/Upcoming', {
        'userId': userId!,
        'limit': '100',
        'Fields': 'AirTime,Overview',
      }));

  /// Intro / recap / credits markers. Empty list if the server has none.
  Future<List<Segment>> segments(String id) async {
    try {
      final j = await _get('/MediaSegments/$id');
      final list = (j is Map ? j['Items'] : null) as List? ?? [];
      return list
          .map((e) => Segment(
                '${e['Type']}',
                Duration(milliseconds: (e['StartTicks'] as num) ~/ 10000),
                Duration(milliseconds: (e['EndTicks'] as num) ~/ 10000),
              ))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Does the server answer? Quick, and never throws.
  Future<bool> reachable() async {
    try {
      final r = await http.get(Uri.parse('$server/System/Info/Public')).timeout(const Duration(seconds: 5));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<String?> serverVersion() async {
    try {
      final j = await _get('/System/Info/Public');
      return j['Version'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Fills [isAdmin] for the signed-in user.
  Future<void> refreshUser() async {
    try {
      final j = await _get('/Users/$userId');
      isAdmin = ((j['Policy'] as Map?)?['IsAdministrator']) == true;
    } catch (_) {}
  }

  /// The Seerr address the admin saved on this server.
  /// Returns '' when none is set, and null when the server could not be reached.
  Future<String?> serverSeerrUrl() async {
    try {
      final r = await http.get(Uri.parse('$server/Branding/Configuration'));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final css = '${(j is Map ? j['CustomCss'] : null) ?? ''}';
      return _seerrMarker.firstMatch(css)?.group(1) ?? '';
    } catch (_) {
      return null;
    }
  }

  /// Admin only. Saves (or removes, with null) the Seerr address on the Jellyfin server.
  Future<void> setServerSeerrUrl(String? url) async {
    final cfg = Map<String, dynamic>.from(await _get('/System/Configuration/branding') as Map);
    var css = '${cfg['CustomCss'] ?? ''}'.replaceAll(_seerrMarker, '').trimRight();
    if (url != null && url.isNotEmpty) css = '$css\n/* prism:seerr=$url */\n';
    cfg['CustomCss'] = css;
    final r = await http.post(
      Uri.parse('$server/System/Configuration/branding'),
      headers: _h,
      body: jsonEncode(cfg),
    );
    if (r.statusCode >= 300) {
      throw Exception('Could not save on the server (HTTP ${r.statusCode}). Only administrators can do this.');
    }
  }

  // ---------------------------------------------------------------- lists

  Future<List<Item>> byIds(List<String> ids, {String? keep}) async => ids.isEmpty
      ? []
      : inOrder(
          ids,
          _items(await _get('/Users/$userId/Items', {
            'Ids': ids.join(','),
            'Fields': 'Overview',
          }, keep)));

  static List<Item> inOrder(List<String> ids, List<Item> list) {
    final map = {for (final i in list) i.id.replaceAll('-', ''): i};
    return [
      for (final id in ids)
        if (map[id.replaceAll('-', '')] != null) map[id.replaceAll('-', '')]!,
    ];
  }

  /// The TBD Exclusive Style plugin's own banner: its titles in its order (custom or shuffled,
  /// filtered for this user) plus its settings. Null when the server has no such plugin.
  Future<Map<String, dynamic>?> tbdExclusive() async {
    try {
      final j = await _get('/TbdExclusive/favourites', null, 'heroPlugin');
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  /// Items the signed-in user marked as favourite.
  Future<List<Item>> favorites({int limit = 40}) async => _items(await _get(
      '/Users/$userId/Items', {
        'Recursive': 'true',
        'Filters': 'IsFavorite',
        'IncludeItemTypes': 'Movie,Series',
        'SortBy': 'SortName',
        'Limit': '$limit',
        'Fields': 'Overview',
      }));

  Future<List<Item>> recentlyAdded(int limit, {bool unplayedOnly = false, String? keep}) async =>
      _items(await _get('/Users/$userId/Items', {
        'Recursive': 'true',
        'IncludeItemTypes': 'Movie,Series',
        'SortBy': 'DateCreated',
        'SortOrder': 'Descending',
        'Limit': '$limit',
        'Fields': 'Overview',
        if (unplayedOnly) 'IsPlayed': 'false',
      }, keep));

  Future<List<Item>> randomPicks(int limit, {bool unplayedOnly = false, String? keep}) async =>
      _items(await _get('/Users/$userId/Items', {
        'Recursive': 'true',
        'IncludeItemTypes': 'Movie,Series',
        'SortBy': 'Random',
        'Limit': '$limit',
        'Fields': 'Overview',
        if (unplayedOnly) 'IsPlayed': 'false',
      }, keep));

  /// Collections plus libraries, for the admin banner picker.
  Future<List<Item>> collectionsAndLibraries() async {
    final out = <Item>[];
    try {
      out.addAll(_items(await _get('/Users/$userId/Items', {
        'Recursive': 'true',
        'IncludeItemTypes': 'BoxSet',
        'SortBy': 'SortName',
      })));
    } catch (_) {}
    try {
      out.addAll(await views());
    } catch (_) {}
    return out;
  }

  Future<List<Item>> similar(String id) async =>
      _items(await _get('/Items/$id/Similar', {'userId': userId!, 'limit': '14'}));

  /// Watch history, newest first. `fetched` is how many rows the server sent
  /// (rows never played are dropped from `items`).
  Future<({List<Item> items, int fetched})> history({
    required int start,
    int limit = 40,
    String types = 'Movie,Episode',
  }) async {
    final all = _items(await _get('/Users/$userId/Items', {
      'Recursive': 'true',
      'SortBy': 'DatePlayed',
      'SortOrder': 'Descending',
      'IncludeItemTypes': types,
      'Fields': 'PrimaryImageAspectRatio',
      'EnableImageTypes': 'Primary',
      'ImageTypeLimit': '1',
      'StartIndex': '$start',
      'Limit': '$limit',
    }));
    return (
      items: all.where((i) => i.lastPlayed != null || i.played).toList(),
      fetched: all.length,
    );
  }

  // ---------------------------------------------------------------- user data

  Future<bool> _firstOk(List<Future<http.Response> Function()> attempts) async {
    for (final a in attempts) {
      try {
        final r = await a();
        if (r.statusCode >= 200 && r.statusCode < 300) return true;
      } catch (_) {}
    }
    return false;
  }

  /// Takes an item off Continue Watching by resetting its resume point.
  Future<void> removeFromResume(String id) async {
    final body = jsonEncode({'PlaybackPositionTicks': 0});
    final ok = await _firstOk([
      () => http.post(Uri.parse('$server/UserItems/$id/UserData?userId=$userId'),
          headers: _h, body: body),
      () => http.post(Uri.parse('$server/Users/$userId/Items/$id/UserData'),
          headers: _h, body: body),
    ]);
    if (!ok) throw Exception('The server did not accept the change');
  }

  Future<void> setFavorite(String id, bool fav) async {
    Future<http.Response> call(String path) => fav
        ? http.post(Uri.parse('$server$path'), headers: _h)
        : http.delete(Uri.parse('$server$path'), headers: _h);
    final ok = await _firstOk([
      () => call('/UserFavoriteItems/$id?userId=$userId'),
      () => call('/Users/$userId/FavoriteItems/$id'),
    ]);
    if (!ok) throw Exception('The server did not accept the change');
  }

  Future<void> setPlayed(String id, bool played) async {
    Future<http.Response> call(String path) => played
        ? http.post(Uri.parse('$server$path'), headers: _h)
        : http.delete(Uri.parse('$server$path'), headers: _h);
    final ok = await _firstOk([
      () => call('/UserPlayedItems/$id?userId=$userId'),
      () => call('/Users/$userId/PlayedItems/$id'),
    ]);
    if (!ok) throw Exception('The server did not accept the change');
  }

  // ---------------------------------------------------------------- server-wide JSON settings

  /// Reads the PR1ME settings the admin saved on the server (see [writeServerJson]).
  /// Returns null when the server could not be reached.
  Future<Map<String, Map<String, dynamic>>?> readServerJsons(List<String> keys) async {
    try {
      final r = await http.get(Uri.parse('$server/Branding/Configuration'));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final css = '${(j is Map ? j['CustomCss'] : null) ?? ''}';
      final out = <String, Map<String, dynamic>>{};
      for (final k in keys) {
        final m = RegExp('/\\*\\s*prism:$k=(\\S*?)\\s*\\*/').firstMatch(css);
        if (m == null) continue;
        try {
          final v = jsonDecode(Uri.decodeComponent(m.group(1)!));
          if (v is Map) out[k] = Map<String, dynamic>.from(v);
        } catch (_) {}
      }
      diskCache.keep('config', out);
      return out;
    } catch (_) {
      return null;
    }
  }

  /// Admin only. Saves (or removes, with null) one named setting on the Jellyfin server,
  /// as a comment in its Custom CSS that every PR1ME app can read.
  Future<void> writeServerJson(String key, Map<String, dynamic>? value) async {
    final cfg = Map<String, dynamic>.from(await _get('/System/Configuration/branding') as Map);
    final re = RegExp('/\\*\\s*prism:$key=(\\S*?)\\s*\\*/');
    var css = '${cfg['CustomCss'] ?? ''}'.replaceAll(re, '').trimRight();
    if (value != null) {
      final enc = Uri.encodeComponent(jsonEncode(value)).replaceAll('*', '%2A');
      css = '$css\n/* prism:$key=$enc */\n';
    }
    cfg['CustomCss'] = css;
    final r = await http.post(
      Uri.parse('$server/System/Configuration/branding'),
      headers: _h,
      body: jsonEncode(cfg),
    );
    if (r.statusCode >= 300) {
      throw Exception('Could not save on the server (HTTP ${r.statusCode}). Only administrators can do this.');
    }
  }

  /// This week's board from the server's Weekly Leaderboard plugin. Null when the server
  /// does not have the plugin.
  Future<Map<String, dynamic>?> weeklyLeaderboard() async {
    final r = await http.get(Uri.parse('$server/WeeklyLeaderboard'), headers: _h);
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw Exception('The leaderboard did not load (HTTP ${r.statusCode})');
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
  }

  /// Sets the signed-in user's profile picture. Jellyfin takes the image base64-encoded,
  /// with the picture's own type as Content-Type.
  Future<void> setUserImage(List<int> bytes, String mimeType) async {
    final h = {..._h, 'Content-Type': mimeType};
    final body = base64Encode(bytes);
    final ok = await _firstOk([
      () => http.post(Uri.parse('$server/UserImage?userId=$userId'), headers: h, body: body),
      () => http.post(Uri.parse('$server/Users/$userId/Images/Primary'), headers: h, body: body),
    ]);
    if (!ok) throw Exception('The server did not accept the picture');
  }

  /// Removes the signed-in user's profile picture.
  Future<void> removeUserImage() async {
    final ok = await _firstOk([
      () => http.delete(Uri.parse('$server/UserImage?userId=$userId'), headers: _h),
      () => http.delete(Uri.parse('$server/Users/$userId/Images/Primary'), headers: _h),
    ]);
    if (!ok) throw Exception('The server did not remove the picture');
  }

  // Links carry the token as ApiKey: servers with legacy authorization off (as
  // on Jellyfin 12) ignore the older api_key, and trickplay then answers 401.
  String userImageUrl(String userId, {int h = 120}) =>
      '$server/Users/$userId/Images/Primary?maxHeight=$h&quality=90&ApiKey=$token';

  String personImageUrl(String id) =>
      '$server/Items/$id/Images/Primary?maxHeight=240&quality=90&ApiKey=$token';

  /// The picture the server made for a chapter (only exists if chapter images were extracted).
  String chapterImageUrl(String itemId, int index, String tag) =>
      '$server/Items/$itemId/Images/Chapter/$index?tag=$tag&maxWidth=400&ApiKey=$token';

  String trickplayUrl(String itemId, TrickplayInfo t, int sheet) =>
      '$server/Videos/$itemId/Trickplay/${t.width}/$sheet.jpg?MediaSourceId=${t.mediaSourceId}&ApiKey=$token';

  String imageUrl(String id, {String type = 'Primary', int h = 450}) =>
      '$server/Items/$id/Images/$type?maxHeight=$h&quality=90&ApiKey=$token';

  /// Original file, untouched. This is the "never transcode" path.
  String streamUrl(String id, {String? sourceId}) {
    final s = sourceId ?? id;
    return '$server/Videos/$s/stream?static=true&MediaSourceId=$s&ApiKey=$token';
  }

  /// A text subtitle of a file, converted by the server to SubRip. [index] is the stream index.
  String subtitleUrl(String itemId, String sourceId, int index) =>
      '$server/Videos/$itemId/$sourceId/Subtitles/$index/0/Stream.srt?ApiKey=$token';

  Map<String, dynamic> _pb(String id, int ticks, {bool paused = false}) => {
        'ItemId': id,
        'MediaSourceId': id,
        'PositionTicks': ticks,
        'IsPaused': paused,
        'PlayMethod': 'DirectPlay',
      };

  // ---- cast to other Jellyfin apps (phones, TVs, browsers) signed in to this server

  /// Other apps that can be remote controlled right now.
  Future<List<Map<String, dynamic>>> controllableSessions() async {
    final j = await _get('/Sessions', {'ControllableByUserId': '$userId'});
    return [
      for (final s in (j as List))
        if (s is Map &&
            s['SupportsRemoteControl'] == true &&
            s['DeviceId'] != deviceId)
          Map<String, dynamic>.from(s),
    ];
  }

  Future<void> playOnSession(String sessionId, String itemId, Duration start) => _post(
      '/Sessions/$sessionId/Playing'
      '?playCommand=PlayNow&itemIds=$itemId&startPositionTicks=${start.inMilliseconds * 10000}',
      {});

  /// command: Pause, Unpause, Stop, PlayPause
  Future<void> sessionPlaystate(String sessionId, String command) =>
      _post('/Sessions/$sessionId/Playing/$command', {});

  Future<void> sessionSeek(String sessionId, Duration to) => _post(
      '/Sessions/$sessionId/Playing/Seek?seekPositionTicks=${to.inMilliseconds * 10000}', {});

  Future<void> reportStart(String id, int ticks) =>
      _post('/Sessions/Playing', _pb(id, ticks));
  Future<void> reportProgress(String id, int ticks, bool paused) =>
      _post('/Sessions/Playing/Progress', _pb(id, ticks, paused: paused));
  Future<void> reportStop(String id, int ticks) =>
      _post('/Sessions/Playing/Stopped', _pb(id, ticks));
}

final api = JellyfinApi();
