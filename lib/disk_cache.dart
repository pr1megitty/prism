import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'theme.dart';

/// What Home showed last time (server answers) and pictures already downloaded, so the app opens
/// with content on screen and only then checks the server. Lives in the system's cache folder:
/// losing it costs a download, nothing else.
class DiskCache {
  Directory? root; // set by main; without it (tests) nothing touches the disk
  Directory? _dir;
  Map<String, dynamic> _kept = {};
  Timer? _write;
  static const _maxBytes = 200 << 20;

  File get _file => File('${_dir!.path}/home.json');

  /// [who] is the server and user, so one account never sees another's Home.
  void open(String who) {
    _kept = {'who': who};
    final r = root;
    if (r == null) return;
    try {
      final d = _dir = Directory('${r.path}/pr1me_cache')
        ..createSync(recursive: true);
      Directory('${d.path}/img').createSync();
      final j = _file.existsSync() ? jsonDecode(_file.readAsStringSync()) : null;
      if (j is Map<String, dynamic> && j['who'] == who) _kept = j;
    } catch (_) {} // unreadable or no folder: start empty
  }

  dynamic kept(String key) => _kept[key];

  void keep(String key, dynamic json) {
    _kept[key] = json;
    if (_dir == null) return;
    _write?.cancel();
    _write = Timer(const Duration(seconds: 1), () async {
      try {
        final tmp = File('${_file.path}.tmp');
        await tmp.writeAsString(jsonEncode(_kept));
        await tmp.rename(_file.path);
      } catch (_) {}
    });
  }

  /// Signing out: nothing of this account stays behind.
  Future<void> clear() async {
    _write?.cancel();
    _kept = {};
    PaintingBinding.instance.imageCache.clear();
    try {
      await _dir?.delete(recursive: true);
    } catch (_) {}
    _dir = null;
  }

  // ---------------------------------------------------------------- pictures

  /// The address without the sign-in token (which changes) or the "picture changed" counter.
  static String imageKey(String url) => url.replaceAll(RegExp(r'[?&](ApiKey|v)=[^&]*'), '');

  File? _image(String url) {
    final d = _dir;
    if (d == null) return null;
    // two FNV-1a hashes, 128 bits: String.hashCode is not the same in every run
    String fnv(int h) {
      for (final c in utf8.encode(imageKey(url))) {
        h = (h ^ c) * 0x100000001b3;
      }
      return h.toUnsigned(64).toRadixString(16);
    }

    final user = url.contains('/Users/') ? 'user' : ''; // see [forgetAvatars]
    return File('${d.path}/img/$user${fnv(0xcbf29ce484222325)}${fnv(0x84222325cbf29ce4)}');
  }

  Future<Uint8List> image(String url) async {
    final f = _image(url);
    if (f != null) {
      try {
        final bytes = await f.readAsBytes();
        if (bytes.isNotEmpty) {
          // shown at once; a day-old copy is replaced for next time
          if (DateTime.now().difference(await f.lastModified()) > const Duration(days: 1)) {
            _download(url, f).ignore();
          }
          return bytes;
        }
      } catch (_) {}
    }
    for (var n = 1;; n++) {
      try {
        return await _download(url, f);
      } catch (e) {
        // a bad moment on the network must not leave a card empty for good; "no such picture" may
        if (n == 3 || (e is NetworkImageLoadException && e.statusCode < 500)) rethrow;
        await Future.delayed(Duration(seconds: 2 * n));
      }
    }
  }

  Future<Uint8List> _download(String url, File? f) async {
    final r = await http.get(Uri.parse(url));
    if (r.statusCode != 200 || r.bodyBytes.isEmpty) {
      throw NetworkImageLoadException(statusCode: r.statusCode, uri: Uri.parse(imageKey(url)));
    }
    if (f != null) {
      try {
        final tmp = File('${f.path}.${identityHashCode(r)}');
        await tmp.writeAsBytes(r.bodyBytes);
        await tmp.rename(f.path);
      } catch (_) {}
    }
    return r.bodyBytes;
  }

  /// The profile picture was changed here; it is stored once per size it was shown at.
  void forgetAvatars() {
    try {
      for (final f in Directory('${_dir!.path}/img').listSync()) {
        if (f.uri.pathSegments.last.startsWith('user')) f.deleteSync();
      }
    } catch (_) {}
  }

  void forgetImage(String url) {
    try {
      _image(url)?.deleteSync();
    } catch (_) {}
  }

  /// Keeps the picture folder under 200 MB, oldest out first.
  Future<void> prune() async {
    final d = _dir;
    if (d == null) return;
    try {
      final all = <(File, FileStat)>[
        await for (final e in Directory('${d.path}/img').list())
          if (e is File) (e, await e.stat()),
      ]..sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      var sum = 0;
      for (final (f, s) in all) {
        sum += s.size;
        if (sum > _maxBytes) await f.delete();
      }
    } catch (_) {}
  }
}

final diskCache = DiskCache();

/// A server picture that is kept on disk. See [DiskCache.image].
@immutable
class ServerImage extends ImageProvider<ServerImage> {
  const ServerImage(this.url);
  final String url;

  @override
  Future<ServerImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(ServerImage key, ImageDecoderCallback decode) {
    Future<ui.Codec> load() async {
      try {
        return await decode(await ui.ImmutableBuffer.fromUint8List(await diskCache.image(url)));
      } catch (_) {
        // a failure must not stick: the next time this picture is shown, try again
        scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
        diskCache.forgetImage(url);
        rethrow;
      }
    }

    return MultiFrameImageStreamCompleter(codec: load(), scale: 1, debugLabel: DiskCache.imageKey(url));
  }

  @override
  bool operator ==(Object other) => other is ServerImage && other.url == url;
  @override
  int get hashCode => url.hashCode;
}

/// Image.network for the server's pictures: from disk when it can, fading in when it can't be instant.
Widget serverImage(
  String url, {
  BoxFit? fit,
  Alignment alignment = Alignment.center,
  double? width,
  double? height,
  int? cacheWidth,
  int? cacheHeight,
  ImageErrorWidgetBuilder? errorBuilder,
}) =>
    Image(
      image: ResizeImage.resizeIfNeeded(cacheWidth, cacheHeight, ServerImage(url)),
      fit: fit,
      alignment: alignment,
      width: width,
      height: height,
      gaplessPlayback: true,
      errorBuilder: errorBuilder,
      frameBuilder: (context, child, frame, sync) => sync
          ? child
          : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: Motion.standard, child: child),
    );
