import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../api/jellyfin_api.dart';
import '../subtitles/sub_style.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import '../widgets/seg.dart';
import 'labels.dart';
import 'trickplay.dart';

/// Rounded dark card that pops out under the player's top buttons.
class PanelShell extends StatelessWidget {
  final double width;
  final Widget child;
  const PanelShell({super.key, required this.width, required this.child});

  @override
  Widget build(BuildContext context) {
    final maxH = math.max(240.0, MediaQuery.of(context).size.height - 200);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH, maxWidth: width),
      child: SizedBox(
        width: width,
        child: Material(
          color: const Color(0xF2141720),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Colors.white10),
          ),
          child: child,
        ),
      ),
    );
  }
}

Widget _panelTitle(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Text(t, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
    );

// ------------------------------------------------------------------ chapters

class ChaptersPanel extends StatefulWidget {
  final List<Chapter> chapters;
  final Duration position;
  final TrickplayInfo? trick;
  final String itemId;
  final ValueChanged<Duration> onSeek;
  const ChaptersPanel({
    super.key,
    required this.chapters,
    required this.position,
    required this.trick,
    required this.itemId,
    required this.onSeek,
  });

  @override
  State<ChaptersPanel> createState() => _ChaptersPanelState();
}

class _ChaptersPanelState extends State<ChaptersPanel> {
  static const double _extent = 92;
  late final ScrollController _sc;

  int get _current {
    var idx = 0;
    for (var i = 0; i < widget.chapters.length; i++) {
      if (widget.chapters[i].start <= widget.position) idx = i;
    }
    return idx;
  }

  @override
  void initState() {
    super.initState();
    _sc = ScrollController(initialScrollOffset: math.max(0, (_current - 1) * _extent));
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cur = _current;
    return PanelShell(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _panelTitle('Chapters'),
          if (widget.chapters.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Text('This video has no chapters', style: TextStyle(color: Colors.white54)),
            )
          else
            Flexible(
              child: ListView.builder(
                controller: _sc,
                itemExtent: _extent,
                padding: const EdgeInsets.only(bottom: 10),
                itemCount: widget.chapters.length,
                itemBuilder: (_, i) {
                  final c = widget.chapters[i];
                  final isCur = i == cur;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    child: Material(
                      color: isCur ? Colors.white12 : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => widget.onSeek(c.start),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 118,
                                height: 66,
                                child: widget.trick != null
                                    ? TrickThumb(
                                        itemId: widget.itemId,
                                        trick: widget.trick!,
                                        at: c.start,
                                        width: 118)
                                    : Container(
                                        decoration: BoxDecoration(
                                            color: Colors.white10,
                                            borderRadius: BorderRadius.circular(8))),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(c.name.isEmpty ? 'Chapter ${i + 1}' : c.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 15, fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 3),
                                    Text(isCur ? 'Playing · ${fmt(c.start)}' : fmt(c.start),
                                        style: TextStyle(
                                            fontSize: 13,
                                            color: isCur ? const Color(0xFF5EE6D8) : Colors.white54)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ subtitles + audio

class TracksPanel extends StatefulWidget {
  final Player player;
  final Tracks tracks;
  final List<StreamInfo> streams;
  final SubStyle style;
  final ValueChanged<SubStyle> onStyle;
  final double subDelay, audioDelay;
  final ValueChanged<double> onSubDelay, onAudioDelay;
  final bool startOnAudio;
  const TracksPanel({
    super.key,
    required this.player,
    required this.tracks,
    required this.streams,
    required this.style,
    required this.onStyle,
    required this.subDelay,
    required this.audioDelay,
    required this.onSubDelay,
    required this.onAudioDelay,
    this.startOnAudio = false,
  });

  @override
  State<TracksPanel> createState() => _TracksPanelState();
}

typedef _Entry = ({String id, String label, VoidCallback pick});

class _TracksPanelState extends State<TracksPanel> {
  static const String _imgNote = ' · image, not shown';

  /// Picture subtitles (Blu-ray PGS, DVD) can't be drawn on phones.
  bool _isImageSub(String? c) =>
      Platform.isAndroid &&
      const {'hdmv_pgs_subtitle', 'pgssub', 'dvd_subtitle', 'dvdsub', 'dvb_subtitle'}
          .contains((c ?? '').toLowerCase());

  late bool _audio = widget.startOnAudio;
  String? _selA, _selS;
  late SubStyle _style = widget.style;
  late double _sd = widget.subDelay, _ad = widget.audioDelay;

  String _fallback(String? title, String? lang, String id) {
    final parts = [
      if (lang != null && lang != 'auto') langName(lang),
      if (title != null && title.isNotEmpty) title,
    ];
    return parts.isEmpty ? 'Track $id' : parts.join(' · ');
  }

  List<_Entry> _entries() {
    final out = <_Entry>[];
    if (_audio) {
      final streams = widget.streams.where((s) => s.type == 'Audio').toList();
      var i = 0;
      for (final t in widget.tracks.audio) {
        if (t.id == 'auto' || t.id == 'no') continue;
        final s = i < streams.length ? streams[i] : null;
        i++;
        out.add((
          id: t.id,
          label: s != null ? audioStreamLabel(s) : _fallback(t.title, t.language, t.id),
          pick: () {
            widget.player.setAudioTrack(t);
            setState(() => _selA = t.id);
          },
        ));
      }
    } else {
      // mpv only sees subtitles inside the file, in the same order the server lists them.
      final streams =
          widget.streams.where((s) => s.type == 'Subtitle' && !s.isExternal).toList();
      var i = 0;
      for (final t in widget.tracks.subtitle) {
        if (t.id == 'auto') continue;
        if (t.id == 'no') {
          out.add((
            id: t.id,
            label: 'Off',
            pick: () {
              widget.player.setSubtitleTrack(t);
              setState(() => _selS = t.id);
            },
          ));
          continue;
        }
        final s = i < streams.length ? streams[i] : null;
        i++;
        out.add((
          id: t.id,
          label: s != null
              ? subtitleStreamLabel(s) + (_isImageSub(s.codec) ? _imgNote : '')
              : _fallback(t.title, t.language, t.id),
          pick: () {
            widget.player.setSubtitleTrack(t);
            setState(() => _selS = t.id);
          },
        ));
      }
    }
    return out;
  }

  Widget _row(String label, bool selected, VoidCallback? onTap) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              SizedBox(width: 28, child: selected ? const Icon(Icons.check, size: 18) : null),
              Expanded(
                child: Text(label,
                    style: TextStyle(
                        fontSize: 15,
                        color: onTap == null ? Colors.white38 : null,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              ),
            ],
          ),
        ),
      );

  void _bump(double d) {
    final cur = _audio ? _ad : _sd;
    final v = double.parse((cur + d).toStringAsFixed(1)).clamp(-30.0, 30.0).toDouble();
    setState(() {
      if (_audio) {
        _ad = v;
      } else {
        _sd = v;
      }
    });
    (_audio ? widget.onAudioDelay : widget.onSubDelay)(v);
  }

  void _setStyle(SubStyle s) {
    setState(() => _style = s);
    widget.onStyle(s);
  }

  Widget _labeled(String label, Widget control) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(color: Colors.white70))),
            control,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final entries = _entries();
    final curId = _audio
        ? (_selA ?? widget.player.state.track.audio.id)
        : (_selS ?? widget.player.state.track.subtitle.id);
    final delay = _audio ? _ad : _sd;

    return PanelShell(
      width: 410,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Seg<bool>(
              value: _audio,
              options: const [(false, Text('Subtitles')), (true, Text('Audio'))],
              onChanged: (v) => setState(() => _audio = v),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                if (entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('Nothing here', style: TextStyle(color: Colors.white54)),
                  ),
                for (final e in entries)
                  _row(e.label, e.id == curId, e.label.endsWith(_imgNote) ? null : e.pick),
                const Divider(height: 22, indent: 20, endIndent: 20, color: Colors.white12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('Adjust timing',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      ),
                      IconButton(
                          onPressed: () => _bump(-0.1),
                          icon: const Icon(Icons.remove_circle_outline)),
                      SizedBox(
                        width: 54,
                        child: Text('${delay.toStringAsFixed(1)} s',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70)),
                      ),
                      IconButton(
                          onPressed: () => _bump(0.1),
                          icon: const Icon(Icons.add_circle_outline)),
                    ],
                  ),
                ),
                if (!_audio) ...[
                  const Divider(height: 22, indent: 20, endIndent: 20, color: Colors.white12),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Appearance',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 12),
                        _labeled(
                          'Size',
                          Seg<double>(
                            value: _style.scale,
                            options: [
                              for (final s in SubStyle.sizes)
                                (s, Text('A', style: TextStyle(fontSize: 10 + s * 7))),
                            ],
                            onChanged: (v) => _setStyle(_style.copyWith(scale: v)),
                          ),
                        ),
                        _labeled(
                          'Position',
                          Seg<String>(
                            value: _style.position,
                            options: const [('bottom', Text('Bottom')), ('higher', Text('Higher'))],
                            onChanged: (v) => _setStyle(_style.copyWith(position: v)),
                          ),
                        ),
                        _labeled(
                          'Dark background',
                          Switch(
                            value: _style.background,
                            onChanged: (v) => _setStyle(_style.copyWith(background: v)),
                          ),
                        ),
                        const Text('More options in Settings > Subtitle appearance',
                            style: TextStyle(color: Colors.white38, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ playback settings

class SettingsPanel extends StatelessWidget {
  final double rate;
  final ValueChanged<double> onRate;
  final bool fill;
  final ValueChanged<bool> onFill;
  final int sleepMin;
  final ValueChanged<int> onSleep;
  final String videoInfo, decodeInfo, displayInfo;
  final List<MediaSourceInfo> sources;
  final String? sourceId;
  final ValueChanged<String> onSource;
  final bool diag;
  final ValueChanged<bool> onDiag;

  const SettingsPanel({
    super.key,
    required this.rate,
    required this.onRate,
    required this.fill,
    required this.onFill,
    required this.sleepMin,
    required this.onSleep,
    required this.videoInfo,
    required this.decodeInfo,
    required this.displayInfo,
    required this.sources,
    required this.sourceId,
    required this.onSource,
    required this.diag,
    required this.onDiag,
  });

  Widget _block(String label, Widget child) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 6),
            child,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return PanelShell(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _panelTitle('Playback'),
            _block(
              'SPEED',
              Seg<double>(
                value: rate,
                options: const [
                  (0.5, Text('0.5×')),
                  (0.75, Text('0.75×')),
                  (1.0, Text('1×')),
                  (1.25, Text('1.25×')),
                  (1.5, Text('1.5×')),
                  (2.0, Text('2×')),
                ],
                onChanged: onRate,
              ),
            ),
            _block(
              'VIDEO',
              Seg<bool>(
                value: fill,
                options: const [(false, Text('Original')), (true, Text('Fill screen'))],
                onChanged: onFill,
              ),
            ),
            _block(
              'SLEEP TIMER',
              Seg<int>(
                value: sleepMin,
                options: const [
                  (0, Text('Off')),
                  (15, Text('15 min')),
                  (30, Text('30 min')),
                  (60, Text('60 min')),
                ],
                onChanged: onSleep,
              ),
            ),
            if (sources.length > 1)
              _block(
                'VERSION',
                Seg<String>(
                  value: sourceId ?? sources.first.id,
                  options: [
                    for (final s in sources)
                      (
                        s.id,
                        Text([
                          resolutionLabel(s.width, s.height),
                          codecName(s.videoCodec),
                        ].where((e) => e.isNotEmpty).join(' ')),
                      ),
                  ],
                  onChanged: onSource,
                ),
              ),
            _block(
              'QUALITY',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Direct play · original file',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  if (videoInfo.isNotEmpty)
                    Text(videoInfo, style: const TextStyle(color: Colors.white60, fontSize: 13)),
                  if (decodeInfo.isNotEmpty)
                    Text(decodeInfo, style: const TextStyle(color: Colors.white38, fontSize: 12)),
                  if (displayInfo.isNotEmpty)
                    Text(displayInfo, style: const TextStyle(color: Colors.white38, fontSize: 12)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 14),
              child: Row(
                children: [
                  const Expanded(
                      child: Text('Diagnostics', style: TextStyle(color: Colors.white70))),
                  Switch(value: diag, onChanged: onDiag),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ episodes

class EpisodesPanel extends StatefulWidget {
  final List<Item> episodes;
  final String currentId;
  final ValueChanged<Item> onPick;
  const EpisodesPanel({
    super.key,
    required this.episodes,
    required this.currentId,
    required this.onPick,
  });

  @override
  State<EpisodesPanel> createState() => _EpisodesPanelState();
}

class _EpisodesPanelState extends State<EpisodesPanel> {
  static const double _extent = 104;
  late final ScrollController _sc;

  @override
  void initState() {
    super.initState();
    final idx = widget.episodes.indexWhere((e) => e.id == widget.currentId);
    _sc = ScrollController(initialScrollOffset: math.max(0, (idx - 1) * _extent));
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final season = widget.episodes.isEmpty ? null : widget.episodes.first.seasonNo;
    return PanelShell(
      width: 470,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _panelTitle(season != null ? 'Season $season' : 'Episodes'),
          Flexible(
            child: ListView.builder(
              controller: _sc,
              itemExtent: _extent,
              padding: const EdgeInsets.only(bottom: 10),
              itemCount: widget.episodes.length,
              itemBuilder: (_, i) {
                final e = widget.episodes[i];
                final cur = e.id == widget.currentId;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  child: Material(
                    color: cur ? Colors.white12 : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: cur ? null : () => widget.onPick(e),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 124,
                                height: 70,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Container(color: Colors.white10),
                                    if (e.hasPrimary)
                                      Image.network(api.imageUrl(e.id, h: 200),
                                          fit: BoxFit.cover,
                                          cacheWidth: 300,
                                          errorBuilder: (_, __, ___) => const SizedBox()),
                                    if (e.progress != null)
                                      Align(
                                        alignment: Alignment.bottomCenter,
                                        child: LinearProgressIndicator(
                                            value: e.progress, minHeight: 3),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${e.episodeNo ?? i + 1}. ${e.name}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 14, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 3),
                                  Text(
                                    cur
                                        ? 'Playing'
                                        : (e.runtimeTicks != null ? fmtRuntime(e.runtime) : ''),
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: cur ? const Color(0xFF5EE6D8) : Colors.white54),
                                  ),
                                ],
                              ),
                            ),
                            if (e.played && !cur)
                              const Icon(Icons.check_circle, size: 18, color: Colors.white38),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
