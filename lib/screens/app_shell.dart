import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/jellyfin_api.dart';
import '../seerr/seerr_client.dart';
import '../server_config.dart';
import '../team/team_widgets.dart';
import '../team/watch_team.dart';
import '../theme.dart';
import '../update.dart';
import '../widgets/media_widgets.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'leaderboard_screen.dart';
import 'library_screen.dart';
import 'list_screen.dart';
import 'requests_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

/// Page indexes in the shell. Phones show five of them as tabs; the rail and sidebar show all seven.
abstract final class Pages {
  static const home = 0, search = 1, library = 2, requests = 3, leaderboard = 4, history = 5, settings = 6;
}

/// Opens a main page from anywhere (the Home avatar opens Settings).
final ValueNotifier<int?> shellGo = ValueNotifier<int?>(null);

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _Dest {
  final int page;
  final IconData icon, selected;
  final String label;
  const _Dest(this.page, this.icon, this.selected, this.label);
}

const _all = [
  _Dest(Pages.home, Icons.home_outlined, Icons.home_rounded, 'Home'),
  _Dest(Pages.search, Icons.search_rounded, Icons.search_rounded, 'Search'),
  _Dest(Pages.library, Icons.video_library_outlined, Icons.video_library_rounded, 'Library'),
  _Dest(Pages.requests, Icons.add_circle_outline_rounded, Icons.add_circle_rounded, 'Requests'),
  _Dest(Pages.leaderboard, Icons.emoji_events_outlined, Icons.emoji_events_rounded, 'Leaderboard'),
  _Dest(Pages.history, Icons.history_rounded, Icons.history_rounded, 'History'),
  _Dest(Pages.settings, Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
];
// History and Leaderboard are reached from Settings on phones and tablets.
final _phone = _all.where((d) => d.page != Pages.leaderboard && d.page != Pages.history).toList();

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _index = 0;
  final _opened = {Pages.home}; // tabs are built on their first visit, not all at launch
  DateTime? _left; // when the app went to the background
  bool _offerUpdate = true; // once each time the app is opened
  bool _updating = false; // they pressed Update: not again on coming back from the browser
  DateTime? _backAt; // Android: when back was pressed on the main screen

  /// Android: the first back press only warns, a second one within 2 s leaves the app.
  void _onBack(bool didPop, Object? _) {
    if (didPop) return;
    final now = DateTime.now();
    if (_backAt != null && now.difference(_backAt!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _backAt = now;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Press back again to exit'), duration: Duration(seconds: 2)));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    shellGo.addListener(_onGo);
    watchTeam.start();
    libraryChanged.addListener(_lookForTeams);
    serverConfigChanged.addListener(_update);
    seerr.syncServerConfig(); // Search shows Seerr results before the Requests tab was ever opened
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    shellGo.removeListener(_onGo);
    libraryChanged.removeListener(_lookForTeams);
    serverConfigChanged.removeListener(_update);
    super.dispose();
  }

  /// The plugin may be new on the server, or the first try failed: ask when Home reloads.
  void _lookForTeams() {
    if (!watchTeam.available) watchTeam.refresh();
  }

  /// The server settings were read, which Home does whenever it opens or reloads.
  Future<void> _update() async {
    final v = updateForMe;
    if (v == null || !_offerUpdate || _index != Pages.home) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return; // a film or page is open: next time
    _offerUpdate = false;
    _updating = await showUpdatePopup(context, v);
  }

  void _onGo() {
    final i = shellGo.value;
    if (i == null) return;
    shellGo.value = null;
    _select(i);
  }

  // Back from another app: reload Home so progress made elsewhere (Jellyfin Web, other apps) shows.
  // The 10 s gap keeps a quick window switch on desktop from reloading every time.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final away = _left == null ? Duration.zero : DateTime.now().difference(_left!);
      _left = null;
      // on a computer this is only a switch between windows
      if (away.inSeconds >= 10 && Platform.isAndroid) {
        _offerUpdate = !_updating;
        _updating = false;
      }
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

  late final Future<List<Item>> _views = api.views();
  final List<Widget> _pages = const [
    HomeScreen(),
    SearchScreen(),
    LibraryScreen(),
    RequestsScreen(),
    LeaderboardScreen(tab: Pages.leaderboard),
    HistoryScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    // The theme's page background (solid, gradient or glow) sits behind every main tab.
    return PopScope(
      canPop: !Platform.isAndroid,
      onPopInvokedWithResult: _onBack,
      child: DecoratedBox(
        decoration: pageBackground(),
        child: Theme(
          data: Theme.of(context).copyWith(scaffoldBackgroundColor: Colors.transparent),
          child: _shell(context),
        ),
      ),
    );
  }

  Widget _shell(BuildContext context) {
    final cls = sizeClass(context);
    // On a phone-width window, History and Leaderboard are not tabs: show Settings instead.
    var index = _index;
    if (!isWide(context) && (index == Pages.history || index == Pages.leaderboard)) index = Pages.settings;
    _opened.add(index);
    final body = Stack(children: [
      IndexedStack(index: index, children: [
        // Hidden tabs stay alive but their animations pause: a spinner on an unseen tab
        // would otherwise redraw the app every frame and make Home's scrolling stutter.
        for (var i = 0; i < _pages.length; i++)
          if (_opened.contains(i))
            TickerMode(enabled: i == index, child: _pages[i])
          else
            const SizedBox.shrink(),
      ]),
      if (index == Pages.home)
        Positioned(
          top: MediaQuery.paddingOf(context).top + 10,
          right: gutter(context) - 6,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const TeamButton(),
            UserAvatar(onTap: () => _select(Pages.settings)),
          ]),
        ),
    ]);

    if (cls == SizeClass.expanded || cls == SizeClass.large) {
      return Scaffold(
        body: Row(children: [
          _SideNav(
            expanded: cls == SizeClass.large,
            selected: index,
            onSelect: _select,
            views: _views,
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: _BottomBar(selected: index, onSelect: _select),
    );
  }
}

/// Five tabs on phones and tablets: white icon and label when active, a 2 px accent mark above.
class _BottomBar extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelect;
  const _BottomBar({required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kBg.withValues(alpha: 0.96),
        border: const Border(top: BorderSide(color: kLine)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(children: [
            for (final d in _phone)
              Expanded(
                child: _NavButton(
                  dest: d,
                  on: d.page == selected,
                  onTap: () => onSelect(d.page),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: Motion.micro,
                        width: 20,
                        height: 2,
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: d.page == selected ? kAccent : Colors.transparent,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                      Icon(d.page == selected ? d.selected : d.icon, size: 24),
                      const SizedBox(height: 3),
                      Text(d.label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                    ],
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// One navigation item: tap target, focus, hover, semantics and the active colour.
class _NavButton extends StatelessWidget {
  final _Dest dest;
  final bool on;
  final VoidCallback onTap;
  final Widget child;
  const _NavButton({required this.dest, required this.on, required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: on,
      button: true,
      label: dest.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kRadiusControl),
        child: IconTheme.merge(
          data: IconThemeData(color: on ? kText1 : kText3),
          child: DefaultTextStyle.merge(style: TextStyle(color: on ? kText1 : kText3), child: child),
        ),
      ),
    );
  }
}

/// The 72 px rail (800 to 1279) or the 232 px sidebar with the libraries (1280 and wider).
class _SideNav extends StatelessWidget {
  final bool expanded;
  final int selected;
  final ValueChanged<int> onSelect;
  final Future<List<Item>> views;
  const _SideNav({required this.expanded, required this.selected, required this.onSelect, required this.views});

  static IconData _libIcon(String? t) => switch (t) {
        'movies' => Icons.movie_outlined,
        'tvshows' => Icons.tv_rounded,
        'boxsets' => Icons.collections_bookmark_outlined,
        'music' => Icons.music_note_rounded,
        _ => Icons.video_library_outlined,
      };

  Widget _item(_Dest d) {
    final on = d.page == selected;
    final mark = AnimatedContainer(
      duration: Motion.micro,
      width: 3,
      height: expanded ? 22 : 30,
      decoration: BoxDecoration(
        color: on ? kAccent : Colors.transparent,
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
      ),
    );
    final icon = Icon(on ? d.selected : d.icon, size: 22);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Stack(alignment: Alignment.centerLeft, children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: expanded ? 12 : 6),
          child: _NavButton(
            dest: d,
            on: on,
            onTap: () => onSelect(d.page),
            child: expanded
                ? SizedBox(
                    height: 44,
                    child: Row(children: [
                      const SizedBox(width: 12),
                      icon,
                      const SizedBox(width: 14),
                      Text(d.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    ]),
                  )
                : SizedBox(
                    width: 60,
                    height: 56,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      icon,
                      const SizedBox(height: 4),
                      Text(d.label,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
                    ]),
                  ),
          ),
        ),
        mark,
      ]),
    );
  }

  Widget _library(BuildContext context, String name, IconData icon, Widget page) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadiusControl),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page))
              .then((_) => libraryChanged.value++),
          child: SizedBox(
            height: 40,
            child: Row(children: [
              const SizedBox(width: 12),
              Icon(icon, size: 20, color: kText3),
              const SizedBox(width: 14),
              Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, color: kText2, fontWeight: FontWeight.w500)),
              ),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final logo = ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: Image.asset('assets/logo.png', width: 36, height: 36),
    );
    return SizedBox(
      width: expanded ? 232 : 72,
      child: SafeArea(
        right: false,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 18),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(expanded ? 24 : 0, 0, 0, 22),
              child: expanded
                  ? Row(children: [
                      logo,
                      const SizedBox(width: 12),
                      Text('PR1ME', style: display(20, weight: 800, width: 80).copyWith(letterSpacing: 0.8)),
                    ])
                  : Center(child: logo),
            ),
            for (final d in _all) _item(d),
            if (expanded) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 24, 24, 8),
                child: Text('Libraries', style: T.caption),
              ),
              _library(context, 'Favourites', Icons.favorite_border_rounded, const ListScreen.favorites()),
              FutureBuilder<List<Item>>(
                future: views,
                initialData: api.kept('views'),
                builder: (context, snap) => Column(children: [
                  for (final v in snap.data ?? const <Item>[])
                    _library(context, v.name, _libIcon(v.collectionType), ListScreen(parent: v)),
                ]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
