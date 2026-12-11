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
  late SubStyle _s = widget.adminDefault
      ? (serverConfig.subDefault ?? SubStyle.defaults)
      : settings.subStyle;
  bool _saving = false;

  void _set(SubStyle s) {
    setState(() => _s = s);
    if (!widget.adminDefault) settings.setSubStyle(s);
  }

  Future<void> _saveForEveryone() async {
    setState(() => _saving = true);
    try {
      await serverConfig.saveSubDefault(_s);
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
            content: Text('Saved. New users start with this style; people who changed theirs keep it.')));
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
      await serverConfig.saveSubDefault(null);
      if (mounted) setState(() => _s = SubStyle.defaults);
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
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.only(bottom: _s.position == 'higher' ? 56 : 18),
                child: Text(
                  'Do you hear that too?\nOver there by the lake.',
                  textAlign: TextAlign.center,
                  style: _s.textStyle(base: 20),
                ),
              ),
            ),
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

  Widget _controls() {
    final rows = <Widget>[
      _row(
        Icons.format_size,
        'Size',
        Seg<double>(
          value: _s.scale,
          options: [
            for (final v in SubStyle.sizes) (v, Text('A', style: TextStyle(fontSize: 11 + v * 8))),
          ],
          onChanged: (v) => _set(_s.copyWith(scale: v)),
        ),
      ),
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
      _row(
        Icons.vertical_align_bottom,
        'Position',
        Seg<String>(
          value: _s.position,
          options: const [('bottom', Text('Bottom')), ('higher', Text('Higher'))],
          onChanged: (v) => _set(_s.copyWith(position: v)),
        ),
      ),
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
        Material(
          color: kSurface,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Column(children: spaced),
        ),
        const SizedBox(height: 14),
        if (widget.adminDefault) ...[
          const Text(
            'This is the style new users start with. Anyone who changes their own style keeps it, '
            'and your default never overwrites their choice.',
            style: TextStyle(color: Colors.white60, height: 1.4),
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
              if (serverConfig.subDefault != null)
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
              title: Text(serverConfig.subDefault != null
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
