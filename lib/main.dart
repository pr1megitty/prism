import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/legacy.dart';

import 'api/jellyfin_api.dart';
import 'disk_cache.dart';
import 'display/device_controls.dart';
import 'display/display_matcher.dart';
import 'net.dart';
import 'screens/app_shell.dart';
import 'screens/login_screen.dart';
import 'settings.dart';
import 'team/team_widgets.dart';
import 'theme.dart';
import 'theme_sync.dart';

/// The zone gives every plain `http.get` in the app the one shared client (see AppClient).
void main() {
  final client = AppClient();
  http.runWithClient(_run, () => client);
}

Future<void> _run() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await windowManager.ensureInitialized();
  }
  await lockPortrait();
  diskCache.root = Directory.systemTemp;
  await api.load();
  await settings.load();
  await themeSync.loadCached(); // last known theme, so the first frame already has the right colours
  runApp(const PrismApp());
  themeSync.refresh(); // then check the server for changes
  displayMatcher.highRefresh(); // phones: use the fastest screen mode for the interface
  Timer(const Duration(seconds: 20), diskCache.prune);
}

/// Lets you drag lists with the mouse on Windows, not only with touch. No scrollbars anywhere.
class PrismScrollBehavior extends MaterialScrollBehavior {
  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

/// Colours are read from the global palette all over the app, so a new palette has to reach
/// every widget. Re-keying the app did that but also threw away every open page (back to Home).
/// Instead mark every element for rebuild after the frame: pages and their state stay.
void repaintEverything() {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(mark);
  });
  WidgetsBinding.instance.scheduleFrame();
}

class PrismApp extends StatefulWidget {
  const PrismApp({super.key});
  @override
  State<PrismApp> createState() => _PrismAppState();
}

class _PrismAppState extends State<PrismApp> {
  @override
  void initState() {
    super.initState();
    paletteVersion.addListener(repaintEverything);
  }

  @override
  void dispose() {
    paletteVersion.removeListener(repaintEverything);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: paletteVersion,
      builder: (context, version, _) => MaterialApp(
          title: 'PR1ME',
          navigatorKey: appNavigator,
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          scrollBehavior: PrismScrollBehavior(),
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: settings.textScaleN,
            builder: (context, scale, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(MediaQuery.sizeOf(context).shortestSide < 600 ? scale * 0.92 : scale)),
              child: TeamPopup(child: child ?? const SizedBox.shrink()),
            ),
          ),
          home: api.isLoggedIn ? const AppShell() : const LoginScreen(),
        ),
    );
  }
}
