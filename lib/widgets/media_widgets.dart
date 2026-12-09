import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../screens/detail_screen.dart';
import '../screens/list_screen.dart';
import '../theme.dart';

/// Bumped when you come back from browsing or playing, so Home refreshes.
final ValueNotifier<int> libraryChanged = ValueNotifier<int>(0);

String fmt(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '${d.inMinutes}:$s';
}

void openItem(BuildContext context, Item item) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => item.isPlayable ? DetailScreen(item: item) : ListScreen(parent: item),
    ),
  ).then((_) => libraryChanged.value++);
}

class PosterCard extends StatefulWidget {
  final Item item;
  final double width;
  const PosterCard({super.key, required this.item, this.width = 130});

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final w = item.isWide ? widget.width * 1.75 : widget.width;
    return SizedBox(
      width: w,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => openItem(context, item),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedScale(
                scale: _hover ? 1.04 : 1.0,
                duration: const Duration(milliseconds: 150),
                child: AspectRatio(
                  aspectRatio: item.isWide ? 16 / 9 : 2 / 3,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: _hover
                          ? [BoxShadow(color: kAccent.withAlpha(90), blurRadius: 18)]
                          : const [],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(color: kSurface),
                          if (item.hasPrimary)
                            Image.network(
                              api.imageUrl(item.id),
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
                                decoration: const BoxDecoration(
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
              if (item.subtitle.isNotEmpty)
                Text(item.subtitle,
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
  const ItemRow({super.key, required this.title, required this.loader, this.wide = false});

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

  Widget _skeleton() {
    final h = widget.wide ? 190.0 : 270.0;
    final cw = widget.wide ? 227.0 : 130.0;
    final ch = widget.wide ? 128.0 : 195.0;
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
                    color: kSurface, borderRadius: BorderRadius.circular(12)),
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
        final allWide = items.every((i) => i.isWide);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(),
            MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: SizedBox(
                height: allWide ? 190 : 270,
                child: Stack(
                  children: [
                    ListView.separated(
                      controller: _sc,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (_, i) => PosterCard(item: items[i]),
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
