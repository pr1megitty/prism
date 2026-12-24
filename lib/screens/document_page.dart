import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// Licences of what ships beside the Dart packages (Flutter lists those by itself).
void _registerLicences() {
  LicenseRegistry.addLicense(() async* {
    Future<LicenseEntryWithLineBreaks> file(List<String> names, String asset) async =>
        LicenseEntryWithLineBreaks(names, await rootBundle.loadString(asset));
    yield await file(const ['PR1ME', 'mpv / libmpv', 'FFmpeg', 'Jellyfin FFmpeg decoder for Media3'], 'LICENSE');
    yield await file(const ['Archivo font'], 'assets/fonts/OFL-Archivo.txt');
    yield await file(const ['Inter font'], 'assets/fonts/OFL-Inter.txt');
  });
}

/// PRIVACY.md or LICENCES.md, the same files as on GitHub, in the app's own type.
class DocumentPage extends StatefulWidget {
  final String asset;
  final bool fullTexts; // a button to every licence in full
  const DocumentPage(this.asset, {super.key, this.fullTexts = false});

  @override
  State<DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<DocumentPage> {
  static bool _registered = false;
  late final Future<String> _text = rootBundle.loadString(widget.asset);

  void _showAll() {
    if (!_registered) {
      _registered = true;
      _registerLicences();
    }
    showLicensePage(context: context, applicationName: 'PR1ME');
  }

  // only what the two files use: # and ## headings, "- " points and paragraphs
  Widget _line(String l) {
    if (l.startsWith('## ')) {
      return Padding(padding: const EdgeInsets.only(top: 22, bottom: 6), child: Text(l.substring(3), style: T.section));
    }
    if (l.startsWith('# ')) return Text(l.substring(2), style: T.titleL);
    final point = l.startsWith('- ');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: point
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('•  ', style: T.body),
              Expanded(child: Text(l.substring(2), style: T.body)),
            ])
          : Text(l, style: T.body),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
        future: _text,
        builder: (context, snap) => SelectionArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final l in (snap.data ?? '').split('\n'))
                      if (l.trim().isNotEmpty) _line(l.trim()),
                    if (widget.fullTexts && snap.hasData)
                      Padding(
                        padding: const EdgeInsets.only(top: 28),
                        child: OutlinedButton(onPressed: _showAll, child: const Text('Read every licence in full')),
                      ),
                  ]),
                ),
              ),
            ],
          ),
        ),
      );
}
