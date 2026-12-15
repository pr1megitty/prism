import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../api/jellyfin_api.dart';

/// One remembered audio or subtitle choice. It describes the track (language, title, codec...)
/// instead of only its number, so it can also be matched in the NEXT episode, where the same
/// language may sit at a different position.
class TrackPick {
  final bool off; // subtitles only: "Off" was chosen
  final int ord; // position among the file's tracks of that kind (0 based)
  final String lang, title, codec;
  final int channels;
  final bool forced, sdh;

  const TrackPick({
    this.off = false,
    this.ord = 0,
    this.lang = '',
    this.title = '',
    this.codec = '',
    this.channels = 0,
    this.forced = false,
    this.sdh = false,
  });

  static const TrackPick subtitlesOff = TrackPick(off: true);

  factory TrackPick.fromStream(StreamInfo s, int ord) {
    final t = (s.title ?? '').toLowerCase();
    return TrackPick(
      ord: ord,
      lang: _normLang(s.language),
      title: s.title ?? '',
      codec: (s.codec ?? '').toLowerCase(),
      channels: s.channels ?? 0,
      forced: s.isForced || t.contains('forced'),
      sdh: t.contains('sdh') || t.contains('hearing') || t.contains('cc'),
    );
  }

  /// Used when the server gave no stream details: build it from what the player knows.
  factory TrackPick.fromPlayer(int ord, String? lang, String? title) {
    final t = (title ?? '').toLowerCase();
    return TrackPick(
      ord: ord,
      lang: _normLang(lang),
      title: title ?? '',
      forced: t.contains('forced'),
      sdh: t.contains('sdh') || t.contains('hearing'),
    );
  }

  Map<String, dynamic> toJson() => {
        if (off) 'off': true,
        'o': ord,
        'l': lang,
        't': title,
        'c': codec,
        'ch': channels,
        if (forced) 'f': true,
        if (sdh) 'h': true,
      };

  factory TrackPick.fromJson(Map<dynamic, dynamic> j) => TrackPick(
        off: j['off'] == true,
        ord: (j['o'] as num?)?.toInt() ?? 0,
        lang: '${j['l'] ?? ''}',
        title: '${j['t'] ?? ''}',
        codec: '${j['c'] ?? ''}',
        channels: (j['ch'] as num?)?.toInt() ?? 0,
        forced: j['f'] == true,
        sdh: j['h'] == true,
      );
}

/// Different spellings of the same language (fre / fra, ger / deu ...) count as equal.
String _normLang(String? l) {
  final c = (l ?? '').toLowerCase().trim();
  if (c.isEmpty || c == 'und' || c == 'auto') return '';
  const alias = {
    'fre': 'fra', 'ger': 'deu', 'chi': 'zho', 'dut': 'nld', 'gre': 'ell', 'cze': 'ces',
    'per': 'fas', 'rum': 'ron', 'may': 'msa', 'en': 'eng', 'hi': 'hin', 'bn': 'ben',
    'ta': 'tam', 'te': 'tel', 'ja': 'jpn', 'ko': 'kor', 'es': 'spa', 'fr': 'fra',
    'de': 'deu', 'it': 'ita', 'pt': 'por', 'ru': 'rus', 'zh': 'zho', 'ar': 'ara',
    'tr': 'tur', 'ur': 'urd',
  };
  return alias[c] ?? c;
}

/// Remembers, per file and per series, which audio and subtitle the person picked last.
///
/// - A movie (or any single file) opens again with the audio and subtitle used last time.
/// - An episode takes the choice from the last episode of that series that was changed,
///   so a whole season keeps the same language without touching the menu again.
class TrackMemory {
  static const String _key = 'trackMemory.v1';
  static const int _maxEntries = 400;

  // key -> {'a': TrackPick json, 's': TrackPick json}. Insertion order = oldest first.
  final Map<String, Map<String, dynamic>> _data = {};
  SharedPreferences? _p;

  Future<void> load() async {
    if (_p != null) return; // already loaded
    try {
      _p = await SharedPreferences.getInstance();
      final raw = _p!.getString(_key);
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is Map) {
        for (final e in m.entries) {
          final v = e.value;
          if (v is Map) _data['${e.key}'] = Map<String, dynamic>.from(v);
        }
      }
    } catch (_) {}
  }

  String _itemKey(String id) => 'i:$id';
  String _seriesKey(String id) => 's:$id';

  TrackPick? _get(String key, String field) {
    final v = _data[key]?[field];
    return v is Map ? TrackPick.fromJson(v) : null;
  }

  /// What to apply when [it] opens. Episodes follow their series, other files their own memory.
  TrackPick? audioFor(Item it) => _lookup(it, 'a');
  TrackPick? subtitleFor(Item it) => _lookup(it, 's');

  TrackPick? _lookup(Item it, String field) {
    final sid = it.seriesId;
    if (it.type == 'Episode' && sid != null && sid.isNotEmpty) {
      final s = _get(_seriesKey(sid), field);
      if (s != null) return s;
    }
    return _get(_itemKey(it.id), field);
  }

  void rememberAudio(Item it, TrackPick p) => _remember(it, 'a', p);
  void rememberSubtitle(Item it, TrackPick p) => _remember(it, 's', p);

  void _remember(Item it, String field, TrackPick p) {
    _put(_itemKey(it.id), field, p);
    final sid = it.seriesId;
    if (it.type == 'Episode' && sid != null && sid.isNotEmpty) {
      _put(_seriesKey(sid), field, p);
    }
    _save();
  }

  void _put(String key, String field, TrackPick p) {
    final cur = _data.remove(key) ?? <String, dynamic>{};
    cur[field] = p.toJson();
    _data[key] = cur; // goes to the end = most recent
    while (_data.length > _maxEntries) {
      _data.remove(_data.keys.first);
    }
  }

  Future<void> _save() async {
    try {
      await _p?.setString(_key, jsonEncode(_data));
    } catch (_) {}
  }

  /// Finds the track in [candidates] (this file's tracks, in order) that best matches [want].
  /// Returns its position, or null when nothing fits well enough to be worth switching to.
  static int? match(TrackPick want, List<TrackPick> candidates, {required bool sameFile}) {
    if (want.off || candidates.isEmpty) return null;
    int? best;
    var bestScore = 0;
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      var score = 0;
      if (want.lang.isNotEmpty) {
        if (c.lang != want.lang) continue; // never swap to another language
        score += 100;
      }
      if (sameFile && c.ord == want.ord) score += 40;
      if (sameFile && c.title == want.title && want.title.isNotEmpty) score += 20;
      if (!sameFile && c.title.toLowerCase() == want.title.toLowerCase() && want.title.isNotEmpty) {
        score += 20;
      }
      if (c.sdh == want.sdh) {
        score += 12;
      } else {
        score -= 12;
      }
      if (c.forced == want.forced) {
        score += 12;
      } else {
        score -= 12;
      }
      if (c.codec == want.codec && want.codec.isNotEmpty) score += 6;
      if (c.channels == want.channels && want.channels > 0) score += 6;
      if (c.ord == want.ord) score += 2;
      if (score > bestScore) {
        bestScore = score;
        best = i;
      }
    }
    // A language-less memory can only be trusted for the very same file and position.
    if (want.lang.isEmpty && !(sameFile && best != null && candidates[best].ord == want.ord)) {
      return null;
    }
    return best;
  }
}

final TrackMemory trackMemory = TrackMemory();
