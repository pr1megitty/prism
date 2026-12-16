import 'dart:io';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../server_config.dart';
import '../settings.dart';
import '../theme.dart';
import '../theme_sync.dart';
import 'login_screen.dart';
import '../seerr/seerr_client.dart';
import 'hero_settings_screen.dart';
import 'subtitle_settings_screen.dart';
import '../seerr/seerr_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    () async {
      await seerr.load();
      await api.refreshUser();
      await seerr.syncServerConfig();
      await serverConfig.load();
      if (mounted) setState(() {});
    }();
  }

  static const Map<String, String> _langs = {
    '': 'Automatic',
    'eng': 'English',
    'jpn': 'Japanese',
    'ben': 'Bengali',
    'hin': 'Hindi',
    'kor': 'Korean',
    'spa': 'Spanish',
    'fre': 'French',
  };
  static const Map<String, String> _subLangs = {..._langs, 'off': 'Off'};
  static const Map<int, String> _buffers = {
    64: '64 MB',
    128: '128 MB',
    256: '256 MB',
    512: '512 MB',
  };

  void _changed(VoidCallback fn) {
    setState(fn);
    settings.save();
  }

  Widget _section(String title, List<Widget> children) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (i != children.length - 1) {
        rows.add(const Divider(height: 1, indent: 16, color: Colors.white10));
      }
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(title.toUpperCase(),
                style: TextStyle(
                    color: kAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4)),
          ),
          Material(
            color: kSurface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(children: rows),
          ),
        ],
      ),
    );
  }

  Widget _dropdown<T>(T value, Map<T, String> items, ValueChanged<T> onChanged) {
    return DropdownButton<T>(
      value: value,
      underline: const SizedBox(),
      items: [
        for (final e in items.entries)
          DropdownMenuItem<T>(value: e.key, child: Text(e.value)),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  Future<void> _signOut() async {
    await api.logout();
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (r) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Text('Settings', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
          ),
          _section('Playback', [
            SwitchListTile(
              title: const Text('Hardware decoding'),
              subtitle: const Text('Use the GPU when the device supports the codec'),
              value: settings.hardwareDecoding,
              onChanged: (v) => _changed(() => settings.hardwareDecoding = v),
            ),
            ListTile(
              title: const Text('Network buffer'),
              subtitle: const Text('More buffer helps on slow or unstable connections'),
              trailing: _dropdown<int>(settings.bufferMb, _buffers,
                  (v) => _changed(() => settings.bufferMb = v)),
            ),
            SwitchListTile(
              title: const Text('Skip intro / recap buttons'),
              subtitle: const Text('Needs markers from a server plugin such as Intro Skipper'),
              value: settings.skipButtons,
              onChanged: (v) => _changed(() => settings.skipButtons = v),
            ),
            SwitchListTile(
              title: const Text('Match screen refresh rate to the video'),
              subtitle: const Text('24 fps film plays on a 24, 48 or 72 Hz screen mode when the screen has one'),
              value: settings.matchRefresh,
              onChanged: (v) => _changed(() => settings.matchRefresh = v),
            ),
            if (Platform.isAndroid)
              ListTile(
                title: const Text('Player engine'),
                subtitle: const Text(
                    'Automatic uses ExoPlayer, the same engine as YouTube and Netflix, whenever your phone can play the file. '
                    'It gives smooth 4K, correct HDR colours and no broken pixels. Files with DTS or TrueHD sound use the other engine. '
                    'Applies to the next video you start.'),
                trailing: _dropdown<String>(
                  settings.androidEngine,
                  const {
                    'auto': 'Automatic (recommended)',
                    'exo': 'ExoPlayer only',
                    'mpv': 'mpv only',
                  },
                  (v) => _changed(() => settings.androidEngine = v),
                ),
              ),
            if (Platform.isAndroid)
              ListTile(
                title: const Text('mpv video decoder'),
                subtitle: const Text(
                    'Only used when mpv plays the file. If a video shows garbled frames or stutters, try another option.'),
                trailing: _dropdown<String>(
                  settings.androidDecoder,
                  const {
                    'auto': 'Automatic',
                    'direct': 'Hardware (direct)',
                    'copy': 'Hardware (compatible)',
                    'software': 'Software',
                  },
                  (v) => _changed(() => settings.androidDecoder = v),
                ),
              ),
            ListTile(
              title: const Text('Version to play'),
              subtitle: const Text(
                  'When a title has several files (4K and 1080p), Automatic picks the smallest one that still fills this screen'),
              trailing: _dropdown<String>(
                settings.versionPref,
                const {'auto': 'Automatic', 'best': 'Highest quality'},
                (v) => _changed(() => settings.versionPref = v),
              ),
            ),
          ]),
          _section('Appearance', [
            SwitchListTile(
              title: const Text('Use the server theme'),
              subtitle: const Text('Copies colours and roundness from the PR1ME Jelly Theme plugin'),
              value: settings.syncTheme,
              onChanged: (v) async {
                _changed(() => settings.syncTheme = v);
                await themeSync.refresh();
              },
            ),
            ListTile(
              title: const Text('Text size'),
              trailing: _dropdown<double>(
                settings.textScale,
                {0.9: 'Small', 1.0: 'Normal', 1.15: 'Large', 1.3: 'Extra large'},
                (v) => _changed(() => settings.setTextScale(v)),
              ),
            ),
          ]),
          _section('Audio and subtitles', [
            ListTile(
              title: const Text('Preferred audio language'),
              trailing: _dropdown<String>(settings.audioLang, _langs,
                  (v) => _changed(() => settings.audioLang = v)),
            ),
            ListTile(
              title: const Text('Preferred subtitle language'),
              trailing: _dropdown<String>(settings.subLang, _subLangs,
                  (v) => _changed(() => settings.subLang = v)),
            ),
            ListTile(
              leading: const Icon(Icons.format_size),
              title: const Text('Subtitle appearance'),
              subtitle: Text(settings.subCustom
                  ? 'Your own style'
                  : (serverConfig.subDefault != null
                      ? 'Following the server default'
                      : 'Standard')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const SubtitleSettingsScreen()));
                if (mounted) setState(() {});
              },
            ),
          ]),
          _section('Advanced', [
            SwitchListTile(
              title: const Text('Show playback diagnostics'),
              subtitle: const Text('Decoder, buffer and error info on the player (key D)'),
              value: settings.showDiagnostics,
              onChanged: (v) => _changed(() => settings.showDiagnostics = v),
            ),
          ]),
          ValueListenableBuilder<int>(
            valueListenable: seerrChanged,
            builder: (context, _, __) => _section('Requests (Seerr)', [
              if (api.isAdmin)
                ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: const Text('Seerr server'),
                  subtitle: Text(seerr.configured
                      ? seerr.baseUrl!
                      : 'Not set. Add it once for everyone on this server'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showSeerrServerDialog(context),
                ),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('Your Seerr account'),
                subtitle: Text(seerr.connected
                    ? 'Signed in as ${seerr.displayName ?? api.userName}'
                    : (seerr.configured
                        ? 'Not connected. Open Requests to connect'
                        : 'Seerr is not set up on this server')),
                trailing: seerr.connected
                    ? TextButton(
                        onPressed: () => seerr.disconnect(),
                        child: const Text('Disconnect'))
                    : null,
              ),
            ]),
          ),
          if (api.isAdmin)
            _section('Admin', [
              ListTile(
                leading: const Icon(Icons.view_carousel_outlined),
                title: const Text('Home banner'),
                subtitle: const Text('Choose what everyone sees at the top of Home'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const HeroSettingsScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.closed_caption_outlined),
                title: const Text('Default subtitle style'),
                subtitle: const Text('What new users start with. They can change it themselves'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const SubtitleSettingsScreen(adminDefault: true))),
              ),
            ]),
          _section('Account', [
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(api.userName ?? ''),
              subtitle: Text(api.server),
            ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: _signOut,
            ),
          ]),
          _section('About', [
            const ListTile(
              title: Text('PR1ME 0.7'),
              subtitle: Text('Direct play only. PR1ME never asks your server to transcode.'),
            ),
          ]),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text('Playback settings apply the next time you open a video.',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
