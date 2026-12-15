import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../api/jellyfin_api.dart';

enum CastKind { dlna, jellyfin }

/// A place the video can be sent to.
class CastDevice {
  final CastKind kind;
  final String id, name;
  final String? controlUrl; // DLNA: AVTransport control address
  final String? sessionId; // Jellyfin: the other app's session
  final String? subtitle; // e.g. "Jellyfin Android TV"

  const CastDevice({
    required this.kind,
    required this.id,
    required this.name,
    this.controlUrl,
    this.sessionId,
    this.subtitle,
  });
}

class CastStatus {
  final Duration position, duration;
  final String state; // playing | paused | stopped | loading
  const CastStatus(this.position, this.duration, this.state);
}

// ---------------------------------------------------------------- pure helpers (unit tested)

String xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String xmlUnescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

/// The LOCATION header of an SSDP answer, or null.
String? parseSsdpLocation(String response) {
  for (final line in const LineSplitter().convert(response)) {
    final i = line.indexOf(':');
    if (i > 0 && line.substring(0, i).trim().toLowerCase() == 'location') {
      final v = line.substring(i + 1).trim();
      return v.isEmpty ? null : v;
    }
  }
  return null;
}

String? _tag(String xml, String name) {
  final m = RegExp('<$name[^>]*>([\\s\\S]*?)</$name>', caseSensitive: false).firstMatch(xml);
  return m == null ? null : xmlUnescape(m.group(1)!.trim());
}

/// Reads a UPnP device description. Returns null when it is not a player we can control.
({String name, String controlUrl, String? model})? parseDeviceDescription(
    String xml, String location) {
  // Only things that can play video or audio sent to them.
  if (!xml.toLowerCase().contains('urn:schemas-upnp-org:service:avtransport')) return null;
  final name = _tag(xml, 'friendlyName') ?? 'Media renderer';
  final model = _tag(xml, 'modelName');

  String? control;
  for (final m in RegExp('<service>([\\s\\S]*?)</service>', caseSensitive: false).allMatches(xml)) {
    final block = m.group(1)!;
    if (block.toLowerCase().contains('service:avtransport')) {
      control = _tag(block, 'controlURL');
      break;
    }
  }
  if (control == null || control.isEmpty) return null;

  final base = Uri.parse(location);
  final urlBase = _tag(xml, 'URLBase');
  final root = (urlBase != null && urlBase.isNotEmpty) ? Uri.parse(urlBase) : base;
  final resolved = control.startsWith('http') ? control : root.resolve(control).toString();
  return (name: name, controlUrl: resolved, model: model);
}

String dlnaTime(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

Duration parseDlnaTime(String? t) {
  if (t == null) return Duration.zero;
  final m = RegExp(r'^(\d+):(\d{1,2}):(\d{1,2})').firstMatch(t.trim());
  if (m == null) return Duration.zero;
  return Duration(
      hours: int.parse(m.group(1)!),
      minutes: int.parse(m.group(2)!),
      seconds: int.parse(m.group(3)!));
}

String soapEnvelope(String action, Map<String, String> args) {
  final body = args.entries.map((e) => '<${e.key}>${e.value}</${e.key}>').join();
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:$action xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">'
      '$body</u:$action></s:Body></s:Envelope>';
}

String didlMetadata(String title, String url, String mime) {
  final t = xmlEscape(title);
  final u = xmlEscape(url);
  return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
      '<item id="0" parentID="-1" restricted="1"><dc:title>$t</dc:title>'
      '<upnp:class>object.item.videoItem</upnp:class>'
      '<res protocolInfo="http-get:*:$mime:DLNA.ORG_OP=01;DLNA.ORG_CI=0;'
      'DLNA.ORG_FLAGS=01700000000000000000000000000000">$u</res></item></DIDL-Lite>';
}

String mimeFor(String? container) {
  switch ((container ?? '').toLowerCase()) {
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'avi':
      return 'video/x-msvideo';
    case 'ts':
      return 'video/mpeg';
    case 'webm':
      return 'video/webm';
    default:
      return 'video/x-matroska';
  }
}

// ---------------------------------------------------------------- the service

class CastService {
  static const _ssdpAddr = '239.255.255.250';

  /// Looks for TVs and speakers on the same network that accept video sent to them.
  Future<List<CastDevice>> discoverDlna({Duration wait = const Duration(seconds: 4)}) async {
    final locations = <String>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final sub = sock.listen((e) {
        if (e == RawSocketEvent.read) {
          final d = sock!.receive();
          if (d == null) return;
          final loc = parseSsdpLocation(utf8.decode(d.data, allowMalformed: true));
          if (loc != null) locations.add(loc);
        }
      });
      const targets = [
        'urn:schemas-upnp-org:device:MediaRenderer:1',
        'urn:schemas-upnp-org:service:AVTransport:1',
      ];
      for (var round = 0; round < 2; round++) {
        for (final st in targets) {
          final msg = 'M-SEARCH * HTTP/1.1\r\n'
              'HOST: $_ssdpAddr:1900\r\n'
              'MAN: "ssdp:discover"\r\n'
              'MX: 2\r\n'
              'ST: $st\r\n\r\n';
          sock.send(utf8.encode(msg), InternetAddress(_ssdpAddr), 1900);
        }
        await Future<void>.delayed(wait ~/ 2);
      }
      await sub.cancel();
    } catch (_) {
      // no network or multicast blocked: just report what we have
    } finally {
      sock?.close();
    }

    final found = <String, CastDevice>{};
    await Future.wait(locations.map((loc) async {
      try {
        final c = HttpClient()..connectionTimeout = const Duration(seconds: 3);
        final req = await c.getUrl(Uri.parse(loc)).timeout(const Duration(seconds: 3));
        final res = await req.close().timeout(const Duration(seconds: 4));
        final xml = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 4));
        c.close();
        final d = parseDeviceDescription(xml, loc);
        if (d == null) return;
        found[d.controlUrl] = CastDevice(
          kind: CastKind.dlna,
          id: d.controlUrl,
          name: d.name,
          controlUrl: d.controlUrl,
          subtitle: d.model,
        );
      } catch (_) {}
    }));
    final list = found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  /// Other Jellyfin apps (TV, phone, browser) that are open right now.
  Future<List<CastDevice>> jellyfinDevices() async {
    try {
      final sessions = await api.controllableSessions();
      return [
        for (final s in sessions)
          CastDevice(
            kind: CastKind.jellyfin,
            id: '${s['Id']}',
            sessionId: '${s['Id']}',
            name: '${s['DeviceName'] ?? 'Jellyfin device'}',
            subtitle: '${s['Client'] ?? 'Jellyfin'}',
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ---- DLNA control

  Future<String> _soap(String controlUrl, String action, Map<String, String> args) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await c.postUrl(Uri.parse(controlUrl));
      req.headers.set('Content-Type', 'text/xml; charset="utf-8"');
      req.headers.set('SOAPAction', '"urn:schemas-upnp-org:service:AVTransport:1#$action"');
      req.add(utf8.encode(soapEnvelope(action, args)));
      final res = await req.close().timeout(const Duration(seconds: 8));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 300) {
        throw Exception('${_tag(text, 'errorDescription') ?? 'The device refused (${res.statusCode})'}');
      }
      return text;
    } finally {
      c.close();
    }
  }

  /// Sends the video to a TV. The TV downloads [url] itself, so it must be reachable from it.
  Future<void> castDlna(
    CastDevice d, {
    required String url,
    required String title,
    required Duration start,
    String mime = 'video/x-matroska',
  }) async {
    final cu = d.controlUrl!;
    try {
      await _soap(cu, 'Stop', {'InstanceID': '0'});
    } catch (_) {}
    await _soap(cu, 'SetAVTransportURI', {
      'InstanceID': '0',
      'CurrentURI': xmlEscape(url),
      'CurrentURIMetaData': xmlEscape(didlMetadata(title, url, mime)),
    });
    await _soap(cu, 'Play', {'InstanceID': '0', 'Speed': '1'});
    if (start > const Duration(seconds: 5)) {
      // Most TVs only accept a seek once playback has really begun.
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        try {
          await _soap(cu, 'Seek',
              {'InstanceID': '0', 'Unit': 'REL_TIME', 'Target': dlnaTime(start)});
          break;
        } catch (_) {}
      }
    }
  }

  Future<void> dlnaPlay(CastDevice d) =>
      _soap(d.controlUrl!, 'Play', {'InstanceID': '0', 'Speed': '1'});
  Future<void> dlnaPause(CastDevice d) => _soap(d.controlUrl!, 'Pause', {'InstanceID': '0'});
  Future<void> dlnaStop(CastDevice d) => _soap(d.controlUrl!, 'Stop', {'InstanceID': '0'});
  Future<void> dlnaSeek(CastDevice d, Duration to) => _soap(
      d.controlUrl!, 'Seek', {'InstanceID': '0', 'Unit': 'REL_TIME', 'Target': dlnaTime(to)});

  Future<CastStatus?> dlnaStatus(CastDevice d) async {
    try {
      final pos = await _soap(d.controlUrl!, 'GetPositionInfo', {'InstanceID': '0'});
      final tr = await _soap(d.controlUrl!, 'GetTransportInfo', {'InstanceID': '0'});
      final st = (_tag(tr, 'CurrentTransportState') ?? '').toUpperCase();
      return CastStatus(
        parseDlnaTime(_tag(pos, 'RelTime')),
        parseDlnaTime(_tag(pos, 'TrackDuration')),
        st == 'PLAYING'
            ? 'playing'
            : st.startsWith('PAUSED')
                ? 'paused'
                : st == 'TRANSITIONING'
                    ? 'loading'
                    : 'stopped',
      );
    } catch (_) {
      return null;
    }
  }

  // ---- Jellyfin control

  /// Where the other Jellyfin app is right now (position, paused or not).
  Future<CastStatus?> jellyfinStatus(String sessionId) async {
    try {
      for (final s in await api.controllableSessions()) {
        if ('${s['Id']}' != sessionId) continue;
        final ps = (s['PlayState'] as Map?) ?? const {};
        final np = (s['NowPlayingItem'] as Map?) ?? const {};
        if (np.isEmpty) return const CastStatus(Duration.zero, Duration.zero, 'stopped');
        return CastStatus(
          Duration(milliseconds: ((ps['PositionTicks'] as num?) ?? 0) ~/ 10000),
          Duration(milliseconds: ((np['RunTimeTicks'] as num?) ?? 0) ~/ 10000),
          ps['IsPaused'] == true ? 'paused' : 'playing',
        );
      }
    } catch (_) {}
    return null;
  }

  Future<void> castJellyfin(CastDevice d, String itemId, Duration start) =>
      api.playOnSession(d.sessionId!, itemId, start);
}

final CastService castService = CastService();
