import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// Changes the screen's refresh rate to suit the video (24 fps film on 24/48/72 Hz, and so on),
/// like Jellyfin Media Player does. On phones it asks Android for the matching display mode.
/// On Windows it switches the primary display for as long as PR1ME runs: if PR1ME closes,
/// Windows puts the old mode back by itself.
class DisplayMatcher {
  static const MethodChannel _ch = MethodChannel('prism/display');
  bool _changed = false;

  /// Returns a short note about what it did, or '' when nothing changed.
  Future<String> match(double fps) async {
    if (fps < 10 || fps > 130) return '';
    try {
      if (Platform.isWindows) {
        final note = _WinDisplay.match(fps);
        if (note.isNotEmpty) {
          _changed = true;
          await Future.delayed(const Duration(milliseconds: 900)); // let the screen settle
        }
        return note;
      }
      if (Platform.isAndroid) {
        await _ch.invokeMethod('matchFps', {'fps': fps});
        _changed = true;
        return 'screen matched to ${fps.toStringAsFixed(3)} fps';
      }
    } catch (_) {}
    return '';
  }

  /// Back to the normal refresh rate.
  Future<void> restore() async {
    if (!_changed) return;
    _changed = false;
    try {
      if (Platform.isWindows) {
        _WinDisplay.reset();
      } else if (Platform.isAndroid) {
        await _ch.invokeMethod('highRefresh');
      }
    } catch (_) {}
  }

  /// Phones: let the interface run at the screen's fastest rate (90/120 Hz).
  Future<void> highRefresh() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('highRefresh');
    } catch (_) {}
  }
}

final DisplayMatcher displayMatcher = DisplayMatcher();

// ---------------------------------------------------------------------------
// Windows: EnumDisplaySettings / ChangeDisplaySettingsEx through dart:ffi.
// DEVMODEW layout (220 bytes): dmSize @68, dmFields @72, dmBitsPerPel @168,
// dmPelsWidth @172, dmPelsHeight @176, dmDisplayFrequency @184.
// ---------------------------------------------------------------------------

typedef _EnumC = Int32 Function(Pointer<Utf16>, Uint32, Pointer<Uint8>);
typedef _EnumD = int Function(Pointer<Utf16>, int, Pointer<Uint8>);
typedef _ChangeC = Int32 Function(Pointer<Utf16>, Pointer<Uint8>, IntPtr, Uint32, Pointer<Void>);
typedef _ChangeD = int Function(Pointer<Utf16>, Pointer<Uint8>, int, int, Pointer<Void>);

class _Mode {
  final int w, h, bpp, hz;
  _Mode(this.w, this.h, this.bpp, this.hz);
}

class _WinDisplay {
  static const int _size = 220;
  static const int _enumCurrent = 0xFFFFFFFF; // ENUM_CURRENT_SETTINGS (-1)
  static const int _dmDisplayFrequency = 0x400000;
  static const int _cdsTest = 0x2;
  static const int _cdsFullscreen = 0x4; // temporary: undone when the program closes

  static final DynamicLibrary _user32 = DynamicLibrary.open('user32.dll');
  static final _EnumD _enum = _user32.lookupFunction<_EnumC, _EnumD>('EnumDisplaySettingsW');
  static final _ChangeD _change = _user32.lookupFunction<_ChangeC, _ChangeD>('ChangeDisplaySettingsExW');

  static Pointer<Uint8> _blank() {
    final p = calloc<Uint8>(_size);
    ByteData.sublistView(p.asTypedList(_size)).setUint16(68, _size, Endian.host);
    return p;
  }

  static _Mode _read(Pointer<Uint8> p) {
    final b = ByteData.sublistView(p.asTypedList(_size));
    return _Mode(b.getUint32(172, Endian.host), b.getUint32(176, Endian.host),
        b.getUint32(168, Endian.host), b.getUint32(184, Endian.host));
  }

  static _Mode? _current() {
    final p = _blank();
    try {
      return _enum(nullptr, _enumCurrent, p) != 0 ? _read(p) : null;
    } finally {
      calloc.free(p);
    }
  }

  static List<_Mode> _all() {
    final out = <_Mode>[];
    final p = _blank();
    try {
      for (var i = 0; i < 400; i++) {
        if (_enum(nullptr, i, p) == 0) break;
        out.add(_read(p));
      }
    } finally {
      calloc.free(p);
    }
    return out;
  }

  /// Windows lists 23.976 Hz as "23 Hz", 59.94 as "59 Hz" and so on.
  static double _effective(int hz) =>
      const {23, 29, 47, 59, 71, 95, 119, 143}.contains(hz) ? (hz + 1) * 1000 / 1001 : hz.toDouble();

  static double _error(double hz, double fps) {
    final n = (hz / fps).round().clamp(1, 12).toInt();
    return (hz - n * fps).abs() / (n * fps);
  }

  static String match(double fps) {
    final cur = _current();
    if (cur == null) return '';
    // Already a clean multiple of the video rate? Leave the screen alone.
    if (_error(_effective(cur.hz), fps) < 0.003) return '';

    final hzs = <int>{
      for (final m in _all())
        if (m.w == cur.w && m.h == cur.h && m.bpp == cur.bpp) m.hz,
    }.toList()
      ..sort();
    int? best;
    for (final hz in hzs) {
      // the highest that fits: at 24 Hz a picture that is a moment late misses its only chance
      if (_error(_effective(hz), fps) < 0.003) best = hz;
    }
    if (best == null) return '';

    final p = _blank();
    try {
      if (_enum(nullptr, _enumCurrent, p) == 0) return '';
      final b = ByteData.sublistView(p.asTypedList(_size));
      b.setUint32(184, best, Endian.host);
      b.setUint32(72, _dmDisplayFrequency, Endian.host);
      if (_change(nullptr, p, 0, _cdsTest, nullptr) != 0) return '';
      if (_change(nullptr, p, 0, _cdsFullscreen, nullptr) != 0) return '';
      return 'screen set to $best Hz for ${fps.toStringAsFixed(3)} fps';
    } finally {
      calloc.free(p);
    }
  }

  static void reset() {
    _change(nullptr, nullptr, 0, 0, nullptr);
  }
}
