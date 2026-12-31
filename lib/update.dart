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

String releasePage(String version) => 'https://github.com/$_repo/releases/tag/v$version';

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

/// Opens a page in the device's own browser. False when that didn't work.
Future<bool> openInBrowser(String url) async {
  try {
    if (Platform.isWindows) {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
      return true;
    }
    return await const MethodChannel('prism/device').invokeMethod<bool>('openUrl', {'url': url}) ?? false;
  } catch (_) {
    return false;
  }
}

/// True when the person chose to update.
Future<bool> showUpdatePopup(BuildContext context, String version) async =>
    await showDialog<bool>(context: context, builder: (_) => _UpdatePopup(version)) ?? false;

class _UpdatePopup extends StatefulWidget {
  final String version;
  const _UpdatePopup(this.version);
  @override
  State<_UpdatePopup> createState() => _UpdatePopupState();
}

class _UpdatePopupState extends State<_UpdatePopup> {
  bool _failed = false;

  Future<void> _open(String url, {bool update = false}) async {
    final ok = await openInBrowser(url);
    if (!mounted) return;
    if (ok && update) {
      Navigator.pop(context, true);
    } else {
      setState(() => _failed = !ok);
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = releasePage(widget.version);
    return AlertDialog(
      scrollable: true,
      title: const Text('Update available'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('PR1ME ${widget.version} is out. You have $appVersion.', style: T.body),
          const SizedBox(height: 8),
          const Text('Update downloads it in your browser. Open the file to install it over this version.',
              style: T.body),
          const SizedBox(height: 16),
          const Text('Or get it from GitHub:', style: T.caption),
          InkWell(
            onTap: () => _open(page),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(page,
                  style: TextStyle(color: kAccentLight, fontSize: 13, decoration: TextDecoration.underline)),
            ),
          ),
          if (_failed)
            const Text('No browser opened. Type the address above into one.', style: TextStyle(color: kDanger)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
        FilledButton(
          onPressed: () => _open(updateFileUrl(widget.version, android: Platform.isAndroid), update: true),
          child: const Text('Update'),
        ),
      ],
    );
  }
}

/// Published releases people can be told about: they have both the Windows and the Android file, newest first.
Future<List<String>> publishedVersions() async {
  final r = await http.get(Uri.parse('https://api.github.com/repos/$_repo/releases?per_page=20'),
      headers: {'Accept': 'application/vnd.github+json'});
  if (r.statusCode != 200) throw Exception('GitHub replied ${r.statusCode}. Try again later.');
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
                    'are listed once you publish them on GitHub. People on 0.20.0 or older don’t get the popup.',
                    style: T.body),
              ),
              _choice(null, 'Off', 'No popup for anyone'),
              // still shown when GitHub can't be reached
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
