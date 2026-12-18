import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/legacy.dart';

import 'api/jellyfin_api.dart';
import 'display/display_matcher.dart';
import 'screens/app_shell.dart';
import 'screens/login_screen.dart';
import 'settings.dart';
import 'theme.dart';
import 'theme_sync.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await windowManager.ensureInitialized();
  }
  await api.load();
  await settings.load();
  await themeSync.loadCached(); // last known theme, so the first frame already has the right colours
  runApp(const PrismApp());
  themeSync.refresh(); // then check the server for changes
  displayMatcher.highRefresh(); // phones: use the fastest screen mode for the interface
}

/// Lets you drag lists with the mouse on Windows, not only with touch.
class PrismScrollBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class PrismApp extends StatelessWidget {
  const PrismApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: paletteVersion,
      builder: (context, version, _) => KeyedSubtree(
        key: ValueKey('palette$version'),
        child: MaterialApp(
          title: 'PR1ME',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          scrollBehavior: PrismScrollBehavior(),
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: settings.textScaleN,
            builder: (context, scale, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(MediaQuery.sizeOf(context).shortestSide < 600 ? scale * 0.92 : scale)),
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: api.isLoggedIn ? const AppShell() : const LoginScreen(),
        ),
      ),
    );
  }
}
