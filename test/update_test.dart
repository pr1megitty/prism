import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/screens/app_shell.dart';
import 'package:prism/screens/settings_screen.dart';
import 'package:prism/server_config.dart';
import 'package:prism/update.dart';
import 'package:prism/widgets/media_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the version shown is the one being built', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('\nversion: $appVersion+'));
  });

  test('only a later plain version counts, and the file is always from our own releases', () {
    expect(isNewer('0.21.0', '0.20.9'), isTrue);
    expect(isNewer('0.20.10', '0.20.9'), isTrue);
    expect(isNewer('1.0.0', '0.99.99'), isTrue);
    expect(isNewer('0.21.0', '0.21.0'), isFalse);
    expect(isNewer('0.20.0', '0.21.0'), isFalse);
    expect(isNewer('9.9.9/../../../evil', '0.1.0'), isFalse);
    expect(updateFileUrl('0.20.0', android: true),
        'https://github.com/pr1megitty/prism/releases/download/v0.20.0/PR1ME-v0.20.0-android.apk');
    expect(updateFileUrl('0.20.0', android: false),
        'https://github.com/pr1megitty/prism/releases/download/v0.20.0/PR1ME-Setup-0.20.0.exe');
  });

  var css = '';
  Map release(String v, {bool files = true, bool draft = false}) => {
        'tag_name': 'v$v', 'draft': draft,
        'assets': [
          if (files) ...[
            {'name': 'PR1ME-Setup-$v.exe'},
            {'name': 'PR1ME-v$v-android.apk'},
          ],
        ], //
      };
  final client = MockClient((r) async {
    if (r.url.host == 'api.github.com') {
      expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      return http.Response(
          jsonEncode([release('98.0.0', draft: true), release('97.0.0', files: false), release('0.20.1'), release('9.0.0'), release('10.0.0')]),
          200);
    }
    if (r.url.path.contains('randing')) {
      if (r.method == 'POST') {
        css = (jsonDecode(r.body) as Map)['CustomCss'] as String;
        return http.Response('', 204);
      }
      return http.Response(jsonEncode({'CustomCss': css}), 200);
    }
    return http.Response('{"Items":[]}', 200);
  });

  Future<void> signIn() async {
    SharedPreferences.setMockInitialValues({'server': 'http://t', 'token': 'x', 'userId': 'u', 'userName': 'u'});
    await api.load();
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('nothing until the admin picks a version, which keeps the rest of the CSS', (t) async {
    css = 'body { color: red }';
    await http.runWithClient(() async {
      await signIn();
      await t.pumpWidget(const MaterialApp(home: UpdateSettingsScreen()));
      await settle(t);
      // no draft, none without files, none too old for the popup, newest first
      expect([for (final w in t.widgetList<Text>(find.textContaining(RegExp(r'^PR1ME \d+\.\d+\.0$')))) w.data],
          ['PR1ME 10.0.0', 'PR1ME 9.0.0']);
      await t.tap(find.text('PR1ME 10.0.0'));
      await settle(t);
      expect(css, isNot(contains('prism:update')), reason: 'asks first');
      await t.tap(find.text('Send'));
      await settle(t);
      expect(css, allOf(contains('body { color: red }'), contains('prism:update=')));
      await serverConfig.load(force: true);
      expect(serverConfig.updateVersion, '10.0.0');
      await t.tap(find.text('Off'));
      await settle(t);
      expect(css.trim(), 'body { color: red }');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }, () => client);
  });

  for (final size in const [Size(780, 360), Size(1400, 900)]) {
    testWidgets('popup on Home, once per opening, without a link, ${size.width.round()}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      String sent(String v) => '/* prism:update=${Uri.encodeComponent('{"version":"$v"}')} */';
      await http.runWithClient(() async {
        css = sent(appVersion);
        await signIn();
        await t.pumpWidget(const MaterialApp(home: AppShell()));
        await settle(t);
        expect(find.text('Update available'), findsNothing, reason: 'already on it');

        css = sent('10.0.0');
        libraryChanged.value++; // Home reloads
        await settle(t);
        expect(find.text('Update available'), findsOneWidget);
        expect(find.textContaining(RegExp('github|http', caseSensitive: false)), findsNothing);
        expect(find.text('Update').hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);

        await t.tap(find.text('Later'));
        await settle(t);
        libraryChanged.value++;
        await settle(t);
        expect(find.text('Update available'), findsNothing);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      }, () => client);
    }, skip: !Platform.isWindows); // the popup is for Windows and Android
  }

  testWidgets('popup fits a small phone with large text', (t) async {
    t.view.physicalSize = const Size(320, 480);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await t.pumpWidget(MaterialApp(
        home: Builder(builder: (c) => TextButton(onPressed: () => showUpdatePopup(c, '10.0.0'), child: const Text('go')))));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('Update').hitTestable(), findsOneWidget);
    expect(find.text('Later').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Update downloads in the app, survives a failure, and installs a whole file', (t) async {
    final dir = Directory.systemTemp.createTempSync('pr1me_update_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final into = Directory('${dir.path}/u');
    final real = installUpdate;
    addTearDown(() => installUpdate = real);
    final installed = <List<int>>[];
    installUpdate = (f) async {
      installed.add(f.readAsBytesSync());
      return true;
    };
    var status = 200, length = 8, asked = 0;
    final net = MockClient.streaming((r, _) async {
      asked++;
      expect(r.url.toString(), updateFileUrl('10.0.0', android: Platform.isAndroid));
      return http.StreamedResponse(Stream.fromIterable([[1, 2, 3], [4, 5, 6]]), status, contentLength: length);
    });
    Future<void> press(String button) async {
      await t.runAsync(() async {
        await t.tap(find.text(button));
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await t.pump();
    }

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: UpdatePopup('10.0.0', into: into))));
      await press('Update'); // breaks off after 6 of 8 bytes
      expect(installed, isEmpty);
      expect(find.textContaining('didn’t work'), findsOneWidget);
      status = 404;
      await press('Try again');
      expect(installed, isEmpty);
      status = 200;
      length = 6;
      await press('Try again');
      expect(installed, [[1, 2, 3, 4, 5, 6]]);
      expect(asked, 3);
      await press('Install'); // they had left the installer: no second download
      expect(installed.length, 2);
      expect(asked, 3);
      expect(t.takeException(), isNull);
    }, () => net);
  });
}
