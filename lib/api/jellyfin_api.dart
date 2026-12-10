import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class Item {
  final String id, name, type;
  final String? overview, seriesName, collectionType;
  final int? year, runtimeTicks, positionTicks, episodeNo, seasonNo;
  final bool hasPrimary, hasBackdrop, played;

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
  });

  factory Item.fromJson(Map<String, dynamic> j) {
    final tags = (j['ImageTags'] as Map?) ?? {};
    final ud = (j['UserData'] as Map?) ?? {};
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
    );
  }

  bool get isPlayable =>
      type == 'Movie' || type == 'Episode' || type == 'Video' || type == 'MusicVideo';

  bool get isWide =>
      type == 'Episode' || type == 'CollectionFolder' || type == 'UserView';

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

/// A plugin installed on the Jellyfin server (listing needs an admin account).
class PluginInfo {
  final String name, version, status;
  PluginInfo(this.name, this.version, this.status);
}

class JellyfinApi {
  String server = '';
  String? token, userId, userName;
  String deviceId = '';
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
  }

  String _genId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  String get _authValue =>
      'MediaBrowser Client="Prism", Device="${Platform.operatingSystem}", '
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
    if (!s.contains('://')) s = 'http://$s';
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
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
    server = s;
    token = j['AccessToken'];
    userId = j['User']['Id'];
    userName = j['User']['Name'];
    await _p.setString('server', server);
    await _p.setString('token', token!);
    await _p.setString('userId', userId!);
    await _p.setString('userName', userName ?? '');
  }

  Future<void> logout() async {
    token = null;
    await _p.remove('token');
  }

  Future<dynamic> _get(String path, [Map<String, String>? q]) async {
    final r = await http.get(
      Uri.parse('$server$path').replace(queryParameters: q),
      headers: _h,
    );
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode} on $path');
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<void> _post(String path, Map<String, dynamic> body) async {
    try {
      await http.post(Uri.parse('$server$path'), headers: _h, body: jsonEncode(body));
    } catch (_) {}
  }

  List<Item> _items(dynamic j) =>
      ((j is Map ? j['Items'] : j) as List).map((e) => Item.fromJson(e)).toList();

  Future<List<Item>> views() async => _items(await _get('/Users/$userId/Views'));

  Future<List<Item>> resume() async => _items(await _get(
      '/Users/$userId/Items/Resume',
      {'Limit': '12', 'MediaTypes': 'Video', 'Fields': 'Overview'}));

  Future<List<Item>> latest(String parentId) async => _items(await _get(
      '/Users/$userId/Items/Latest',
      {'ParentId': parentId, 'Limit': '16', 'Fields': 'Overview'}));

  Future<List<Item>> children(String parentId) async => _items(await _get(
      '/Users/$userId/Items', {
        'ParentId': parentId,
        'SortBy': 'ParentIndexNumber,IndexNumber,SortName',
        'SortOrder': 'Ascending',
        'Limit': '500',
        'Fields': 'Overview',
      }));

  Future<Item> item(String id) async =>
      Item.fromJson(await _get('/Users/$userId/Items/$id'));

  Future<List<Item>> search(String q) async => _items(await _get(
      '/Users/$userId/Items', {
        'SearchTerm': q,
        'Recursive': 'true',
        'IncludeItemTypes': 'Movie,Series,BoxSet',
        'Limit': '60',
        'Fields': 'Overview',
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

  Future<String?> serverVersion() async {
    try {
      final j = await _get('/System/Info/Public');
      return j['Version'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<List<PluginInfo>> plugins() async {
    final j = await _get('/Plugins') as List;
    return j
        .map((e) => PluginInfo('${e['Name']}', '${e['Version']}', '${e['Status'] ?? ''}'))
        .toList();
  }

  String imageUrl(String id, {String type = 'Primary', int h = 450}) =>
      '$server/Items/$id/Images/$type?maxHeight=$h&quality=90&api_key=$token';

  /// Original file, untouched. This is the "never transcode" path.
  String streamUrl(String id) =>
      '$server/Videos/$id/stream?static=true&MediaSourceId=$id&api_key=$token';

  Map<String, dynamic> _pb(String id, int ticks, {bool paused = false}) => {
        'ItemId': id,
        'MediaSourceId': id,
        'PositionTicks': ticks,
        'IsPaused': paused,
        'PlayMethod': 'DirectPlay',
      };

  Future<void> reportStart(String id, int ticks) =>
      _post('/Sessions/Playing', _pb(id, ticks));
  Future<void> reportProgress(String id, int ticks, bool paused) =>
      _post('/Sessions/Playing/Progress', _pb(id, ticks, paused: paused));
  Future<void> reportStop(String id, int ticks) =>
      _post('/Sessions/Playing/Stopped', _pb(id, ticks));
}

final api = JellyfinApi();
