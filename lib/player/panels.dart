import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../api/episodes.dart';
import '../disk_cache.dart';
import '../api/jellyfin_api.dart';
import '../subtitles/sub_style.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import '../widgets/seg.dart';
import 'engine.dart';
import 'labels.dart';

/// Rounded dark card that pops out under the player's top buttons.
class PanelShell extends StatelessWidget {
  final double width;
  final Widget child;
  const PanelShell({super.key, required this.width, required this.child});

  @override
  Widget build(BuildContext context) {
    // Height comes from the space the player leaves below its top bar. A fixed cap used to cut
    // pages off on landscape phones, where they could then neither fit nor scroll.
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: SizedBox(
        width: width,
        child: Material(
          color: kSurface.withValues(alpha: 0.97),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadius),
            side: const BorderSide(color: kLine),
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

// ------------------------------------------------------------------ shared list pieces

/// One row of a list: label on the left, optional value and arrow on the right.
Widget _navRow(String label, String value, VoidCallback onTap, {bool dense = false}) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 20, vertical: dense ? 10 : 12),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            if (value.isNotEmpty)
              Flexible(
                child: Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, color: kText3)),
              ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 20, color: kText3),
          ],
        ),
      ),
    );

/// A choice in a list, with a check mark on the left when it is the current one.
Widget _checkRow(String label, bool selected, VoidCallback? onTap, {bool dense = false}) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 20, vertical: dense ? 9 : 11),
        child: Row(
          children: [
            SizedBox(width: 28, child: selected ? const Icon(Icons.check, size: 20) : null),
            Expanded(
              child: Text(label,
                  style: TextStyle(
                      fontSize: 15,
                      color: onTap == null ? kText3 : null,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
            ),
          ],
        ),
      ),
    );

/// A panel page that scrolls when the screen is too short to show all of it.
Widget _scroll(Widget page) => SingleChildScrollView(child: page);

Widget _divider() => const Divider(height: 14, indent: 20, endIndent: 20, color: Colors.white12);

/// Title bar of a page inside a panel, with a back arrow.
Widget _pageHeader(String title, VoidCallback onBack) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 20, 4),
      child: Row(
        children: [
          IconButton(onPressed: onBack, icon: const Icon(Icons.arrow_back_ios_new, size: 18)),
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

// ------------------------------------------------------------------ subtitles + audio

class TracksPanel extends StatefulWidget {
  /// What is playing now, and how to change it. Works for any playback engine.
  final String currentAudioId, currentSubtitleId;
  final ValueChanged<AudioTrack> onSetAudio;
  final ValueChanged<SubtitleTrack> onSetSubtitle;
  final Tracks tracks;
  final List<StreamInfo> streams;
  final SubStyle style;
  final ValueChanged<SubStyle> onStyle;
  final double subDelay, audioDelay;
  final ValueChanged<double> onSubDelay, onAudioDelay;

  /// Told when the person picks an audio track (its position among the file's audio tracks)
  /// or a subtitle track (null = Off), so the choice can be remembered.
  final ValueChanged<int> onAudioPicked;
  final ValueChanged<int?> onSubtitlePicked;
  final bool startOnAudio;
  const TracksPanel({
    super.key,
    required this.currentAudioId,
    required this.currentSubtitleId,
    required this.onSetAudio,
    required this.onSetSubtitle,
    required this.tracks,
    required this.streams,
    required this.style,
    required this.onStyle,
    required this.subDelay,
    required this.audioDelay,
    required this.onSubDelay,
    required this.onAudioDelay,
    required this.onAudioPicked,
    required this.onSubtitlePicked,
    this.startOnAudio = false,
  });

  @override
  State<TracksPanel> createState() => _TracksPanelState();
}

typedef _Entry = ({String id, String label, VoidCallback pick});

class _TracksPanelState extends State<TracksPanel> {
  late bool _audio = widget.startOnAudio;
  String _page = 'main'; // main | timing | appearance
  String? _selA, _selS;
  bool _search = false;
  String _q = '';
  final _listSc = ScrollController();
  late SubStyle _style = widget.style;
  late double _sd = widget.subDelay, _ad = widget.audioDelay;

  @override
  void dispose() {
    _listSc.dispose();
    super.dispose();
  }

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
        final ord = i;
        final s = ord < streams.length ? streams[ord] : null;
        i++;
        out.add((
          id: t.id,
          label: s != null ? audioStreamLabel(s) : _fallback(t.title, t.language, t.id),
          pick: () {
            widget.onSetAudio(t);
            setState(() => _selA = t.id);
            widget.onAudioPicked(ord);
          },
        ));
      }
    } else {
      // the tracks come in this order too; a file next to the video carries its place in its id
      final streams = subtitleChoices(widget.streams);
      var i = 0;
      for (final t in widget.tracks.subtitle) {
        if (t.id == 'auto') continue;
        if (t.id == 'no') {
          out.add((
            id: t.id,
            label: 'Off',
            pick: () {
              widget.onSetSubtitle(t);
              setState(() => _selS = t.id);
              widget.onSubtitlePicked(null);
            },
          ));
          continue;
        }
        final ord = MpvEngine.fileSubOrd(t.id) ?? i;
        final s = ord < streams.length ? streams[ord] : null;
        i++;
        out.add((
          id: t.id,
          label: s != null
              ? subtitleStreamLabel(s)
              : _fallback(t.title, t.language, t.id),
          pick: () {
            widget.onSetSubtitle(t);
            setState(() => _selS = t.id);
            widget.onSubtitlePicked(ord);
          },
        ));
      }
    }
    return out;
  }

  void _bump(double d) {
    final cur = _audio ? _ad : _sd;
    final v = double.parse((cur + d).toStringAsFixed(1)).clamp(-30.0, 30.0).toDouble();
    _setDelay(v);
  }

  void _setDelay(double v) {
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
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(color: kText2))),
            control,
          ],
        ),
      );

  String get _sizeName => '${(_style.scale * 100).round()}%';

  String get _delayText {
    final d = _audio ? _ad : _sd;
    return '${d == 0 ? '0' : d.toStringAsFixed(1)} s';
  }

  Widget _timingPage() {
    final d = _audio ? _ad : _sd;
    return _scroll(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pageHeader(_audio ? 'Audio timing' : 'Subtitle timing', () => setState(() => _page = 'main')),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                  iconSize: 30,
                  onPressed: () => _bump(-0.1),
                  icon: const Icon(Icons.remove_circle_outline)),
              SizedBox(
                width: 110,
                child: Text('${d.toStringAsFixed(1)} s',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              ),
              IconButton(
                  iconSize: 30,
                  onPressed: () => _bump(0.1),
                  icon: const Icon(Icons.add_circle_outline)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
          child: Text(
            _audio
                ? 'Positive plays the sound later, negative earlier.'
                : 'Positive shows the subtitles later, negative earlier.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: kText3, fontSize: 12),
          ),
        ),
        TextButton(onPressed: d == 0 ? null : () => _setDelay(0), child: const Text('Reset')),
        const SizedBox(height: 10),
      ],
    ));
  }

  Widget _appearancePage() {
    return _scroll(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pageHeader('Appearance', () => setState(() => _page = 'main')),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _labeled('Size', Text(_sizeName, style: const TextStyle(color: kText2))),
              sizeSlider(_style, _setStyle),
              _labeled('Height', Text(liftLabel(_style), style: const TextStyle(color: kText2))),
              liftSlider(_style, _setStyle),
              _labeled(
                'Dark background',
                Switch(
                  value: _style.background,
                  onChanged: (v) => _setStyle(_style.copyWith(background: v)),
                ),
              ),
              const Text('More options in Settings > Subtitle appearance',
                  style: TextStyle(color: kText3, fontSize: 12)),
            ],
          ),
        ),
      ],
    ));
  }

  Widget _mainPage() {
    var entries = _entries();
    if (_q.isNotEmpty) {
      entries = entries.where((e) => e.label.toLowerCase().contains(_q.toLowerCase())).toList();
    }
    final curId = _audio
        ? (_selA ?? widget.currentAudioId)
        : (_selS ?? widget.currentSubtitleId);
    final listH = (MediaQuery.of(context).size.height * 0.30).clamp(120.0, 300.0);
    return _scroll(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: Seg<bool>(
                  value: _audio,
                  options: const [(false, Text('Subtitles')), (true, Text('Audio'))],
                  onChanged: (v) => setState(() => _audio = v),
                ),
              ),
              IconButton(
                icon: Icon(_search ? Icons.close : Icons.search, size: 22),
                onPressed: () => setState(() {
                  _search = !_search;
                  _q = '';
                }),
              ),
            ],
          ),
        ),
        if (_search)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Search',
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: listH),
          child: Scrollbar(
            controller: _listSc,
            child: ListView(
              controller: _listSc,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                if (entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('Nothing here', style: TextStyle(color: kText3)),
                  ),
                for (final e in entries) _checkRow(e.label, e.id == curId, e.pick, dense: true),
              ],
            ),
          ),
        ),
        _divider(),
        _navRow('Adjust timing', _delayText, () => setState(() => _page = 'timing'), dense: true),
        if (!_audio)
          _navRow('Appearance', '$_sizeName · ${liftLabel(_style)}',
              () => setState(() => _page = 'appearance'), dense: true),
        const SizedBox(height: 4),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    return PanelShell(
      width: 380,
      child: _page == 'timing'
          ? _timingPage()
          : _page == 'appearance' && !_audio
              ? _appearancePage()
              : _mainPage(),
    );
  }
}

// ------------------------------------------------------------------ playback settings

class SettingsPanel extends StatefulWidget {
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

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  String _page = 'main'; // main | speed | sleep | video | quality | version

  static const _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  String _rateLabel(double r) => r == 1.0 ? 'Normal' : '${r.toString().replaceAll(RegExp(r'\.0$'), '')}×';

  String _sleepLabel(int m) => m == 0 ? 'Off' : '$m min';

  String _versionLabel(MediaSourceInfo s) =>
      [resolutionLabel(s.width, s.height), codecName(s.videoCodec)].where((e) => e.isNotEmpty).join(' ');

  void _back() => setState(() => _page = 'main');

  Widget _optionsPage<T>(String title, T current, List<(T, String)> options, ValueChanged<T> pick) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pageHeader(title, _back),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 10),
            children: [
              for (final (v, label) in options)
                _checkRow(label, v == current, () {
                  pick(v);
                  _back();
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _qualityPage() {
    return _scroll(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pageHeader('Quality', _back),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Direct Play · original file',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text('No transcoding. The server sends the file as it is.',
                  style: TextStyle(color: kText3, fontSize: 13)),
              if (widget.videoInfo.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(widget.videoInfo, style: const TextStyle(color: kText2, fontSize: 13)),
              ],
              if (widget.decodeInfo.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(widget.decodeInfo, style: const TextStyle(color: kText3, fontSize: 12)),
              ],
              if (widget.displayInfo.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(widget.displayInfo, style: const TextStyle(color: kText3, fontSize: 12)),
              ],
            ],
          ),
        ),
      ],
    ));
  }

  Widget _mainPage() {
    final multi = widget.sources.length > 1;
    MediaSourceInfo? cur;
    if (multi) {
      for (final s in widget.sources) {
        if (s.id == widget.sourceId) cur = s;
      }
      cur ??= widget.sources.first;
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          _navRow('Speed', _rateLabel(widget.rate), () => setState(() => _page = 'speed')),
          _navRow('Sleep timer', _sleepLabel(widget.sleepMin), () => setState(() => _page = 'sleep')),
          _divider(),
          _navRow('Video', widget.fill ? 'Fill screen' : 'Original', () => setState(() => _page = 'video')),
          if (multi && cur != null)
            _navRow('Version', _versionLabel(cur), () => setState(() => _page = 'version')),
          _navRow('Quality', 'Direct Play', () => setState(() => _page = 'quality')),
          ...[
            _divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 12, 8),
              child: Row(
                children: [
                  const Expanded(
                      child: Text('Diagnostics', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                  Switch(value: widget.diag, onChanged: widget.onDiag),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    switch (_page) {
      case 'speed':
        body = _optionsPage<double>(
            'Speed', widget.rate, [for (final r in _rates) (r, _rateLabel(r))], widget.onRate);
        break;
      case 'sleep':
        body = _optionsPage<int>('Sleep timer', widget.sleepMin,
            [for (final m in const [0, 15, 30, 60]) (m, _sleepLabel(m))], widget.onSleep);
        break;
      case 'video':
        body = _optionsPage<bool>('Video', widget.fill,
            const [(false, 'Original'), (true, 'Fill screen')], widget.onFill);
        break;
      case 'version':
        body = _optionsPage<String>(
            'Version',
            widget.sourceId ?? (widget.sources.isEmpty ? '' : widget.sources.first.id),
            [for (final s in widget.sources) (s.id, _versionLabel(s))],
            widget.onSource);
        break;
      case 'quality':
        body = _qualityPage();
        break;
      default:
        body = _mainPage();
    }
    return PanelShell(width: 380, child: body);
  }
}

// ------------------------------------------------------------------ episodes

class EpisodesPanel extends StatefulWidget {
  /// Every episode of the show in watching order, null while loading.
  final List<Item>? episodes;
  final bool failed;
  final VoidCallback onRetry;
  final String currentId;
  final ValueChanged<Item> onPick;
  const EpisodesPanel({
    super.key,
    required this.episodes,
    this.failed = false,
    required this.onRetry,
    required this.currentId,
    required this.onPick,
  });

  @override
  State<EpisodesPanel> createState() => _EpisodesPanelState();
}

class _EpisodesPanelState extends State<EpisodesPanel> {
  static const double _extent = 104, _bottom = 10;
  String? _picked; // the season chosen here, null = the one that is playing

  @override
  void didUpdateWidget(EpisodesPanel old) {
    super.didUpdateWidget(old);
    if (old.currentId != widget.currentId) _picked = null;
  }

  Widget _seasonButton(List<SeasonGroup> seasons, SeasonGroup shown) {
    final label = Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 10),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kText1, width: 2))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: Text(shown.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
        if (seasons.length > 1) ...[
          const SizedBox(width: 6),
          const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
        ],
      ]),
    );
    if (seasons.length < 2) return label;
    return PopupMenuButton<String>(
      tooltip: 'Choose a season',
      position: PopupMenuPosition.under,
      color: kSurface,
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadius),
        side: const BorderSide(color: kLine),
      ),
      initialValue: shown.id,
      onSelected: (id) => setState(() => _picked = id),
      itemBuilder: (_) => [
        for (final s in seasons)
          PopupMenuItem(
            value: s.id,
            child: Row(children: [
              SizedBox(width: 30, child: s.id == shown.id ? const Icon(Icons.check_rounded, size: 20) : null),
              Expanded(
                child: Text(s.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
      ],
      child: label,
    );
  }

  @override
  Widget build(BuildContext context) {
    final seasons = bySeason(widget.episodes ?? const []);
    if (seasons.isEmpty) {
      return PanelShell(
        width: 470,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _panelTitle('Episodes'),
          Expanded( // same height as the list, so nothing jumps when it arrives
            child: Center(
              child: widget.episodes != null
                  ? const Text('No episodes found', style: TextStyle(color: kText3))
                  : widget.failed
                      ? OutlinedButton(onPressed: widget.onRetry, child: const Text('Couldn’t load. Try again'))
                      : const CircularProgressIndicator(),
            ),
          ),
        ]),
      );
    }
    final playing = seasons.firstWhere((s) => s.episodes.any((e) => e.id == widget.currentId),
        orElse: () => seasons.first);
    final shown = seasons.firstWhere((s) => s.id == _picked, orElse: () => playing);
    return PanelShell(
      width: 470,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _seasonButton(seasons, shown),
          Expanded(
            child: LayoutBuilder(builder: (_, box) {
              // open on the playing episode, but never past the end of a short list
              final at = (shown.episodes.indexWhere((e) => e.id == widget.currentId) - 1) * _extent;
              final end = shown.episodes.length * _extent + _bottom - box.maxHeight;
              return _EpisodeList(
                key: ValueKey(shown.id),
                start: math.max(0, math.min(at, end)),
                extent: _extent,
                bottom: _bottom,
                episodes: shown.episodes,
                currentId: widget.currentId,
                onPick: widget.onPick,
              );
            }),
          ),
        ],
      ),
    );
  }
}

/// One season's episodes. Keyed by season, so each season gets its own scroll position.
class _EpisodeList extends StatefulWidget {
  final double start, extent, bottom;
  final List<Item> episodes;
  final String currentId;
  final ValueChanged<Item> onPick;
  const _EpisodeList({
    super.key,
    required this.start,
    required this.extent,
    required this.bottom,
    required this.episodes,
    required this.currentId,
    required this.onPick,
  });

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  late final _sc = ScrollController(initialScrollOffset: widget.start);

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
        controller: _sc,
        itemExtent: widget.extent,
        padding: EdgeInsets.only(bottom: widget.bottom),
        itemCount: widget.episodes.length,
        itemBuilder: (_, i) => _row(widget.episodes[i]),
      );

  Widget _row(Item e) {
    final cur = e.id == widget.currentId;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Material(
        color: cur ? Colors.white12 : Colors.transparent,
        borderRadius: BorderRadius.circular(kRadiusControl),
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
                          serverImage(api.imageUrl(e.id, h: 200),
                              fit: BoxFit.cover,
                              cacheWidth: 300,
                              errorBuilder: (_, __, ___) => const SizedBox()),
                        if (e.progress != null)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: LinearProgressIndicator(value: e.progress, minHeight: 3),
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
                      Text(e.episodeNo == null ? e.name : 'E${e.episodeNo} · ${e.name}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text(
                        cur ? 'Playing' : (e.runtimeTicks != null ? fmtRuntime(e.runtime) : ''),
                        style: TextStyle(fontSize: 12, color: cur ? kAccentText : kText3),
                      ),
                    ],
                  ),
                ),
                if (e.played && !cur) const Icon(Icons.check_circle, size: 18, color: kText3),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
