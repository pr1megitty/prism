import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'screens/settings_screen.dart' show appVersion;
import 'server_config.dart';
import 'theme.dart';
import 'widgets/media_widgets.dart';

const _repo = 'pr1megitty/prism';

final _plain = RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$');

/// Whether [a] is a later version than [b]. Anything that isn't a plain 1.2.3 never is.
bool isNewer(String a, String b) {
  if (!_plain.hasMatch(a) || !_plain.hasMatch(b)) return false;
  final x = a.split('.').map(int.parse).toList(), y = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i] > y[i];
  }
  return false;
}

String updateFileName(String version, {required bool android}) =>
    android ? 'PR1ME-v$version-android.apk' : 'PR1ME-Setup-$version.exe';

/// Always this repository: the server only says which version, so it can't point people elsewhere.
String updateFileUrl(String version, {required bool android}) =>
    'https://github.com/$_repo/releases/download/v$version/${updateFileName(version, android: android)}';

/// The version the admin sent out, when this device is on an older one. iPhones update by sideloading.
String? get updateForMe {
  final v = serverConfig.updateVersion;
  return v != null && (Platform.isWindows || Platform.isAndroid) && isNewer(v, appVersion) ? v : null;
}

/// Where the update is kept until it is installed. Android only installs from a folder it can share.
Future<Directory> _updateDir() async {
  final base = Platform.isAndroid
      ? (await const MethodChannel('prism/device').invokeMethod<String>('cacheDir'))!
      : Directory.systemTemp.path;
  return Directory('$base/pr1me_update');
}

/// After an update its file is of no more use.
Future<void> clearUpdates() async {
  try {
    final d = await _updateDir();
    if (await d.exists()) await d.delete(recursive: true);
  } catch (_) {} // Windows: the installer may still be open. Next time
}

/// Downloads the update, or returns the one already here. [progress] gets 0 to 1. Stops when
/// [cancelled] says so.
Future<File> downloadUpdate(
  String version, {
  required void Function(double) progress,
  required bool Function() cancelled,
  Directory? into,
}) async {
  final dir = into ?? await _updateDir();
  final name = updateFileName(version, android: Platform.isAndroid);
  final done = File('${dir.path}/$name');
  if (await done.exists()) return done;
  if (await dir.exists()) await dir.delete(recursive: true); // an older or unfinished one
  await dir.create(recursive: true);
  final part = File('${done.path}.part');
  final client = http.Client();
  final out = part.openWrite();
  try {
    final r = await client.send(http.Request('GET', Uri.parse(updateFileUrl(version, android: Platform.isAndroid))));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    final all = r.contentLength ?? 0;
    var got = 0;
    await for (final chunk in r.stream.timeout(const Duration(seconds: 30))) {
      if (cancelled()) throw Exception('cancelled');
      out.add(chunk);
      got += chunk.length;
      if (all > 0) progress(got / all);
      if (got % (8 << 20) < chunk.length) await out.flush(); // keep it on disk, not in memory
    }
    if (got == 0 || (all > 0 && got != all)) throw Exception('incomplete');
  } finally {
    await out.close();
    client.close();
  }
  return part.rename(done.path); // only a whole file gets the real name
}

/// Hands the file to the system's installer. A test replaces it.
@visibleForTesting
Future<bool> Function(File file) installUpdate = _install;

Future<bool> _install(File f) async {
  if (Platform.isWindows) {
    await Process.start(f.path.replaceAll('/', r'\'), const [], mode: ProcessStartMode.detached);
    exit(0); // the installer replaces our files, then starts PR1ME again
  }
  return await const MethodChannel('prism/device').invokeMethod<bool>('installApk', {'path': f.path}) ?? false;
}

Future<void> showUpdatePopup(BuildContext context, String version) => showDialog<void>(
    context: context, barrierDismissible: false, builder: (_) => UpdatePopup(version));

class UpdatePopup extends StatefulWidget {
  final String version;
  final Directory? into; // tests
  const UpdatePopup(this.version, {super.key, this.into});
  @override
  State<UpdatePopup> createState() => _UpdatePopupState();
}

class _UpdatePopupState extends State<UpdatePopup> {
  double? _progress; // null = not downloading
  bool _ready = false, _failed = false;

  Future<void> _update() async {
    setState(() {
      _progress = 0;
      _failed = false;
    });
    var shown = 0;
    try {
      final f = await downloadUpdate(
        widget.version,
        into: widget.into,
        cancelled: () => !mounted,
        progress: (p) {
          if (!mounted || (p * 100).floor() == shown) return;
          shown = (p * 100).floor();
          setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      if (!await installUpdate(f)) throw Exception('no installer');
      // stays open: whoever leaves the installer can press Install again
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
    if (mounted) setState(() => _progress = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = _progress;
    return AlertDialog(
      scrollable: true,
      title: const Text('Update available'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('PR1ME ${widget.version} is out. You have $appVersion.', style: T.body),
          const SizedBox(height: 8),
          Text(
              Platform.isAndroid
                  ? 'Your phone asks before it installs. If it says PR1ME may not install apps, allow it there.'
                  : 'PR1ME closes, installs the update and opens again.',
              style: T.body),
          if (p != null) ...[
            const SizedBox(height: 20),
            LinearProgressIndicator(value: p),
            const SizedBox(height: 8),
            Text('Downloading ${(p * 100).floor()}%', style: T.caption),
          ],
          if (_failed) ...[
            const SizedBox(height: 16),
            const Text('The update didn’t work. Check your connection and try again.',
                style: TextStyle(color: kDanger)),
          ],
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(p == null ? 'Later' : 'Cancel')),
        FilledButton(
          onPressed: p == null ? _update : null,
          child: Text(_ready ? 'Install' : _failed ? 'Try again' : 'Update'),
        ),
      ],
    );
  }
}

/// Published releases people can be told about: they have both the Windows and the Android file, newest first.
Future<List<String>> publishedVersions() async {
  final r = await http.get(Uri.parse('https://api.github.com/repos/$_repo/releases?per_page=20'),
      headers: {'Accept': 'application/vnd.github+json'});
  if (r.statusCode != 200) throw Exception('The list of versions did not load (HTTP ${r.statusCode})');
  final out = <String>[];
  for (final e in jsonDecode(utf8.decode(r.bodyBytes)) as List) {
    final v = '${e['tag_name']}'.replaceFirst('v', '');
    final files = {for (final a in (e['assets'] as List?) ?? const []) '${a['name']}'};
    if (e['draft'] != true &&
        isNewer(v, '0.20.1') && // the first with the popup: only later ones can reach anyone
        files.contains(updateFileName(v, android: true)) &&
        files.contains(updateFileName(v, android: false))) {
      out.add(v);
    }
  }
  return out..sort((a, b) => isNewer(a, b) ? -1 : 1);
}

/// Admin: which release, if any, people are told about.
class UpdateSettingsScreen extends StatefulWidget {
  const UpdateSettingsScreen({super.key});
  @override
  State<UpdateSettingsScreen> createState() => _UpdateSettingsScreenState();
}

class _UpdateSettingsScreenState extends State<UpdateSettingsScreen> {
  late var _f = publishedVersions();
  bool _busy = false;

  Future<void> _pick(String? v) async {
    if (v == serverConfig.updateVersion) return;
    if (v != null) {
      final ok = await confirmAction(
        context,
        title: 'Tell everyone about $v?',
        message: 'People on this server with an older PR1ME on Windows or Android see a popup on Home, '
            'each time they open the app, until they update.',
        confirm: 'Send',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    String said;
    try {
      await serverConfig.saveUpdate(v);
      said = v == null ? 'Nobody sees an update popup now' : 'People are now told about $v';
    } catch (e) {
      said = friendlyError(e);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(said)));
  }

  Widget _choice(String? v, String title, String? subtitle) {
    final on = v == serverConfig.updateVersion;
    return ListTile(
      enabled: !_busy,
      selected: on,
      leading: Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? kAccentText : kText3),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      onTap: () => _pick(v),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Update popup')),
        body: FutureBuilder(
          future: _f,
          builder: (context, snap) {
            final list = snap.data ?? const <String>[], sent = serverConfig.updateVersion;
            return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(
                    'Nobody is told about a new version until you pick it here. Versions after 0.20.1 '
                    'are listed once you publish them. People on 0.20.0 or older don’t get the popup.',
                    style: T.body),
              ),
              _choice(null, 'Off', 'No popup for anyone'),
              // still shown when the list can't be loaded
              if (sent != null && !list.contains(sent)) _choice(sent, 'PR1ME $sent', null),
              for (final v in list) _choice(v, 'PR1ME $v', v == appVersion ? 'The version you have' : null),
              if (snap.hasError)
                EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: 'The list didn’t load',
                  message: friendlyError(snap.error!),
                  onAction: () => setState(() {
                    _f = publishedVersions();
                  }),
                )
              else if (!snap.hasData)
                const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
            ]);
          },
        ),
      );
}
