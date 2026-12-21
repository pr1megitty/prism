import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../server_config.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import '../widgets/seg.dart';

/// Admin only: decides what the home banner shows for everyone on this server.
class HeroSettingsScreen extends StatefulWidget {
  const HeroSettingsScreen({super.key});
  @override
  State<HeroSettingsScreen> createState() => _HeroSettingsScreenState();
}

class _HeroSettingsScreenState extends State<HeroSettingsScreen> {
  late HeroConfig _c = serverConfig.hero;
  late final TextEditingController _heading = TextEditingController(text: _c.heading);
  List<Item> _favItems = [];
  List<Item>? _collections;
  bool _saving = false;
  bool _loadingFavs = false;
  String? _error;
  Map<String, dynamic>? _plugin; // what the TBD Exclusive Style plugin serves, if installed
  bool _pluginChecked = false;

  static const _modes = <(String, String, String, IconData)>[
    ('server', 'Same as Jellyfin Web',
        'Follows the TBD Exclusive Style plugin: its titles, custom order and settings', Icons.public),
    ('new', 'New additions', 'The newest movies and shows in your libraries', Icons.fiber_new_outlined),
    ('random', 'Random picks', 'A different mix of titles each time', Icons.shuffle),
    ('favourites', 'Exclusives: my favourites',
        'Titles you favourited, shown to everyone in a 3D poster carousel', Icons.favorite_border),
    ('collection', 'Exclusives: a collection',
        'Titles from one collection or library', Icons.collections_bookmark_outlined),
    ('continue', 'Continue watching', 'The classic banner with your next title', Icons.play_circle_outline),
    ('off', 'Off', 'No banner on the home page', Icons.visibility_off_outlined),
  ];

  @override
  void initState() {
    super.initState();
    if (_c.ids.isNotEmpty) {
      api.byIds(_c.ids).then((l) {
        if (mounted) setState(() => _favItems = l);
      }).catchError((_) {});
    }
    api.tbdExclusive().then((j) {
      if (mounted) {
        setState(() {
          _plugin = j;
          _pluginChecked = true;
        });
      }
    });
    api.collectionsAndLibraries().then((l) {
      if (mounted) setState(() => _collections = l);
    });
  }

  @override
  void dispose() {
    _heading.dispose();
    super.dispose();
  }

  Future<void> _useMyFavourites() async {
    setState(() {
      _loadingFavs = true;
      _error = null;
    });
    try {
      final favs = await api.favorites(limit: 100);
      if (favs.isEmpty) {
        setState(() => _error = 'You have no favourites yet. Favourite some titles first (heart on the detail page).');
      } else {
        // keep the order already set; titles favourited since go to the end
        final byId = {for (final f in favs) f.id: f};
        final kept = [for (final id in _c.ids) if (byId[id] != null) byId[id]!];
        final added = favs.where((f) => !_c.ids.contains(f.id));
        _setOrder([...kept, ...added]);
      }
    } catch (e) {
      setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loadingFavs = false);
    }
  }

  void _setOrder(List<Item> l) => setState(() {
        _favItems = l;
        _c = _c.copyWith(ids: [for (final x in l) x.id]);
      });

  void _move(int from, int to) {
    final l = [..._favItems];
    l.insert(to, l.removeAt(from));
    _setOrder(l);
  }

  /// Numbered list in banner order (top = centre poster), like the plugin's own page.
  Widget _orderList() => Column(children: [
        for (var i = 0; i < _favItems.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              SizedBox(
                  width: 28,
                  child: Text('${i + 1}', style: T.timecode.copyWith(color: kText3))),
              Expanded(child: Text(_favItems[i].name, overflow: TextOverflow.ellipsis)),
              IconButton(
                  tooltip: 'Move to the top',
                  icon: const Icon(Icons.vertical_align_top_rounded, size: 20),
                  onPressed: i == 0 ? null : () => _move(i, 0)),
              IconButton(
                  tooltip: 'Move up',
                  icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                  onPressed: i == 0 ? null : () => _move(i, i - 1)),
              IconButton(
                  tooltip: 'Move down',
                  icon: const Icon(Icons.arrow_downward_rounded, size: 20),
                  onPressed: i == _favItems.length - 1 ? null : () => _move(i, i + 1)),
              IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => _setOrder([..._favItems]..removeAt(i))),
            ]),
          ),
      ]);

  Future<void> _save() async {
    final cfg = _c.copyWith(
        heading: _heading.text.trim().isEmpty ? 'Exclusives' : _heading.text.trim());
    if (cfg.mode == 'server' && _plugin == null) {
      setState(() => _error = 'The TBD Exclusive Style plugin was not found on this server.');
      return;
    }
    if (cfg.mode == 'favourites' && cfg.ids.isEmpty) {
      setState(() => _error = 'Press "Use my favourites now" first.');
      return;
    }
    if (cfg.mode == 'collection' && cfg.collectionId == null) {
      setState(() => _error = 'Pick a collection or library.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await serverConfig.saveHero(cfg);
      libraryChanged.value++;
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('Saved for everyone on this server')));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reset() async {
    setState(() => _saving = true);
    try {
      await serverConfig.saveHero(null);
      libraryChanged.value++;
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e'.replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Widget _card(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Material(
          color: kSurface,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Text(t.toUpperCase(),
            style: TextStyle(
                color: kAccent, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.4)),
      );

  Widget _row(String label, Widget control) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
            control,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final exclusives = _c.mode == 'favourites' || _c.mode == 'collection' ||
        _c.mode == 'new' || _c.mode == 'random';

    return Scaffold(
      appBar: AppBar(title: const Text('Home banner')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 48),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  'Everyone who uses this server sees the banner you choose here.',
                  style: TextStyle(color: kText2, height: 1.4),
                ),
              ),
              _label('What to show'),
              _card([
                for (final m in _modes)
                  ListTile(
                    selected: _c.mode == m.$1,
                    selectedTileColor: Colors.white10,
                    leading: Icon(m.$4),
                    title: Text(m.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(m.$3),
                    trailing: Icon(
                        _c.mode == m.$1 ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: _c.mode == m.$1 ? kAccent : kText3),
                    onTap: () => setState(() {
                      _c = _c.copyWith(mode: m.$1);
                      _error = null;
                    }),
                  ),
              ]),
              if (_c.mode == 'favourites') ...[
                _label('Favourites'),
                _card([
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Favourite the titles you want on the banner in your own account, then press the button. '
                          'PR1ME saves that list on the server for everyone.',
                          style: TextStyle(color: kText2, height: 1.4),
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _loadingFavs ? null : _useMyFavourites,
                          icon: _loadingFavs
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.favorite),
                          label: Text(_c.ids.isEmpty
                              ? 'Use my favourites now'
                              : 'Refresh from my favourites'),
                        ),
                        if (_favItems.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          const Text('Order (top = centre poster first). Refreshing keeps this order and adds new favourites at the end.',
                              style: TextStyle(color: kText3, fontSize: 12.5)),
                          const SizedBox(height: 6),
                          _orderList(),
                        ],
                      ],
                    ),
                  ),
                ]),
              ],
              if (_c.mode == 'server') ...[
                _label('TBD Exclusive Style'),
                _card([
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      !_pluginChecked
                          ? 'Looking for the plugin...'
                          : _plugin == null
                              ? 'The TBD Exclusive Style plugin was not found on this server. Install it, or pick another option.'
                              : 'PR1ME shows exactly what the plugin shows in Jellyfin Web: '
                                  '${((_plugin!['favourites'] as List?) ?? const []).length} titles right now'
                                  '${_plugin!['customOrder'] == true ? ', in your custom order' : ', shuffled each time'}. '
                                  'Its titles, order, heading, height, autoplay, ratings and library filters are all set '
                                  'on the plugin page in the Jellyfin dashboard.',
                      style: const TextStyle(color: kText2, height: 1.4),
                    ),
                  ),
                ]),
              ],
              if (_c.mode == 'collection') ...[
                _label('Collection or library'),
                _card([
                  _row(
                    _c.collectionName ?? 'Choose one',
                    _collections == null
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : DropdownButton<String>(
                            value: _collections!.any((x) => x.id == _c.collectionId)
                                ? _c.collectionId
                                : null,
                            hint: const Text('Select'),
                            underline: const SizedBox(),
                            items: [
                              for (final x in _collections!)
                                DropdownMenuItem(
                                    value: x.id,
                                    child: Text(x.name, overflow: TextOverflow.ellipsis)),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              final it = _collections!.firstWhere((x) => x.id == v);
                              setState(() =>
                                  _c = _c.copyWith(collectionId: v, collectionName: it.name));
                            },
                          ),
                  ),
                ]),
              ],
              if (exclusives) ...[
                _label('Look'),
                _card([
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                    child: TextField(
                      controller: _heading,
                      decoration: const InputDecoration(
                          labelText: 'Heading', hintText: 'Exclusives'),
                    ),
                  ),
                  _row(
                    'Titles shown',
                    Seg<int>(
                      value: _c.count,
                      options: const [(3, Text('3')), (5, Text('5')), (7, Text('7')), (10, Text('10'))],
                      onChanged: (v) => setState(() => _c = _c.copyWith(count: v)),
                    ),
                  ),
                  _row(
                    'Banner height',
                    Seg<double>(
                      value: _c.height,
                      options: const [
                        (280.0, Text('Small')),
                        (360.0, Text('Normal')),
                        (440.0, Text('Large')),
                        (520.0, Text('Huge')),
                      ],
                      onChanged: (v) => setState(() => _c = _c.copyWith(height: v)),
                    ),
                  ),
                  _row(
                    'Auto-advance',
                    Seg<int>(
                      value: _c.autoplay,
                      options: const [
                        (0, Text('Off')),
                        (5, Text('5 s')),
                        (10, Text('10 s')),
                        (15, Text('15 s')),
                      ],
                      onChanged: (v) => setState(() => _c = _c.copyWith(autoplay: v)),
                    ),
                  ),
                  _row(
                    'Include titles already watched',
                    Switch(
                      value: _c.showPlayed,
                      onChanged: (v) => setState(() => _c = _c.copyWith(showPlayed: v)),
                    ),
                  ),
                ]),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                ),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.public),
                    label: const Text('Save for everyone'),
                    style: FilledButton.styleFrom(minimumSize: const Size(200, 48)),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                      onPressed: _saving ? null : _reset, child: const Text('Back to default')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}