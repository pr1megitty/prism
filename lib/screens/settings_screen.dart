import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../server_config.dart';
import '../settings.dart';
import '../team/watch_team.dart';
import '../theme.dart';
import '../theme_sync.dart';
import '../update.dart';
import '../widgets/media_widgets.dart';
import '../widgets/prime_intro.dart';
import 'history_screen.dart';
import 'leaderboard_screen.dart';
import 'login_screen.dart';
import '../seerr/seerr_client.dart';
import 'advanced_playback_screen.dart';
import 'document_page.dart';
import 'hero_settings_screen.dart';
import 'subtitle_settings_screen.dart';
import 'team_settings_screen.dart';
import 'theme_editor_screen.dart';
import '../seerr/seerr_widgets.dart';

/// The same as in pubspec.yaml (a test compares them).
const appVersion = '0.20.2';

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
        rows.add(const Divider(height: 1, indent: 16));
      }
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(title, style: T.label.copyWith(color: kText3)),
          ),
          Material(
            color: kSurface,
            borderRadius: BorderRadius.circular(kRadius),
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

  Future<void> _customize() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemeEditorScreen()));
    if (mounted) setState(() {});
  }

  Future<void> _signOut() async {
    watchTeam.stop(); // while the sign-in still counts: it leaves the voice chat
    await api.logout();
    await seerr.disconnect(); // the next person here must not request as this one
    PrimeIntro.seen = false; // play the intro again on the sign-in screen
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (r) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    void open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => SubPage(child: page)));
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Text('Settings', style: T.titleL),
          ),
          _section('Profile', [
            ListTile(
              contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              leading: UserAvatar(size: 72, tooltip: 'Change profile picture', onTap: () => changeAvatar(context)),
              title: Text(api.userName ?? '', style: T.titleM),
              subtitle: Text(api.server),
            ),
            ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: const Text('Profile picture'),
              subtitle: const Text('Change or remove it. Saved on your Jellyfin server'),
              trailing: const Icon(Icons.chevron_right_rounded, color: kText3),
              onTap: () => changeAvatar(context),
            ),
          ]),
          // Phones and tablets: History and Leaderboard live here instead of in the tab bar.
          if (!isWide(context))
            _section('You', [
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: const Text('Watch history'),
                trailing: const Icon(Icons.chevron_right_rounded, color: kText3),
                onTap: () => open(const HistoryScreen()),
              ),
              ListTile(
                leading: const Icon(Icons.emoji_events_outlined),
                title: const Text('Leaderboard'),
                trailing: const Icon(Icons.chevron_right_rounded, color: kText3),
                // the leaderboard only ticks while its tab is showing: here that is Settings
                onTap: () => open(LeaderboardScreen(tab: shellTab.value)),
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
                  : (serverConfig.subDefaultHere != null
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
          _section('Playback', [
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
          ]),
          _section('Appearance', [
            SwitchListTile(
              title: const Text('Use the server theme'),
              subtitle: const Text('Copies colours and roundness from the PR1ME Jelly Theme plugin'),
              value: settings.syncTheme,
              onChanged: (v) async {
                _changed(() {
                  settings.syncTheme = v;
                  if (v) settings.customTheme = false; // one theme at a time
                });
                await themeSync.refresh();
              },
            ),
            SwitchListTile(
              title: const Text('PR1ME custom theme'),
              subtitle: Text(settings.customPalette == null
                  ? 'Your own colours and roundness, on this device only'
                  : 'Your own theme, on this device only'),
              value: settings.customTheme,
              onChanged: (v) async {
                if (v && settings.customPalette == null) {
                  await _customize(); // nothing made yet: open the editor instead
                  return;
                }
                _changed(() {
                  settings.customTheme = v;
                  if (v) settings.syncTheme = false;
                });
                await themeSync.refresh();
              },
            ),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Customize'),
              subtitle: const Text('Accent, background, surfaces and corners, with a live preview'),
              trailing: const Icon(Icons.chevron_right_rounded, color: kText3),
              onTap: _customize,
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
          if (api.isAdmin)
            _section('Advanced', [
              ListTile(
                leading: const Icon(Icons.tune),
                title: const Text('Advanced playback'),
                subtitle: const Text('Decoder, player engine, refresh rate, file version'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const AdvancedPlaybackScreen())),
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
              ListTile(
                leading: const Icon(Icons.system_update_alt_rounded),
                title: const Text('Update popup'),
                subtitle: Text(serverConfig.updateVersion == null
                    ? 'Off. Pick a version to tell people about'
                    : 'Telling people about ${serverConfig.updateVersion}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push(
                      context, MaterialPageRoute(builder: (_) => const UpdateSettingsScreen()));
                  if (mounted) setState(() {});
                },
              ),
              if (watchTeam.installed)
                ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: const Text('Watch Team'),
                  subtitle: const Text('Watching together: who can use it, file size, teams'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => const TeamSettingsScreen())),
                ),
            ]),
          _section('Account', [
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: _signOut,
            ),
          ]),
          _section('About', [
            const ListTile(
              title: Text('PR1ME $appVersion'),
              subtitle: Text('Direct play only. PR1ME never asks your server to transcode.'),
            ),
            ListTile(
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('Privacy policy'),
              trailing: const Icon(Icons.chevron_right_rounded, color: kText3),
              onTap: () => open(const DocumentPage('PRIVACY.md')),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Licences'),
              subtitle: const Text('Open source software and credits'),
              trailing: const Icon(Icons.chevron_right_rounded, color: kText3),
              onTap: () => open(const DocumentPage('LICENCES.md', fullTexts: true)),
            ),
          ]),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text('Playback settings apply the next time you open a video.',
                style: TextStyle(color: kText3, fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
