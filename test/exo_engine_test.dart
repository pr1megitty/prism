import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism/player/engine.dart';
import 'package:prism/subtitles/sub_style.dart';

/// Stands in for NativePlayer.kt: answers method calls and pushes events like the phone does.
class FakeNative {
  final calls = <String>[];
  List<Map> audio = [
    {'index': 0, 'selected': true},
  ];

  void install() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('prism/exo'), (c) async {
      calls.add(c.method);
      return c.method == 'audioTracks' ? audio : null;
    });
    m.setMockStreamHandler(const EventChannel('prism/exo/events'), MockStreamHandler.inline(onListen: (_, sink) => _sink = sink));
  }

  MockStreamHandlerEventSink? _sink;
  void emit(Map e) => _sink!.success(e);
}

Future<void> settle() => Future.delayed(const Duration(milliseconds: 20));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('subtitle size on a landscape phone: Large is readable', () {
    const large = SubStyle(scale: 1.3);
    expect(large.textStyleFor(360).fontSize, greaterThanOrEqualTo(24));
    expect(SubStyle.defaults.textStyleFor(2000).fontSize, 48); // capped on big screens
  });

  test('open completes once the native player is ready', () async {
    final n = FakeNative()..install();
    final e = ExoEngine();
    await settle();
    var done = false;
    final f = e.open('http://x/v.mkv').then((_) => done = true);
    await settle();
    expect(done, isFalse);
    n.emit({'t': 'state', 'playing': false, 'buffering': false, 'completed': false, 'ready': true, 'dur': 5000});
    await f;
    expect(e.durationNow, const Duration(seconds: 5));
    expect((await e.audioInfo()).selected, isTrue);
    expect(n.calls, containsAllInOrder(['open', 'audioTracks']));
    n.emit({'t': 'decoder', 'video': 'c2.mtk.hevc.decoder', 'audio': 'ffmpegLib'});
    await settle();
    expect(e.stats, contains('ffmpegLib'));
    await e.dispose();
  });

  test('a native error during open throws, so the screen can fall back to mpv', () async {
    final n = FakeNative()..install();
    final e = ExoEngine();
    await settle();
    final f = e.open('http://x/v.mkv');
    await settle();
    n.emit({'t': 'error', 'msg': 'ERROR_CODE_DECODING_FAILED'});
    await expectLater(f, throwsException);
    await e.dispose();
  });
}
