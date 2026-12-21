import 'dart:io';

import 'package:flutter/services.dart';

/// Phone volume and screen brightness, for the swipe gestures in the player.
/// Volume is the phone's media volume; brightness only changes this app's window, and
/// goes back to the system setting when you leave the player.
class DeviceControls {
  static const MethodChannel _ch = MethodChannel('prism/device');

  /// Phones: the player's volume is the phone's media volume. Windows keeps its own.
  bool get available => Platform.isAndroid || Platform.isIOS;

  bool get _brightness => available;

  Future<double> volume() async {
    if (!available) return 1;
    try {
      return ((await _ch.invokeMethod<double>('getVolume')) ?? 0.5).clamp(0.0, 1.0).toDouble();
    } catch (_) {
      return 0.5;
    }
  }

  Future<void> setVolume(double v) async {
    if (!available) return;
    try {
      await _ch.invokeMethod('setVolume', {'value': v.clamp(0.0, 1.0)});
    } catch (_) {}
  }

  Future<double> brightness() async {
    if (!_brightness) return 0.5;
    try {
      return ((await _ch.invokeMethod<double>('getBrightness')) ?? 0.5).clamp(0.0, 1.0).toDouble();
    } catch (_) {
      return 0.5;
    }
  }

  Future<void> setBrightness(double v) async {
    if (!_brightness) return;
    try {
      await _ch.invokeMethod('setBrightness', {'value': v.clamp(0.0, 1.0)});
    } catch (_) {}
  }

  Future<void> resetBrightness() async {
    if (!_brightness) return;
    try {
      await _ch.invokeMethod('resetBrightness');
    } catch (_) {}
  }
}

final DeviceControls deviceControls = DeviceControls();

/// Phones: every page is portrait; only the player turns landscape.
Future<void> lockPortrait() async {
  if (!deviceControls.available) return;
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
}
