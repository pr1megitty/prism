import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  bool hardwareDecoding = true;
  int bufferMb = 128;
  double subScale = 1.0;
  String audioLang = ''; // '' = automatic
  String subLang = ''; // '' = automatic, 'off' = no subtitles
  bool skipButtons = true;
  bool showDiagnostics = false;

  late SharedPreferences _p;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    hardwareDecoding = _p.getBool('hw') ?? true;
    bufferMb = _p.getInt('bufMb') ?? 128;
    subScale = _p.getDouble('subScale') ?? 1.0;
    audioLang = _p.getString('aLang') ?? '';
    subLang = _p.getString('sLang') ?? '';
    skipButtons = _p.getBool('skipBtn') ?? true;
    showDiagnostics = _p.getBool('diag') ?? false;
  }

  Future<void> save() async {
    await _p.setBool('hw', hardwareDecoding);
    await _p.setInt('bufMb', bufferMb);
    await _p.setDouble('subScale', subScale);
    await _p.setString('aLang', audioLang);
    await _p.setString('sLang', subLang);
    await _p.setBool('skipBtn', skipButtons);
    await _p.setBool('diag', showDiagnostics);
  }
}

final settings = AppSettings();
