import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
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

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final i = await api.item(widget.item.id);
      if (mounted) setState(() => item = i);
    } catch (_) {}
  }

  Future<void> _play(Duration start) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => PlayerScreen(item: item, start: start)));
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    // Never taller than half the window, so the Play button is always on screen.
    final headerH = (size.width * 9 / 16).clamp(0.0, size.height * 0.5);

    final resume = item.resumePosition;
    final canResume = resume > const Duration(seconds: 10);
    final meta = [
      if (item.subtitle.isNotEmpty) item.subtitle,
      if (item.runtimeTicks != null) '${item.runtime.inMinutes} min',
    ].join('  ·  ');

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(backgroundColor: Colors.transparent),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: headerH,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: kSurface),
                  if (item.hasBackdrop || item.hasPrimary)
                    Image.network(
                      api.imageUrl(item.id,
                          type: item.hasBackdrop ? 'Backdrop' : 'Primary', h: 720),
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      errorBuilder: (_, __, ___) => const SizedBox(),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black38, Colors.transparent, kBg],
                        stops: [0, 0.4, 1],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.name,
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(meta, style: const TextStyle(color: Colors.white60)),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        FilledButton.icon(
                          onPressed: () => _play(canResume ? resume : Duration.zero),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(canResume ? 'Resume from ${fmt(resume)}' : 'Play'),
                          style: FilledButton.styleFrom(minimumSize: const Size(180, 52)),
                        ),
                        if (canResume)
                          OutlinedButton(
                            onPressed: () => _play(Duration.zero),
                            style: OutlinedButton.styleFrom(minimumSize: const Size(130, 52)),
                            child: const Text('Start over'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text(item.overview ?? '',
                        style: const TextStyle(height: 1.5, color: Colors.white70)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
