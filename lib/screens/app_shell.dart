import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'leaderboard_screen.dart';
import 'list_screen.dart';
import 'requests_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _index = 0;
  DateTime? _left; // when the app went to the background

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from another app: reload Home so progress made elsewhere (Jellyfin Web, other apps) shows.
  // The 10 s gap keeps a quick window switch on desktop from reloading every time.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final away = _left == null ? Duration.zero : DateTime.now().difference(_left!);
      _left = null;
      if (away.inSeconds >= 10 && _index == 0 && (ModalRoute.of(context)?.isCurrent ?? true)) {
        libraryChanged.value++;
      }
    } else {
      _left ??= DateTime.now();
    }
  }

  void _select(int i) {
    setState(() => _index = i);
    shellTab.value = i;
    if (i == 0) libraryChanged.value++; // tapping Home reloads it
  }
  final GlobalKey<ScaffoldState> _scaffold = GlobalKey<ScaffoldState>();
  late final Future<List<Item>> _views = api.views();
  final List<Widget> _pages = const [HomeScreen(), SearchScreen(), RequestsScreen(), LeaderboardScreen(tab: 3), HistoryScreen(), SettingsScreen()];

  @override
  Widget build(BuildContext context) {
    // The theme's page background (solid, gradient or glow) sits behind every main tab.
    return DecoratedBox(
      decoration: pageBackground(),
      child: Theme(
        data: Theme.of(context).copyWith(scaffoldBackgroundColor: Colors.transparent),
        child: _shell(context),
      ),
    );
  }


  IconData _icon(String? t) => switch (t) {
        'movies' => Icons.movie_outlined,
        'tvshows' => Icons.tv,
        'boxsets' => Icons.collections_bookmark_outlined,
        'music' => Icons.music_note,
        _ => Icons.video_library_outlined,
      };

  Widget _drawer(BuildContext context) {
    void go(Widget w) {
      Navigator.pop(context);
      Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    }

    return Drawer(
      // only as wide as its labels need: the default 304 dp left a dead band on phones
      width: MediaQuery.sizeOf(context).shortestSide < 600 ? 232 : 280,
      child: SafeArea(
        child: ListTileTheme.merge(
          visualDensity: VisualDensity.compact,
          minLeadingWidth: 24,
          child: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset('assets/logo.png', width: 36, height: 36),
                ),
                const SizedBox(width: 12),
                const Text('PR1ME', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ]),
            ),
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: const Text('Home'),
              onTap: () {
                Navigator.pop(context);
                _select(0);
              },
            ),
            ListTile(
              leading: const Icon(Icons.favorite_border),
              title: const Text('Favorites'),
              onTap: () => go(const ListScreen.favorites()),
            ),
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text('Libraries', style: TextStyle(color: Colors.white54, fontSize: 12)),
            ),
            FutureBuilder<List<Item>>(
              future: _views,
              builder: (_, snap) => Column(children: [
                for (final v in snap.data ?? const <Item>[])
                  ListTile(
                    leading: Icon(_icon(v.collectionType)),
                    title: Text(v.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => go(ListScreen(parent: v)),
                  ),
              ]),
            ),
          ],
          ),
        ),
      ),
    );
  }

  Widget _shell(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 800;
    final body = IndexedStack(index: _index, children: _pages);

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _select,
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset('assets/logo.png', width: 44, height: 44),
                ),
              ),
              destinations: const [
                NavigationRailDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home),
                    label: Text('Home')),
                NavigationRailDestination(
                    icon: Icon(Icons.search), label: Text('Search')),
                NavigationRailDestination(
                    icon: Icon(Icons.add_circle_outline),
                    selectedIcon: Icon(Icons.add_circle),
                    label: Text('Requests')),
                NavigationRailDestination(
                    icon: Icon(Icons.emoji_events_outlined),
                    selectedIcon: Icon(Icons.emoji_events),
                    label: Text('Leaderboard')),
                NavigationRailDestination(
                    icon: Icon(Icons.history), label: Text('History')),
                NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: Text('Settings')),
              ],
            ),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      key: _scaffold,
      drawer: _drawer(context),
      body: SafeArea(
        bottom: false,
        child: Stack(children: [
          body,
          if (_index == 0)
            Positioned(
              left: 2,
              top: 2,
              // 32 dp visible disc tucked in the corner; the touch area stays 48 dp (padded)
              child: IconButton(
                tooltip: 'Menu',
                icon: const Icon(Icons.menu, size: 20),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black38,
                  fixedSize: const Size.square(32),
                  minimumSize: const Size.square(32),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                onPressed: () => _scaffold.currentState?.openDrawer(),
              ),
            ),
        ]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
          NavigationDestination(
              icon: Icon(Icons.add_circle_outline),
              selectedIcon: Icon(Icons.add_circle),
              label: 'Requests'),
          NavigationDestination(
              icon: Icon(Icons.emoji_events_outlined),
              selectedIcon: Icon(Icons.emoji_events),
              label: 'Top'),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
          NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Settings'),
        ],
      ),
    );
  }
}
