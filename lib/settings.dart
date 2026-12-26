import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server_config.dart';
import 'subtitles/sub_style.dart';

class AppSettings {
  bool hardwareDecoding = true;
  int bufferMb = 128;
  String audioLang = ''; // '' = automatic
  String subLang = ''; // '' = automatic, 'off' = no subtitles
  bool skipButtons = true;
  bool showDiagnostics = false;

  /// Switch the screen to the video's frame rate while playing (24 fps film on a 24/48/72 Hz mode).
  bool matchRefresh = true;

  /// Android video decoder: auto | direct | copy | software.
  /// Automatic keeps the player's own choice, except for 10-bit video at 1080p or less.
  String androidDecoder = 'auto';

  /// Android player engine: auto (ExoPlayer when the phone can play the file) | exo | mpv.
  String androidEngine = 'auto';

  /// Which version of a movie to play when the library has several: auto | best.
  String versionPref = 'auto';

  /// Copy colours and shape from the server's PR1ME Jelly Theme plugin. Off until the user turns it on.
  bool syncTheme = false;

  /// PR1ME's own theme, made in Settings > Appearance > Customize. Kept on this device only.
  bool customTheme = false;
  String? customPalette; // Palette JSON

  /// How loud the others are in a team's voice chat, 0 to 2. Separate from the movie's volume.
  double voiceVolume = 1;

  /// Text size multiplier for the whole app.
  double textScale = 1.0;
  final ValueNotifier<double> textScaleN = ValueNotifier<double>(1.0);

  /// True once this person changed their own subtitle style. Until then they follow the
  /// server default, and after it the server default never overwrites their choice.
  bool subCustom = false;
  SubStyle subLocal = SubStyle.defaults;

  late SharedPreferences _p;

  SubStyle get subStyle =>
      subCustom ? subLocal : (serverConfig.subDefaultHere ?? SubStyle.defaults);

  Future<void> setSubStyle(SubStyle s) {
    subLocal = s;
    subCustom = true;
    return save();
  }

  Future<void> resetSubStyle() {
    subCustom = false;
    return save();
  }

  void setTextScale(double v) {
    textScale = v;
    textScaleN.value = v;
    save();
  }

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    hardwareDecoding = _p.getBool('hw') ?? true;
    bufferMb = _p.getInt('bufMb') ?? 128;
    audioLang = _p.getString('aLang') ?? '';
    subLang = _p.getString('sLang') ?? '';
    skipButtons = _p.getBool('skipBtn') ?? true;
    showDiagnostics = _p.getBool('diag') ?? false;
    matchRefresh = _p.getBool('matchRefresh') ?? true;
    androidDecoder = _p.getString('androidDecoder') ?? 'auto';
    androidEngine = _p.getString('androidEngine') ?? 'auto';
    versionPref = _p.getString('versionPref') ?? 'auto';
    syncTheme = _p.getBool('syncThemeOptIn') ?? false;
    customTheme = _p.getBool('customTheme') ?? false;
    customPalette = _p.getString('customPalette'); // new key: older installs saved true without asking
    textScale = _p.getDouble('textScale') ?? 1.0;
    textScaleN.value = textScale;
    voiceVolume = _p.getDouble('voiceVolume') ?? 1;
    subCustom = _p.getBool('subCustom') ?? false;
    try {
      final raw = _p.getString('subLocal');
      if (raw != null) subLocal = SubStyle.fromJson(jsonDecode(raw) as Map);
    } catch (_) {}
  }

  Future<void> save() async {
    await _p.setBool('hw', hardwareDecoding);
    await _p.setInt('bufMb', bufferMb);
    await _p.setString('aLang', audioLang);
    await _p.setString('sLang', subLang);
    await _p.setBool('skipBtn', skipButtons);
    await _p.setBool('diag', showDiagnostics);
    await _p.setBool('matchRefresh', matchRefresh);
    await _p.setString('androidDecoder', androidDecoder);
    await _p.setString('androidEngine', androidEngine);
    await _p.setString('versionPref', versionPref);
    await _p.setBool('syncThemeOptIn', syncTheme);
    await _p.setBool('customTheme', customTheme);
    if (customPalette != null) await _p.setString('customPalette', customPalette!);
    await _p.setDouble('textScale', textScale);
    await _p.setDouble('voiceVolume', voiceVolume);
    await _p.setBool('subCustom', subCustom);
    await _p.setString('subLocal', jsonEncode(subLocal.toJson()));
  }
}

final AppSettings settings = AppSettings();
