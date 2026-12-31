import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api/jellyfin_api.dart';
import 'disk_cache.dart';
import 'subtitles/sub_style.dart';

/// Bumped when the server-wide settings were (re)loaded or changed.
final ValueNotifier<int> serverConfigChanged = ValueNotifier<int>(0);

/// What the home banner shows. Set by the admin.
class HeroConfig {
  /// new | random | favourites | collection | continue | off
  final String mode;
  final String heading;
  final int count;
  final int autoplay; // seconds, 0 = off
  final bool showPlayed;
  final double height; // banner height in pixels
  final List<String> ids; // favourites snapshot, in order
  final String? collectionId, collectionName;

  const HeroConfig({
    this.mode = 'new',
    this.heading = 'Exclusives',
    this.count = 5,
    this.autoplay = 10,
    this.showPlayed = true,
    this.height = 360,
    this.ids = const [],
    this.collectionId,
    this.collectionName,
  });

  HeroConfig copyWith({
    String? mode,
    String? heading,
    int? count,
    int? autoplay,
    bool? showPlayed,
    double? height,
    List<String>? ids,
    String? collectionId,
    String? collectionName,
  }) =>
      HeroConfig(
        mode: mode ?? this.mode,
        heading: heading ?? this.heading,
        count: count ?? this.count,
        autoplay: autoplay ?? this.autoplay,
        showPlayed: showPlayed ?? this.showPlayed,
        height: height ?? this.height,
        ids: ids ?? this.ids,
        collectionId: collectionId ?? this.collectionId,
        collectionName: collectionName ?? this.collectionName,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'heading': heading,
        'count': count,
        'autoplay': autoplay,
        'showPlayed': showPlayed,
        'height': height,
        'ids': ids,
        if (collectionId != null) 'collectionId': collectionId,
        if (collectionName != null) 'collectionName': collectionName,
      };

  factory HeroConfig.fromJson(Map<dynamic, dynamic> j) => HeroConfig(
        mode: '${j['mode'] ?? 'new'}',
        heading: '${j['heading'] ?? 'Exclusives'}',
        count: ((j['count'] as num?) ?? 5).toInt().clamp(1, 12).toInt(),
        autoplay: ((j['autoplay'] as num?) ?? 10).toInt(),
        showPlayed: j['showPlayed'] != false,
        height: ((j['height'] as num?) ?? 360).toDouble().clamp(240.0, 560.0).toDouble(),
        ids: [for (final e in (j['ids'] as List?) ?? const []) '$e'],
        collectionId: j['collectionId'] as String?,
        collectionName: j['collectionName'] as String?,
      );
}

/// Settings the admin set once on the Jellyfin server, shared by every PR1ME app.
class ServerConfig {
  /// Subtitle defaults, one for computers and one for phones; a phone without its own
  /// default uses the computer one.
  SubStyle? subDefault, subDefaultPhone;
  HeroConfig hero = const HeroConfig();

  /// The release people on older versions are told about, picked by the admin (see update.dart).
  String? updateVersion;
  bool loaded = false;
  Future<void>? _loading;

  Future<void> load({bool force = false}) {
    if (force) _loading = null;
    return _loading ??= _load();
  }

  /// A new sign-in may be another server: forget this one's, use what was kept from the last start.
  void reset() {
    _loading = null;
    loaded = false;
    _apply({});
    final j = diskCache.kept('config');
    if (j is! Map) return;
    try {
      _apply({for (final e in j.entries) '${e.key}': Map<String, dynamic>.from(e.value as Map)});
      loaded = true;
    } catch (_) {}
  }

  Future<void> _load() async {
    final r = await api.readServerJsons(['subs', 'subsPhone', 'hero', 'update']);
    if (r == null) {
      _loading = null; // try again next time
      return;
    }
    _apply(r);
    loaded = true;
    serverConfigChanged.value++;
  }

  void _apply(Map<String, Map<String, dynamic>> r) {
    subDefault = r['subs'] != null ? SubStyle.fromJson(r['subs']!) : null;
    subDefaultPhone = r['subsPhone'] != null ? SubStyle.fromJson(r['subsPhone']!) : null;
    hero = r['hero'] != null ? HeroConfig.fromJson(r['hero']!) : const HeroConfig();
    updateVersion = r['update']?['version'] as String?;
  }

  Future<void> saveUpdate(String? version) async {
    await api.writeServerJson('update', version == null ? null : {'version': version});
    updateVersion = version;
    serverConfigChanged.value++;
  }

  Future<void> saveHero(HeroConfig? c) async {
    await api.writeServerJson('hero', c?.toJson());
    hero = c ?? const HeroConfig();
    loaded = true;
    serverConfigChanged.value++;
  }

  /// The default for this device: the phone one on Android and iOS.
  SubStyle? get subDefaultHere => isPhone ? (subDefaultPhone ?? subDefault) : subDefault;

  SubStyle? subDefaultFor({required bool phone}) => phone ? subDefaultPhone : subDefault;

  Future<void> saveSubDefault(SubStyle? s, {bool phone = false}) async {
    await api.writeServerJson(phone ? 'subsPhone' : 'subs', s?.toJson());
    if (phone) {
      subDefaultPhone = s;
    } else {
      subDefault = s;
    }
    serverConfigChanged.value++;
  }
}

final ServerConfig serverConfig = ServerConfig();

/// Phones get the phone subtitle default.
final bool isPhone = Platform.isAndroid || Platform.isIOS;
