import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'api/jellyfin_api.dart';

/// Every request in the app goes through one of these, kept for the whole run: `main` hands it to
/// package:http, whose plain `http.get` would otherwise open and close a connection (and a TLS
/// handshake) for each call.
class AppClient extends http.BaseClient {
  AppClient([http.Client? inner])
      : _api = inner ?? _open(),
        _pictures = inner ?? _open();

  // pictures queue on their own connections, so a page's data never waits behind forty posters
  final http.Client _api, _pictures;

  static http.Client _open() => IOClient(HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 60)
    ..maxConnectionsPerHost = 6);

  @override
  void close() {} // package:http closes its client after each call; this one stays open

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    final picture = request.url.path.contains('/Images/');
    Future<http.StreamedResponse> go(Uri url, String method) {
      final r = http.Request(method, url)
        ..followRedirects = false
        ..headers.addAll(request.headers);
      if (method == request.method) r.bodyBytes = body;
      // never hand the sign-in to another site
      if (url.host != request.url.host) {
        r.headers.removeWhere((k, _) =>
            const {'authorization', 'x-emby-authorization', 'cookie'}.contains(k.toLowerCase()));
      }
      return picture
          ? _pictures.send(r).timeout(const Duration(seconds: 60)) // includes its wait in the queue
          : _api.send(r).timeout(const Duration(seconds: 20));
    }

    var url = request.url, method = request.method;
    http.StreamedResponse res;
    try {
      res = await go(url, method);
    } on http.ClientException {
      // a kept connection the server had already closed: once more on a new one
      if (method != 'GET') rethrow;
      res = await go(url, method);
    }
    for (var i = 0; i < 5; i++) {
      final to = res.headers['location'];
      if (!const {301, 302, 303, 307, 308}.contains(res.statusCode) || to == null) break;
      await res.stream.drain<void>();
      final next = url.resolve(to);
      if (next.scheme == 'http' && url.scheme == 'https') throw http.ClientException('Unsafe redirect', next);
      final upgrade = next.scheme == 'https' && url.scheme == 'http' && next.host == url.host;
      // The same address on https keeps the method and body, or a sign-in would arrive empty.
      if (!upgrade && res.statusCode <= 303 && method != 'HEAD') method = 'GET';
      if (upgrade) api.movedToHttps(url, next);
      url = next;
      res = await go(url, method);
    }
    return res;
  }
}
