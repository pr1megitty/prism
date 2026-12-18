import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../screens/detail_screen.dart';
import '../screens/list_screen.dart';
import '../screens/series_screen.dart';
import '../theme.dart';

/// Bumped when you come back from browsing or playing, so Home refreshes.
final ValueNotifier<int> libraryChanged = ValueNotifier<int>(0);

/// Which main tab is showing (0 = Home). Lets animated parts rest while you are elsewhere.
final ValueNotifier<int> shellTab = ValueNotifier<int>(0);

String fmt(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '${d.inMinutes}:$s';
}

/// 1 h 55 min
String fmtRuntime(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

void openItem(BuildContext context, Item item) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => item.isPlayable
          ? DetailScreen(item: item)
          : (item.type == 'Series' || item.type == 'Season')
              ? SeriesScreen(item: item)
              : ListScreen(parent: item),
    ),
  ).then((_) => libraryChanged.value++);
}

class PosterCard extends StatefulWidget {
  final Item item;
  final double width;
  final VoidCallback? onLongPress;
  final bool showType; // show "2002 · Movie" under the title
  final bool forceWide; // 16:9 even for a movie (its backdrop), so a mixed row stays one height
  const PosterCard({
    super.key,
    required this.item,
    this.width = 130,
    this.onLongPress,
    this.showType = false,
    this.forceWide = false,
  });

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final wide = item.isWide || widget.forceWide;
    final w = wide ? widget.width * 1.75 : widget.width;
    // a movie shown wide uses its backdrop when it has one, not a cropped poster
    final backdrop = !item.isWide && wide ? item.backdropOwnerId : null;
    return SizedBox(
      width: w,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => openItem(context, item),
          onLongPress: widget.onLongPress,
          onSecondaryTap: widget.onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedScale(
                scale: _hover ? 1.04 : 1.0,
                duration: const Duration(milliseconds: 150),
                child: AspectRatio(
                  aspectRatio: wide ? 16 / 9 : 2 / 3,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(kRadius * 0.75),
                      boxShadow: _hover
                          ? [BoxShadow(color: kAccent.withAlpha(90), blurRadius: 18)]
                          : const [],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(kRadius * 0.75),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(color: kSurface),
                          if (backdrop != null || item.hasPrimary)
                            Image.network(
                              backdrop != null
                                  ? api.imageUrl(backdrop, type: 'Backdrop', h: 300)
                                  : api.imageUrl(item.id),
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, __, ___) => const SizedBox(),
                            )
                          else
                            const Center(
                                child: Icon(Icons.movie_outlined, color: Colors.white24, size: 36)),
                          if (_hover && item.isPlayable)
                            Center(
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: const BoxDecoration(
                                    color: Colors.black54, shape: BoxShape.circle),
                                child: const Icon(Icons.play_arrow_rounded, size: 34),
                              ),
                            ),
                          if (item.played)
                            Align(
                              alignment: Alignment.topRight,
                              child: Container(
                                margin: const EdgeInsets.all(6),
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                    color: kAccent, shape: BoxShape.circle),
                                child: const Icon(Icons.check, size: 12),
                              ),
                            ),
                          if (item.progress != null)
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: LinearProgressIndicator(value: item.progress, minHeight: 4),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              if (widget.showType || item.subtitle.isNotEmpty)
                Text(
                    widget.showType
                        ? [if (item.year != null) '${item.year}', item.typeLabel].join('  ·  ')
                        : item.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}

class ItemRow extends StatefulWidget {
  final String title;
  final Future<List<Item>> Function() loader;
  final bool wide; // only used for the loading placeholder size
  final bool removable; // press and hold offers "Remove from Continue watching"
  const ItemRow({
    super.key,
    required this.title,
    required this.loader,
    this.wide = false,
    this.removable = false,
  });

  @override
  State<ItemRow> createState() => _ItemRowState();
}

class _ItemRowState extends State<ItemRow> {
  late final Future<List<Item>> _f = widget.loader();
  final ScrollController _sc = ScrollController();
  bool _hover = false;

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _scrollBy(double dir) {
    if (!_sc.hasClients) return;
    final step = _sc.position.viewportDimension * 0.8 * dir;
    _sc.animateTo(
      (_sc.offset + step).clamp(0.0, _sc.position.maxScrollExtent),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Future<void> _confirmRemove(Item it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('Remove from Continue watching?'),
        content: Text(
          '"${it.type == 'Episode' ? (it.seriesName ?? it.name) : it.name}" will leave this row. '
          'It stays in your watch history.',
          style: const TextStyle(color: Colors.white70, height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api.removeFromResume(it.id);
      libraryChanged.value++;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
      }
    }
  }

  Widget _title() => Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
        child: Text(widget.title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      );

  Widget _arrow(bool left) => Positioned(
        top: 0,
        bottom: 0,
        left: left ? 6 : null,
        right: left ? null : 6,
        child: Center(
          child: AnimatedOpacity(
            opacity: _hover ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: IgnorePointer(
              ignoring: !_hover,
              child: IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: Colors.black87),
                onPressed: () => _scrollBy(left ? -1 : 1),
                icon: Icon(left ? Icons.chevron_left : Icons.chevron_right),
              ),
            ),
          ),
        ),
      );

  /// Exactly what a card needs: picture, gap, title and one line under it, list padding.
  double _rowHeight(bool wide) {
    final cw = 130 * phoneScale(context);
    final ts = MediaQuery.textScalerOf(context);
    final pic = wide ? cw * 1.75 * 9 / 16 : cw * 1.5;
    return pic + 8 + (ts.scale(13) + ts.scale(12)) * 1.4 + 16;
  }

  Widget _skeleton() {
    final k = phoneScale(context);
    final h = (widget.wide ? 190.0 : 270.0) * k;
    final cw = (widget.wide ? 227.0 : 130.0) * k;
    final ch = (widget.wide ? 128.0 : 195.0) * k;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(),
        SizedBox(
          height: h,
          child: ListView.separated(
            physics: const NeverScrollableScrollPhysics(),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            itemCount: 8,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, __) => Align(
              alignment: Alignment.topCenter,
              child: Container(
                width: cw,
                height: ch,
                decoration: BoxDecoration(
                    color: kSurface, borderRadius: BorderRadius.circular(kRadius * 0.75)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Item>>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return _skeleton();
        final items = snap.data;
        if (items == null || items.isEmpty) return const SizedBox.shrink();
        final allWide = widget.wide || items.every((i) => i.isWide);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(),
            MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: SizedBox(
                height: _rowHeight(allWide),
                child: Stack(
                  children: [
                    ListView.separated(
                      controller: _sc,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (_, i) => PosterCard(
                        item: items[i],
                        forceWide: widget.wide,
                        width: 130 * phoneScale(context),
                        onLongPress: widget.removable ? () => _confirmRemove(items[i]) : null,
                      ),
                    ),
                    _arrow(true),
                    _arrow(false),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
