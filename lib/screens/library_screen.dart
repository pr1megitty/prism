import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'list_screen.dart';

/// The Library tab: Favourites and every library on the server (what the drawer used to hold).
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late Future<List<Item>> _views = api.views();

  void _retry() => setState(() => _views = api.views());

  @override
  Widget build(BuildContext context) {
    final g = gutter(context);
    // libraries are wide cards: two across on phones, more as the window grows
    final cardW = posterWidth(context) * 1.75;
    return SafeArea(
      bottom: false,
      child: FutureBuilder<List<Item>>(
        future: _views,
        initialData: api.kept('views'),
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Libraries didn’t load',
              message: friendlyError(snap.error!),
              onAction: _retry,
            );
          }
          final views = snap.data;
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(g, 24, g, 16),
                sliver: SliverToBoxAdapter(child: Text('Library', style: T.titleL)),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: g),
                sliver: SliverToBoxAdapter(
                  child: Material(
                    color: kSurface,
                    borderRadius: BorderRadius.circular(kRadius),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: const Icon(Icons.favorite_rounded, color: kText1),
                      title: const Text('Favourites'),
                      trailing: const Icon(Icons.chevron_right_rounded, color: kText3),
                      onTap: () => Navigator.push(
                              context, MaterialPageRoute(builder: (_) => const ListScreen.favorites()))
                          .then((_) => libraryChanged.value++),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(g, 28, g, 12),
                sliver: SliverToBoxAdapter(child: Text('Your libraries', style: T.section)),
              ),
              if (views == null)
                const SliverToBoxAdapter(
                  child: Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(g, 0, g, 40),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: cardW + 12,
                      mainAxisSpacing: 20,
                      crossAxisSpacing: 12,
                      // 16:9 picture plus the name and a little air
                      mainAxisExtent: (cardW * 9 / 16) + 44,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (_, i) => LayoutBuilder(
                        builder: (_, c) => PosterCard(item: views[i], width: c.maxWidth / 1.75, forceWide: true),
                      ),
                      childCount: views.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
