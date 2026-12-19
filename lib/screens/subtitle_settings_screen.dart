import 'package:flutter/material.dart';

import '../server_config.dart';
import '../settings.dart';
import '../subtitles/sub_style.dart';
import '../theme.dart';
import '../widgets/seg.dart';

/// Subtitle appearance. For a normal user it edits their own style.
/// For an admin ([adminDefault]) it edits the default every new user starts with.
class SubtitleSettingsScreen extends StatefulWidget {
  final bool adminDefault;
  const SubtitleSettingsScreen({super.key, this.adminDefault = false});

  @override
  State<SubtitleSettingsScreen> createState() => _SubtitleSettingsScreenState();
}

class _SubtitleSettingsScreenState extends State<SubtitleSettingsScreen> {
  /// Which server default the admin edits: phones or computers.
  bool _phone = isPhone;
  late SubStyle _s = widget.adminDefault ? _adminStart() : settings.subStyle;
  bool _saving = false;

  SubStyle _adminStart() =>
      serverConfig.subDefaultFor(phone: _phone) ??
      (_phone ? serverConfig.subDefault : null) ??
      SubStyle.defaults;

  void _set(SubStyle s) {
    setState(() => _s = s);
    if (!widget.adminDefault) settings.setSubStyle(s);
  }

  Future<void> _saveForEveryone() async {
    setState(() => _saving = true);
    try {
      await serverConfig.saveSubDefault(_s, phone: _phone);
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            content: Text('Saved for ${_phone ? 'phones' : 'computers'}. New users start with this '
                'style; people who changed theirs keep it.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _removeServerDefault() async {
    try {
      await serverConfig.saveSubDefault(null, phone: _phone);
      if (mounted) setState(() => _s = _adminStart());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
      }
    }
  }

  Future<void> _useServerDefault() async {
    await settings.resetSubStyle();
    if (mounted) setState(() => _s = settings.subStyle);
  }

  Widget _preview() {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF1B1E2B), Color(0xFF2A2B35), Color(0xFFD9CFC3), Color(0xFF121317)],
                  stops: [0, 0.55, 0.62, 1],
                ),
              ),
            ),
            LayoutBuilder(builder: (context, c) {
              // drawn as the player would on a landscape phone (360 dp) or a 1080p screen, shrunk
              final ref = (widget.adminDefault ? _phone : isPhone) ? 360.0 : 1080.0;
              final st = _s.textStyleFor(ref);
              return Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(8, 8, 8, c.maxHeight * _s.lift),
                  child: Text(
                    'Do you hear that too?\nOver there by the lake.',
                    textAlign: TextAlign.center,
                    textScaler: TextScaler.noScaling,
                    style: st.copyWith(fontSize: st.fontSize! * c.maxHeight / ref),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _row(IconData icon, String label, Widget control) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: [
            Icon(icon, color: Colors.white54, size: 22),
            const SizedBox(width: 14),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 16))),
            control,
          ],
        ),
      );

  Widget _sliderRow(IconData icon, String label, String value, Widget slider) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
        child: Column(children: [
          Row(children: [
            Icon(icon, color: Colors.white54, size: 22),
            const SizedBox(width: 14),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 16))),
            Text(value, style: const TextStyle(color: Colors.white70)),
          ]),
          slider,
        ]),
      );

  Widget _controls() {
    final rows = <Widget>[
      _sliderRow(Icons.format_size, 'Size', '${(_s.scale * 100).round()}%', sizeSlider(_s, _set)),
      _row(
        Icons.palette_outlined,
        'Color',
        Seg<String>(
          value: _s.color,
          options: const [
            ('white', Text('A', style: TextStyle(color: Colors.white, fontSize: 18))),
            ('yellow', Text('A', style: TextStyle(color: Color(0xFFFFE15A), fontSize: 18))),
            ('gray', Text('A', style: TextStyle(color: Color(0xFFD2D2D2), fontSize: 18))),
          ],
          onChanged: (v) => _set(_s.copyWith(color: v)),
        ),
      ),
      _row(
        Icons.border_style,
        'Outline',
        Seg<String>(
          value: _s.outline,
          options: const [('off', Text('Off')), ('thin', Text('Thin')), ('normal', Text('Normal'))],
          onChanged: (v) => _set(_s.copyWith(outline: v)),
        ),
      ),
      _row(
        Icons.blur_on,
        'Shadow',
        Switch(value: _s.shadow, onChanged: (v) => _set(_s.copyWith(shadow: v))),
      ),
      _row(
        Icons.crop_square,
        'Dark background',
        Switch(value: _s.background, onChanged: (v) => _set(_s.copyWith(background: v))),
      ),
      _sliderRow(Icons.vertical_align_bottom, 'Height', liftLabel(_s), liftSlider(_s, _set)),
    ];
    final spaced = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      spaced.add(rows[i]);
      if (i != rows.length - 1) {
        spaced.add(const Divider(height: 1, indent: 18, color: Colors.white10));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Appearance', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        if (widget.adminDefault) ...[
          Seg<bool>(
            value: _phone,
            options: const [(false, Text('Computer')), (true, Text('Phone'))],
            onChanged: (v) => setState(() {
              _phone = v;
              _s = _adminStart();
            }),
          ),
          const SizedBox(height: 12),
        ],
        Material(
          color: kSurface,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Column(children: spaced),
        ),
        const SizedBox(height: 14),
        if (widget.adminDefault) ...[
          Text(
            'This is the style new users start with on ${_phone ? 'phones' : 'computers'}. '
            '${_phone ? 'Phones without their own default use the computer one. ' : ''}'
            'Anyone who changes their own style keeps it, and your default never overwrites their choice.',
            style: const TextStyle(color: Colors.white60, height: 1.4),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              FilledButton.icon(
                onPressed: _saving ? null : _saveForEveryone,
                icon: _saving
                    ? const SizedBox(
                        width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.public),
                label: const Text('Save as server default'),
                style: FilledButton.styleFrom(minimumSize: const Size(220, 48)),
              ),
              const SizedBox(width: 12),
              if (serverConfig.subDefaultFor(phone: _phone) != null)
                TextButton(onPressed: _removeServerDefault, child: const Text('Remove default')),
            ],
          ),
        ] else ...[
          Material(
            color: kSurface,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.restart_alt),
              title: Text(serverConfig.subDefaultHere != null
                  ? 'Use the server default'
                  : 'Reset to standard'),
              subtitle: Text(settings.subCustom
                  ? 'You are using your own style'
                  : 'You are following the default'),
              onTap: _useServerDefault,
            ),
          ),
        ],
        const SizedBox(height: 12),
        const Text(
          'Applies to text subtitles. Subtitles that are pictures (from Blu-rays) stay as they are.',
          style: TextStyle(color: Colors.white38, fontSize: 12),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.adminDefault ? 'Default subtitle style' : 'Subtitle appearance')),
      body: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 860;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: _preview()),
                    const SizedBox(width: 32),
                    Expanded(flex: 5, child: _controls()),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_preview(), const SizedBox(height: 24), _controls()],
                ),
        );
      }),
    );
  }
}
