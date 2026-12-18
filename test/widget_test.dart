import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:prism/player/engine.dart';
import 'package:prism/player/panels.dart';
import 'package:prism/subtitles/sub_style.dart';

/// A landscape phone: 780 x 360 dp, the panel placed under the player's top bar as on device.
Future<void> pumpPanel(WidgetTester t, Widget panel) async {
  t.view.physicalSize = const Size(780, 360);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: Padding(padding: const EdgeInsets.fromLTRB(8, 54, 8, 8), child: panel),
      ),
    ),
  ));
}

TracksPanel tracksPanel() => TracksPanel(
      currentAudioId: 'auto',
      currentSubtitleId: 'auto',
      onSetAudio: (_) {},
      onSetSubtitle: (_) {},
      tracks: Tracks(subtitle: [
        SubtitleTrack.auto(),
        SubtitleTrack.no(),
        for (var i = 0; i < 12; i++) SubtitleTrack('$i', 'Track $i', 'eng'),
      ]),
      streams: const [],
      style: SubStyle.defaults,
      onStyle: (_) {},
      subDelay: 0,
      audioDelay: 0,
      onSubDelay: (_) {},
      onAudioDelay: (_) {},
      onAudioPicked: (_) {},
      onSubtitlePicked: (_) {},
    );

void main() {
  group('subtitles', () {
    const srt = '1\n00:00:01,000 --> 00:00:02,500\n<i>Hello</i>\n\n'
        '2\n00:00:03,000 --> 00:00:04,000\n{\\an8}World\n';

    test('parses SRT, strips tags', () {
      final cues = parseSubtitles(srt);
      expect(cues.length, 2);
      expect(cues[0].text, 'Hello');
      expect(cues[1].text, 'World');
      expect(cues[0].end, const Duration(milliseconds: 2500));
    });

    test('cue lookup honours delay', () {
      final cues = parseSubtitles(srt);
      expect(cueAt(cues, const Duration(milliseconds: 1500), Duration.zero), 'Hello');
      expect(cueAt(cues, const Duration(milliseconds: 2600), Duration.zero), '');
      expect(cueAt(cues, const Duration(milliseconds: 3500), const Duration(seconds: 2)), 'Hello');
    });
  });

  group('player panels on a landscape phone', () {
    testWidgets('subtitle panel fits without overflow and scrolls', (t) async {
      await pumpPanel(t, tracksPanel());
      expect(t.takeException(), isNull);
      // the page itself scrolls, so rows below the fold stay reachable
      expect(find.byType(SingleChildScrollView), findsWidgets);
      await t.drag(find.text('Adjust timing'), const Offset(0, -200));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('timing and appearance pages fit', (t) async {
      await pumpPanel(t, tracksPanel());
      await t.ensureVisible(find.text('Adjust timing'));
      await t.tap(find.text('Adjust timing'));
      await t.pumpAndSettle();
      expect(find.text('Subtitle timing'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('playback panel pages fit', (t) async {
      await pumpPanel(
        t,
        SettingsPanel(
          rate: 1,
          onRate: (_) {},
          fill: false,
          onFill: (_) {},
          sleepMin: 0,
          onSleep: (_) {},
          videoInfo: 'HEVC · 4K · 23.976 fps · 10-bit · HDR10',
          decodeInfo: 'engine=ExoPlayer',
          displayInfo: 'screen matched to 23.976 fps',
          sources: const [],
          sourceId: null,
          onSource: (_) {},
          diag: false,
          onDiag: (_) {},
        ),
      );
      expect(t.takeException(), isNull);
      for (final page in ['Speed', 'Quality']) {
        await t.tap(find.text(page));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: page);
        await t.tap(find.byIcon(Icons.arrow_back_ios_new));
        await t.pumpAndSettle();
      }
    });
  });
}
