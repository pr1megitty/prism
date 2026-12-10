import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';

class PluginsScreen extends StatefulWidget {
  const PluginsScreen({super.key});
  @override
  State<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends State<PluginsScreen> {
  late final Future<String?> _version = api.serverVersion();
  late final Future<List<PluginInfo>> _plugins = api.plugins();

  bool _hasSegments(String? v) {
    if (v == null) return false;
    final p = v.split('.');
    if (p.length < 2) return false;
    final major = int.tryParse(p[0]) ?? 0;
    final minor = int.tryParse(p[1]) ?? 0;
    return major > 10 || (major == 10 && minor >= 10);
  }

  /// What Prism does with a given server plugin.
  ({String text, bool ok}) _support(String name) {
    final n = name.toLowerCase();
    bool has(List<String> keys) => keys.any((k) => n.contains(k));

    if (has(['intro skipper', 'introskipper', 'intro-skipper'])) {
      return (text: 'Supported: skip intro, recap and credits buttons in the player', ok: true);
    }
    if (has(['playback reporting'])) {
      return (text: 'Works automatically: Prism reports playback, so it counts in your stats', ok: true);
    }
    if (has(['trakt'])) {
      return (text: "Works on the server: Prism's playback reports feed it", ok: true);
    }
    if (has(['webhook'])) {
      return (text: 'Works on the server: Prism playback triggers it like any client', ok: true);
    }
    if (has(['tmdb', 'tvdb', 'omdb', 'anidb', 'anilist', 'anime', 'fanart', 'metadata', 'musicbrainz'])) {
      return (text: 'Works automatically: better posters and info show up in Prism', ok: true);
    }
    if (has(['subtitle'])) {
      return (text: 'Partly: external subtitle files are not loaded by Prism yet (planned)', ok: false);
    }
    if (has(['jellyscrub', 'trickplay'])) {
      return (text: 'Seek preview thumbnails are not in Prism yet (planned)', ok: false);
    }
    if (has(['enhanced', 'javascript', 'custom css', 'file transformation', 'theme', 'skin'])) {
      return (text: 'Web only: changes the Jellyfin web page, does not appear in Prism', ok: false);
    }
    return (text: 'Server-side plugin. Prism has no screen for it; library data it adds still shows up', ok: false);
  }

  Widget _card({required Widget child}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(16)),
        child: child,
      );

  Widget _statusChip(String status) {
    final active = status.toLowerCase() == 'active';
    final color = active ? Colors.greenAccent : Colors.amberAccent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(35),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(status.isEmpty ? 'Unknown' : status,
          style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }

  Widget _pluginTile(PluginInfo p) {
    final s = _support(p.name);
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(p.name,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              _statusChip(p.status),
            ],
          ),
          const SizedBox(height: 2),
          Text('Version ${p.version}',
              style: const TextStyle(color: Colors.white38, fontSize: 12)),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(s.ok ? Icons.check_circle : Icons.info_outline,
                  size: 16, color: s.ok ? Colors.greenAccent : Colors.white38),
              const SizedBox(width: 8),
              Expanded(
                child: Text(s.text,
                    style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.35)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Server plugins')),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 40),
        children: [
          FutureBuilder<String?>(
            future: _version,
            builder: (context, snap) {
              final v = snap.data;
              final ok = _hasSegments(v);
              return _card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(v == null ? 'Server version unknown' : 'Jellyfin server $v',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(ok ? Icons.check_circle : Icons.info_outline,
                            size: 16, color: ok ? Colors.greenAccent : Colors.amberAccent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            ok
                                ? 'Skip buttons: your server supports media segments'
                                : 'Skip buttons need Jellyfin 10.10 or newer',
                            style: const TextStyle(color: Colors.white70, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
          FutureBuilder<List<PluginInfo>>(
            future: _plugins,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snap.hasError) {
                return _card(
                  child: const Text(
                    'Could not read the plugin list. Listing plugins needs an administrator account.',
                    style: TextStyle(color: Colors.white70),
                  ),
                );
              }
              final list = snap.data ?? [];
              if (list.isEmpty) {
                return _card(child: const Text('No plugins are installed on this server.'));
              }
              return Column(children: [for (final p in list) _pluginTile(p)]);
            },
          ),
          _card(
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Get skip intro buttons',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                SizedBox(height: 8),
                Text(
                  '1. On the Jellyfin web page: Dashboard > Plugins > Catalog, install Intro Skipper, '
                  'then restart the server. If it is not in the catalog, add its repository first '
                  '(see the plugin\'s GitHub page).\n'
                  '2. Dashboard > Scheduled Tasks: run the plugin\'s detection tasks once.\n'
                  '3. Play an episode in Prism. The Skip intro button appears while the intro plays.',
                  style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
