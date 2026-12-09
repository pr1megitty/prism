import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../widgets/media_widgets.dart';

class ListScreen extends StatefulWidget {
  final Item parent;
  const ListScreen({super.key, required this.parent});
  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  late final Future<List<Item>> _f = api.children(widget.parent.id);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.parent.name)),
      body: FutureBuilder<List<Item>>(
        future: _f,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('${snap.error}'));
          final items = snap.data;
          if (items == null) return const Center(child: CircularProgressIndicator());
          if (items.isEmpty) return const Center(child: Text('Nothing here'));

          if (items.first.type == 'Episode') {
            return ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              itemBuilder: (_, i) {
                final e = items[i];
                return ListTile(
                  onTap: () => openItem(context, e),
                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  leading: SizedBox(
                    width: 130,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: e.hasPrimary
                            ? Image.network(api.imageUrl(e.id, h: 240), fit: BoxFit.cover)
                            : Container(color: Colors.white10),
                      ),
                    ),
                  ),
                  title: Text('${e.episodeNo ?? ''}. ${e.name}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(e.overview ?? '',
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: e.played ? const Icon(Icons.check_circle, size: 18) : null,
                );
              },
            );
          }

          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 170,
              childAspectRatio: 0.55,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: items.length,
            itemBuilder: (_, i) => PosterCard(item: items[i], width: 170),
          );
        },
      ),
    );
  }
}
