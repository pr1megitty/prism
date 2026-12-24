import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../disk_cache.dart';
import 'series_screen.dart';
import '../player/labels.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'player_screen.dart';

class DetailScreen extends StatefulWidget {
  final Item item;
  const DetailScreen({super.key, required this.item});
  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  late Item item = widget.item;
  late bool _fav = item.isFavorite;
  late bool _played = item.played;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final i = await api.item(widget.item.id);
      if (mounted) {
        setState(() {
          item = i;
          _fav = i.isFavorite;
          _played = i.played;
        });
      }
    } catch (_) {}
  }

  Future<void> _play(Duration start) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => PlayerScreen(item: item, start: start)));
    _refresh();
  }

  void _failed(Object e) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
  }

  Future<void> _toggleFav() async {
    final next = !_fav;
    setState(() => _fav = next);
    try {
      await api.setFavorite(item.id, next);
    } catch (e) {
      if (mounted) {
        setState(() => _fav = !next);
        _failed(e);
      }
    }
  }

  Future<void> _togglePlayed() async {
    final next = !_played;
    setState(() => _played = next);
    try {
      await api.setPlayed(item.id, next);
      libraryChanged.value++;
    } catch (e) {
      if (mounted) {
        setState(() => _played = !next);
        _failed(e);
      }
    }
  }

  Future<void> _openSeries() async {
    final id = item.seriesId;
    if (id == null) return;
    try {
      final s = await api.item(id);
      if (mounted) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => SeriesScreen(item: s)));
      }
    } catch (e) {
      if (mounted) _failed(e);
    }
  }

  // ------------------------------------------------------------------ pieces

  String? _backdropUrl() {
    final owner = item.backdropOwnerId;
    if (owner != null) return api.imageUrl(owner, type: 'Backdrop', h: 1000);
    if (item.hasPrimary) return api.imageUrl(item.id, h: 800);
    return null;
  }

  Widget _chip(String text, {bool outlined = false, Color? color}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: outlined ? null : Colors.white12,
          border: outlined ? Border.all(color: kText3) : null,
          borderRadius: BorderRadius.circular(outlined ? 3 : 20),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w600, color: color ?? kText2)),
      );

  Widget _meta() {
    final video = item.streams.where((s) => s.type == 'Video').toList();
    final res = video.isEmpty ? '' : resolutionLabel(video.first.width, video.first.height);
    final hdr = video.isNotEmpty &&
        (video.first.videoRange ?? '').isNotEmpty &&
        video.first.videoRange != 'SDR';
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (item.year != null)
          Text('${item.year}', style: const TextStyle(color: kText2, fontSize: 15)),
        if (item.officialRating != null) _chip(item.officialRating!, outlined: true),
        if (item.runtimeTicks != null)
          Text(fmtRuntime(item.runtime), style: const TextStyle(color: kText2, fontSize: 15)),
        if (item.runtimeTicks != null && item.runtime > item.resumePosition)
          _EndsAt(item.runtime - item.resumePosition),
        if (item.communityRating != null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.star_rounded, size: 18, color: Color(0xFFFFC857)),
            const SizedBox(width: 3),
            Text(item.communityRating!.toStringAsFixed(1),
                style: const TextStyle(color: kText2, fontSize: 15)),
          ]),
        if (res.isNotEmpty) _chip(res),
        if (hdr) _chip(video.first.videoRange!),
      ],
    );
  }

  Widget _buttons() {
    final resume = item.resumePosition;
    final canResume = resume > const Duration(seconds: 10);
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: () => _play(canResume ? resume : Duration.zero),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(canResume ? 'Resume from ${fmt(resume)}' : 'Play'),
          style: FilledButton.styleFrom(minimumSize: const Size(170, 48)),
        ),
        if (canResume)
          OutlinedButton(
            onPressed: () => _play(Duration.zero),
            style: OutlinedButton.styleFrom(minimumSize: const Size(120, 48)),
            child: const Text('Start over'),
          ),
        IconButton.filledTonal(
          tooltip: _played ? 'Mark as unwatched' : 'Mark as watched',
          onPressed: _togglePlayed,
          icon: Icon(_played ? Icons.check_circle : Icons.check_circle_outline,
              color: _played ? kAccentText : null),
          style: IconButton.styleFrom(minimumSize: const Size(48, 48), backgroundColor: Colors.white.withValues(alpha: 0.12), foregroundColor: kText1),
        ),
        IconButton.filledTonal(
          tooltip: _fav ? 'Remove from favourites' : 'Add to favourites',
          onPressed: _toggleFav,
          icon: Icon(_fav ? Icons.favorite : Icons.favorite_border,
              color: kText1),
          style: IconButton.styleFrom(minimumSize: const Size(48, 48), backgroundColor: Colors.white.withValues(alpha: 0.12), foregroundColor: kText1),
        ),
        if (item.type == 'Episode' && item.seriesId != null)
          TextButton.icon(
            onPressed: _openSeries,
            icon: const Icon(Icons.video_library_outlined, size: 18),
            label: const Text('All episodes'),
          ),
      ],
    );
  }

  Widget _info({required bool wide}) {
    final isEp = item.type == 'Episode';
    final kicker = isEp
        ? [
            (item.seriesName ?? '').toUpperCase(),
            if (item.seasonNo != null) 'SEASON ${item.seasonNo}',
            if (item.episodeNo != null) 'EPISODE ${item.episodeNo}',
          ].where((e) => e.isNotEmpty).join('  ·  ')
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (kicker != null && kicker.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(kicker,
                style: TextStyle(
                    color: kAccentLight, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.66)),
          ),
        Text(item.name,
            style: display(wide ? 48 : 34, weight: 780, width: 80, height: 1.0)
                .copyWith(shadows: const [Shadow(color: Colors.black54, blurRadius: 12)])),
        if (item.tagline != null && item.tagline!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(item.tagline!,
                style: const TextStyle(
                    color: kText2, fontStyle: FontStyle.italic, fontSize: 15)),
          ),
        const SizedBox(height: 12),
        _meta(),
        if (item.genres.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final g in item.genres.take(5)) _chip(g)]),
        ],
        const SizedBox(height: 20),
        _buttons(),
        if ((item.overview ?? '').isNotEmpty) ...[
          const SizedBox(height: 20),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Text(item.overview!,
                maxLines: wide ? 5 : null,
                overflow: wide ? TextOverflow.ellipsis : null,
                style: const TextStyle(height: 1.5, color: kText2, fontSize: 15)),
          ),
        ],
      ],
    );
  }

  Widget _posterBlock() {
    final isEp = item.type == 'Episode';
    final w = isEp ? 320.0 : 210.0;
    return Container(
      width: w,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kRadiusArt),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 28, offset: Offset(0, 12))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kRadiusArt),
        child: AspectRatio(
          aspectRatio: isEp ? 16 / 9 : 2 / 3,
          child: item.hasPrimary
              ? serverImage(api.imageUrl(item.id, h: 600),
                  fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: kSurface))
              : Container(color: kSurface),
        ),
      ),
    );
  }

  Widget _header(Size size, bool wide) {
    final h = wide ? math.max(480.0, math.min(size.height * 0.66, 600.0)) : size.width * 9 / 16;
    final url = _backdropUrl();
    return SizedBox(
      height: h,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: kSurface),
          if (url != null)
            serverImage(url,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.35),
                errorBuilder: (_, __, ___) => const SizedBox()),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [kBg.withAlpha(wide ? 235 : 60), kBg.withAlpha(wide ? 130 : 0), Colors.transparent],
                stops: const [0, 0.55, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black38, Colors.transparent, kBg],
                stops: [0, 0.4, 1],
              ),
            ),
          ),
          if (wide)
            Padding(
              padding: const EdgeInsets.fromLTRB(56, 0, 56, 30),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _posterBlock(),
                  const SizedBox(width: 36),
                  Expanded(
                    child: SingleChildScrollView(
                      reverse: true,
                      physics: const NeverScrollableScrollPhysics(),
                      child: _info(wide: true),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String t, double pad) => Padding(
        padding: EdgeInsets.fromLTRB(pad, 28, pad, 12),
        child: Text(t, style: T.section),
      );

  Widget _mediaInfo(double pad) {
    final video = item.streams.where((s) => s.type == 'Video').toList();
    final audio = item.streams.where((s) => s.type == 'Audio').toList();
    final subs = item.streams.where((s) => s.type == 'Subtitle').toList();
    if (video.isEmpty && audio.isEmpty) return const SizedBox.shrink();

    String videoLine() {
      final v = video.first;
      return [
        codecName(v.codec),
        if (v.width != null && v.height != null) '${v.width}×${v.height}',
        if ((v.videoRange ?? '').isNotEmpty && v.videoRange != 'SDR') v.videoRange!,
      ].where((e) => e.isNotEmpty).join(' · ');
    }

    final langs = <String>{for (final s in subs) langName(s.language)}.toList();
    Widget line(IconData icon, String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: kText3),
              const SizedBox(width: 12),
              SizedBox(
                  width: 84,
                  child: Text(label, style: const TextStyle(color: kText3))),
              Expanded(child: Text(value, style: const TextStyle(height: 1.4))),
            ],
          ),
        );

    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 0, pad, 0),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(kRadius)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (video.isNotEmpty) line(Icons.movie_filter_outlined, 'Video', videoLine()),
            if (audio.isNotEmpty)
              line(
                Icons.graphic_eq,
                'Audio',
                '${audio.take(3).map(audioStreamLabel).join('\n')}'
                    '${audio.length > 3 ? '\n+${audio.length - 3} more' : ''}',
              ),
            line(
              Icons.subtitles_outlined,
              'Subtitles',
              subs.isEmpty
                  ? 'None'
                  : '${langs.take(5).join(', ')}${langs.length > 5 ? ' +${langs.length - 5}' : ''}',
            ),
            const SizedBox(height: 4),
            const Row(
              children: [
                Icon(Icons.bolt, size: 16, color: kDirect),
                SizedBox(width: 6),
                Text('Plays directly. No transcoding.',
                    style: TextStyle(color: kDirect, fontSize: 13)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _cast(double pad) {
    final cast = item.people.where((p) => p.type == 'Actor' || p.type == 'GuestStar').take(20).toList();
    if (cast.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Cast', pad),
        SizedBox(
          height: 170,
          child: ListView.separated(
            padding: EdgeInsets.symmetric(horizontal: pad),
            scrollDirection: Axis.horizontal,
            itemCount: cast.length,
            separatorBuilder: (_, __) => const SizedBox(width: 18),
            itemBuilder: (_, i) {
              final p = cast[i];
              return SizedBox(
                width: 100,
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 44,
                      backgroundColor: kSurface,
                      backgroundImage: p.hasImage ? NetworkImage(api.personImageUrl(p.id)) : null,
                      child: p.hasImage
                          ? null
                          : const Icon(Icons.person, size: 36, color: Colors.white24),
                    ),
                    const SizedBox(height: 8),
                    Text(p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    if ((p.role ?? '').isNotEmpty)
                      Text(p.role!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 11.5, color: kText3)),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final wide = size.width >= 900;
    final pad = wide ? 56.0 : gutter(context);

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: overlayBar(context),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(size, wide),
            if (!wide)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 4, pad, 0),
                child: _info(wide: false),
              ),
            if (item.streams.isNotEmpty) ...[
              _sectionTitle('Media info', pad),
              _mediaInfo(pad),
            ],
            _cast(pad),
            if (item.type == 'Episode' && item.seasonId != null)
              ItemRow(
                key: ValueKey('season-${item.seasonId}'),
                title: 'More from this season',
                loader: () => api.children(item.seasonId!),
                wide: true,
              )
            else if (item.type == 'Movie')
              ItemRow(
                key: ValueKey('similar-${item.id}'),
                title: 'More like this',
                loader: () => api.similar(item.id),
              ),
            const SizedBox(height: 48),
          ],
        ),
      ),
    );
  }
}

/// "Ends at 10:42 PM": now plus what is left to watch, in the device's 12/24-hour format.
/// Ticks every 30 s so it stays right while the page is open.
class _EndsAt extends StatefulWidget {
  final Duration left;
  const _EndsAt(this.left);
  @override
  State<_EndsAt> createState() => _EndsAtState();
}

class _EndsAtState extends State<_EndsAt> {
  late final Timer _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final end = TimeOfDay.fromDateTime(DateTime.now().add(widget.left));
    final text = MaterialLocalizations.of(context).formatTimeOfDay(end,
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
    return Text('Ends at $text', style: const TextStyle(color: kText2, fontSize: 15));
  }
}
