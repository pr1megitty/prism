import 'dart:io';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../settings.dart';
import '../theme.dart';

/// Decoder and engine options. Administrators only: a wrong choice here can break playback.
class AdvancedPlaybackScreen extends StatefulWidget {
  const AdvancedPlaybackScreen({super.key});
  @override
  State<AdvancedPlaybackScreen> createState() => _AdvancedPlaybackScreenState();
}

class _AdvancedPlaybackScreenState extends State<AdvancedPlaybackScreen> {
  void _changed(VoidCallback fn) {
    setState(fn);
    settings.save();
  }

  Widget _choice<T>(String title, String help, T value, Map<T, String> items, ValueChanged<T> on,
      {bool enabled = true, String? badge}) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              if (badge != null) ...[
                const SizedBox(width: 8),
                Text(badge, style: const TextStyle(fontSize: 11, color: kText3)),
              ],
            ]),
            const SizedBox(height: 4),
            Text(help, style: const TextStyle(color: kText2, fontSize: 13)),
            const SizedBox(height: 6),
            DropdownButton<T>(
              isExpanded: true,
              value: value,
              underline: const SizedBox(),
              items: [
                for (final e in items.entries)
                  DropdownMenuItem<T>(value: e.key, child: Text(e.value)),
              ],
              onChanged: enabled
                  ? (v) {
                      if (v != null) on(v);
                    }
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final android = Platform.isAndroid;
    return Scaffold(
      appBar: AppBar(title: const Text('Advanced playback')),
      body: !api.isAdmin
          ? const Center(child: Text('Only administrators can change these options.'))
          : ListView(
              children: [
                SwitchListTile(
                  title: const Text('Hardware decoding'),
                  subtitle: const Text('Use the GPU when the device supports the codec'),
                  value: settings.hardwareDecoding,
                  onChanged: (v) => _changed(() => settings.hardwareDecoding = v),
                ),
                SwitchListTile(
                  title: const Text('Match screen refresh rate to the video'),
                  subtitle: const Text(
                      '24 fps film plays on a 24, 48 or 72 Hz screen mode when the screen has one'),
                  value: settings.matchRefresh,
                  onChanged: (v) => _changed(() => settings.matchRefresh = v),
                ),
                _choice<String>(
                  'Player engine',
                  'Automatic uses ExoPlayer, drawn straight to the screen like a native app, whenever the '
                      'phone decodes the video in hardware. Any sound format works (FFmpeg fills in DTS, '
                      'TrueHD, AC3). mpv takes PGS subtitles, 10-bit H.264, and AV1 on phones without an '
                      'AV1 chip. Applies to the next video you start.',
                  settings.androidEngine,
                  const {
                    'auto': 'Automatic (recommended)',
                    'exo': 'ExoPlayer only',
                    'mpv': 'mpv only',
                  },
                  (v) => _changed(() => settings.androidEngine = v),
                  enabled: android,
                  badge: android ? null : 'Android only',
                ),
                _choice<String>(
                  'mpv video decoder',
                  'Only used when mpv plays the file. If a video shows garbled frames or stutters, try another option.',
                  settings.androidDecoder,
                  const {
                    'auto': 'Automatic',
                    'direct': 'Hardware (direct)',
                    'copy': 'Hardware (compatible)',
                    'software': 'Software',
                  },
                  (v) => _changed(() => settings.androidDecoder = v),
                  enabled: android,
                  badge: android ? null : 'Android only',
                ),
                _choice<String>(
                  'Version to play',
                  'When a title has several files (4K and 1080p), Automatic picks the smallest one that still fills this screen.',
                  settings.versionPref,
                  const {'auto': 'Automatic', 'best': 'Highest quality'},
                  (v) => _changed(() => settings.versionPref = v),
                ),
                SwitchListTile(
                  title: const Text('Show playback diagnostics'),
                  subtitle: const Text('Decoder, buffer and error info on the player (key D)'),
                  value: settings.showDiagnostics,
                  onChanged: (v) => _changed(() => settings.showDiagnostics = v),
                ),
              ],
            ),
    );
  }
}
