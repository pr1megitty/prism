import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'seerr_client.dart';

typedef StatusInfo = ({String label, Color color});

StatusInfo? mediaStatusInfo(int s) {
  switch (s) {
    case 5:
      return (label: 'Available', color: Colors.greenAccent);
    case 4:
      return (label: 'Partly available', color: Colors.tealAccent);
    case 3:
      return (label: 'Processing', color: Colors.amberAccent);
    case 2:
      return (label: 'Requested', color: Colors.amberAccent);
    default:
      return null;
  }
}

StatusInfo requestStatusInfo(SeerrRequest r) {
  if (r.status == 3) return (label: 'Declined', color: Colors.redAccent);
  if (r.status == 4) return (label: 'Failed', color: Colors.redAccent);
  if (r.mediaStatus == 5) return (label: 'Available', color: Colors.greenAccent);
  if (r.mediaStatus == 4) return (label: 'Partly available', color: Colors.tealAccent);
  if (r.status == 1) return (label: 'Pending approval', color: Colors.amberAccent);
  return (label: 'Approved', color: Colors.lightBlueAccent);
}

Widget statusChip(String label, Color c, {bool solid = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: solid ? Colors.black87 : c.withAlpha(35),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label,
          style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w700)),
    );

/// Poster card for a Seerr result, with an availability badge.
class SeerrCard extends StatefulWidget {
  final SeerrItem item;
  final double width;
  const SeerrCard({super.key, required this.item, this.width = 130});

  @override
  State<SeerrCard> createState() => _SeerrCardState();
}

class _SeerrCardState extends State<SeerrCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final st = mediaStatusInfo(it.status);
    final poster = it.poster();
    return SizedBox(
      width: widget.width,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => showSeerrDetail(context, it),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedScale(
                scale: _hover ? 1.04 : 1.0,
                duration: const Duration(milliseconds: 150),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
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
                          if (poster != null)
                            Image.network(poster,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                errorBuilder: (_, __, ___) => const SizedBox())
                          else
                            const Center(
                                child: Icon(Icons.movie_outlined,
                                    color: Colors.white24, size: 36)),
                          if (st != null)
                            Positioned(
                                top: 6, left: 6, child: statusChip(st.label, st.color, solid: true)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(it.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              Text(
                [if (it.year != null) '${it.year}', it.mediaType == 'tv' ? 'Series' : 'Movie']
                    .join('  ·  '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A horizontal row of Seerr results.
class SeerrRow extends StatefulWidget {
  final String title;
  final Future<List<SeerrItem>> Function() loader;
  const SeerrRow({super.key, required this.title, required this.loader});

  @override
  State<SeerrRow> createState() => _SeerrRowState();
}

class _SeerrRowState extends State<SeerrRow> {
  late final Future<List<SeerrItem>> _f = widget.loader();
  final ScrollController _sc = ScrollController();
  bool _hover = false;

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _scrollBy(double dir) {
    if (!_sc.hasClients) return;
    _sc.animateTo(
      (_sc.offset + _sc.position.viewportDimension * 0.8 * dir)
          .clamp(0.0, _sc.position.maxScrollExtent),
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

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<SeerrItem>>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _title(),
            const SizedBox(height: 270),
          ]);
        }
        if (snap.hasError) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _title(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text('${snap.error}'.replaceFirst('Exception: ', ''),
                  style: const TextStyle(color: Colors.white54)),
            ),
          ]);
        }
        final items = snap.data ?? const <SeerrItem>[];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(),
            MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: SizedBox(
                height: 270,
                child: Stack(
                  children: [
                    ListView.separated(
                      controller: _sc,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (_, i) => SeerrCard(item: items[i]),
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

/// Details of a Seerr title, with a Request button (or Play when it is already in the library).
Future<void> showSeerrDetail(BuildContext context, SeerrItem item) {
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: kSurface,
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
        child: _SeerrDetail(item: item, parentContext: context),
      ),
    ),
  );
}

class _SeerrDetail extends StatefulWidget {
  final SeerrItem item;
  final BuildContext parentContext;
  const _SeerrDetail({required this.item, required this.parentContext});

  @override
  State<_SeerrDetail> createState() => _SeerrDetailState();
}

class _SeerrDetailState extends State<_SeerrDetail> {
  late final Future<SeerrItem> _f =
      seerr.details(widget.item.mediaType, widget.item.id, fresh: true);
  Set<int> _sel = {};
  bool _selReady = false;
  bool _busy = false;
  String? _error;

  Future<void> _request(SeerrItem it) async {
    if (it.mediaType == 'tv' && it.seasons.isNotEmpty && _sel.isEmpty) {
      setState(() => _error = 'Pick at least one season');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await seerr.request(
        it.mediaType,
        it.id,
        seasons: it.mediaType == 'tv' && it.seasons.isNotEmpty ? (_sel.toList()..sort()) : null,
      );
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.maybeOf(widget.parentContext)
          ?.showSnackBar(SnackBar(content: Text('Requested ${it.title}')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e'.replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  Future<void> _play(SeerrItem it) async {
    final nav = Navigator.of(context);
    final parent = widget.parentContext;
    try {
      final jf = await api.item(it.jellyfinMediaId!);
      nav.pop();
      if (parent.mounted) openItem(parent, jf);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not open it in your library yet. Try again after the next library scan.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<SeerrItem>(
      future: _f,
      builder: (context, snap) {
        final it = snap.data ?? widget.item;
        if (snap.hasData && !_selReady) {
          _sel = {...it.seasons};
          _selReady = true;
        }
        final loading = snap.connectionState != ConnectionState.done;
        final blocked = it.status == 2 || it.status == 3 || it.status == 5;
        final canPlay = it.status == 5 && it.jellyfinMediaId != null;
        final st = mediaStatusInfo(it.status);
        final img = it.backdrop() ?? it.poster(w: 500);
        final meta = [
          if (it.year != null) '${it.year}',
          it.mediaType == 'tv' ? 'Series' : 'Movie',
        ].join('  ·  ');

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(color: kBg),
                        if (img != null)
                          Image.network(img,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox()),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, kSurface],
                              stops: [0.5, 1],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: IconButton(
                      style: IconButton.styleFrom(backgroundColor: Colors.black54),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(it.title,
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(meta, style: const TextStyle(color: Colors.white60)),
                    if (st != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Align(
                            alignment: Alignment.centerLeft,
                            child: statusChip(st.label, st.color)),
                      ),
                    if (loading)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    const SizedBox(height: 14),
                    Text(
                      (it.overview ?? '').isEmpty ? 'No description available.' : it.overview!,
                      style: const TextStyle(height: 1.5, color: Colors.white70),
                    ),
                    if (it.mediaType == 'tv' && it.seasons.isNotEmpty && !blocked) ...[
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          const Text('Seasons',
                              style: TextStyle(fontWeight: FontWeight.w700)),
                          const Spacer(),
                          TextButton(
                            onPressed: () => setState(() => _sel =
                                _sel.length == it.seasons.length ? {} : {...it.seasons}),
                            child: Text(_sel.length == it.seasons.length ? 'None' : 'All'),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final s in it.seasons)
                            FilterChip(
                              label: Text('Season $s'),
                              selected: _sel.contains(s),
                              onSelected: (v) => setState(() {
                                if (v) {
                                  _sel.add(s);
                                } else {
                                  _sel.remove(s);
                                }
                              }),
                            ),
                        ],
                      ),
                    ],
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                      ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        if (canPlay)
                          FilledButton.icon(
                            onPressed: () => _play(it),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Play in Prism'),
                            style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
                          ),
                        if (!blocked)
                          FilledButton.icon(
                            onPressed: _busy || loading ? null : () => _request(it),
                            icon: _busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.add),
                            label: Text(it.status == 4 ? 'Request the rest' : 'Request'),
                            style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
                          ),
                        if (blocked && !canPlay)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text('Already requested',
                                style: TextStyle(color: Colors.white54)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Admin dialog: saves the Seerr address on the Jellyfin server for everyone.
Future<void> showSeerrServerDialog(BuildContext context) async {
  final c = TextEditingController(text: seerr.baseUrl ?? '');
  String? error;
  var busy = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('Seerr server'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Saved on your Jellyfin server, so everyone who signs in to Prism gets Requests automatically. '
                'Each person is signed in to Seerr with their own Jellyfin account. No API key is shared.',
                style: TextStyle(color: Colors.white60, height: 1.4, fontSize: 13),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: c,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                    labelText: 'Seerr address', hintText: 'https://seerr.example.com'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(error!, style: const TextStyle(color: Colors.redAccent)),
                ),
            ],
          ),
        ),
        actions: [
          if (seerr.configured)
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      setS(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        await api.setServerSeerrUrl(null);
                        await seerr.setUrl(null);
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        setS(() {
                          busy = false;
                          error = '$e'.replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: const Text('Remove'),
            ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    setS(() {
                      busy = true;
                      error = null;
                    });
                    try {
                      final version = await seerr.test(c.text);
                      final url = seerr.normalizeUrl(c.text)!;
                      await api.setServerSeerrUrl(url);
                      await seerr.setUrl(url);
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
                            content: Text('Seerr $version saved for everyone on this server')));
                      }
                    } catch (e) {
                      setS(() {
                        busy = false;
                        error = '$e'.replaceFirst('Exception: ', '');
                      });
                    }
                  },
            child: busy
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
