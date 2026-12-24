import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:prism/api/jellyfin_api.dart';
import 'package:prism/disk_cache.dart';
import 'package:prism/net.dart';
import 'package:prism/server_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<http.Request> seen;

  /// A server that sends every http address to https, as Cloudflare's "Always Use HTTPS" does.
  AppClient httpsOnly() => AppClient(MockClient((r) async {
        seen.add(r);
        if (r.url.scheme == 'http') {
          return http.Response('', 301, headers: {'location': '${r.url.replace(scheme: 'https')}'});
        }
        if (r.url.path == '/Users/AuthenticateByName') {
          final ok = r.method == 'POST' && jsonDecode(r.body)['Pw'] == 'pw';
          return http.Response(ok ? '{"AccessToken":"t","User":{"Id":"u","Name":"N"}}' : 'empty', ok ? 200 : 400);
        }
        return http.Response('{"Items":[{"Id":"1","Name":"Film","Type":"Movie"}]}', 200);
      }));

  setUp(() async {
    seen = [];
    SharedPreferences.setMockInitialValues({});
    await api.load();
  });
  tearDown(() async {
    await diskCache.clear();
    diskCache.root = null;
  });

  test('sign-in survives a server that moved to https, and the new address is saved', () async {
    await http.runWithClient(() => api.login('http://jf.test/', 'n', 'pw'), httpsOnly);
    expect(api.server, 'https://jf.test');
    expect((await SharedPreferences.getInstance()).getString('server'), 'https://jf.test');
  });

  test('a saved http address moves over by itself, and reports still arrive as POST', () async {
    api.server = 'http://jf.test';
    api.token = 't';
    await http.runWithClient(() => api.reportProgress('1', 5, false), httpsOnly);
    expect(seen.last.method, 'POST');
    expect(jsonDecode(seen.last.body)['PositionTicks'], 5);
    expect(api.server, 'https://jf.test');
  });

  test('the sign-in is not handed to another site', () async {
    final c = AppClient(MockClient((r) async {
      seen.add(r);
      return r.url.host == 'jf.test'
          ? http.Response('', 302, headers: {'location': 'https://evil.test/x'})
          : http.Response('', 200);
    }));
    await c.get(Uri.parse('https://jf.test/a'), headers: {'Authorization': 'secret', 'X-Emby-Authorization': 'secret'});
    expect(seen.last.url.host, 'evil.test');
    expect(seen.last.headers.values, isNot(contains('secret')));
  });

  test('Home lists and pictures come back after a restart, for the same account only', () async {
    final dir = Directory.systemTemp.createTempSync('pr1me_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    diskCache.root = dir;
    var pictures = 0;
    final client = AppClient(MockClient((r) async {
      if (r.url.path.contains('/Images/')) {
        pictures++;
        return http.Response.bytes([1, 2, 3], 200);
      }
      if (r.url.path.startsWith('/Branding')) {
        return http.Response(jsonEncode({'CustomCss': '/* prism:hero=${Uri.encodeComponent('{"mode":"off"}')} */'}), 200);
      }
      return http.Response('{"Items":[{"Id":"1","Name":"Film","Type":"Movie"}]}', 200);
    }));
    await http.runWithClient(() async {
      diskCache.open('server u');
      await api.resume();
      await serverConfig.load(force: true);
      await diskCache.image('https://jf.test/Items/1/Images/Primary?maxHeight=450&ApiKey=old');
      await Future.delayed(const Duration(milliseconds: 1400)); // written a second later

      diskCache.open('server u'); // the next start
      serverConfig.reset();
      expect(api.kept('resume')!.single.name, 'Film');
      expect(serverConfig.loaded, isTrue);
      expect(serverConfig.hero.mode, 'off');
      await diskCache.image('https://jf.test/Items/1/Images/Primary?maxHeight=450&ApiKey=new');
      expect(pictures, 1);

      diskCache.open('server other');
      expect(api.kept('resume'), isNull);
    }, () => client);
  });
}
