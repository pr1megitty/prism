import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../team/watch_team.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';

/// Admin only: the Watch Team plugin's settings. They are kept in the plugin on the server, so its
/// own page in Jellyfin's dashboard shows the same ones.
class TeamSettingsScreen extends StatefulWidget {
  const TeamSettingsScreen({super.key});
  @override
  State<TeamSettingsScreen> createState() => _TeamSettingsScreenState();
}

class _TeamSettingsScreenState extends State<TeamSettingsScreen> {
  static const _config = '/Plugins/3f1c9a90-6afb-4144-b1dd-d001c0c27f12/Configuration';

  Map<String, dynamic>? _c;
  List<Map> _teams = [];
  List<Map> _users = [];
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await Future.wait([
        api.plugin('GET', _config),
        api.plugin('GET', '/WatchTeam/Admin/Teams'),
        api.plugin('GET', '/Users'),
      ]);
      if (!mounted) return;
      setState(() {
        _c = Map<String, dynamic>.from(r[0] as Map);
        _teams = [for (final t in r[1] as List) t as Map];
        _users = [for (final u in r[2] as List) u as Map];
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  /// Reads the newest settings first, so a change made in the dashboard meanwhile is kept.
  Future<void> _save(void Function(Map<String, dynamic> c) change) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final c = Map<String, dynamic>.from(await api.plugin('GET', _config) as Map);
      change(c);
      await api.plugin('POST', _config, c);
      if (mounted) setState(() => _c = c);
      watchTeam.refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Not saved. ${friendlyError(e)}')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static Set<String> _hidden(Map<String, dynamic> c) => {
        for (final p in '${c['HiddenUserIds'] ?? ''}'.split(','))
          if (p.trim().isNotEmpty) p.trim().replaceAll('-', '').toLowerCase(),
      };

  Future<void> _delete(Map t) async {
    if (!await confirmAction(context,
        title: 'Delete ${t['name']}?',
        message: 'The team and its chat are gone for everyone in it.',
        confirm: 'Delete',
        destructive: true)) {
      return;
    }
    try {
      await api.plugin('DELETE', '/WatchTeam/Admin/Teams/${t['id']}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
    watchTeam.refresh();
    await _load();
  }

  Widget _section(String title, List<Widget> rows) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(title, style: T.label.copyWith(color: kText3)),
          ),
          Material(
            color: kSurface,
            borderRadius: BorderRadius.circular(kRadius),
            clipBehavior: Clip.antiAlias,
            child: Column(children: rows),
          ),
        ]),
      );

  /// The usual choices, plus the current one when the dashboard set something else.
  Widget _limit(String key, List<double> choices) {
    final now = (_c![key] as num?)?.toDouble() ?? 0;
    final all = {...choices, now}.toList()..sort();
    return DropdownButton<double>(
      value: now,
      underline: const SizedBox(),
      items: [for (final v in all) DropdownMenuItem(value: v, child: Text(v == 0 ? 'No limit' : fmtMbps(v)))],
      onChanged: _saving ? null : (v) => _save((c) => c[key] = v),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      appBar: AppBar(title: const Text('Watch Team')),
      body: c == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center, style: T.body),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: _load, child: const Text('Try again')),
                    ]),
            )
          : ListView(padding: const EdgeInsets.only(bottom: 40), children: [
              _section('PR1ME', [
                if (c.containsKey('AppEnabled')) ...[
                  SwitchListTile(
                    title: const Text('Watch Team in PR1ME'),
                    subtitle: const Text('Off hides the button and popups in every PR1ME app. Browsers keep it'),
                    value: c['AppEnabled'] == true,
                    onChanged: _saving ? null : (v) => _save((c) => c['AppEnabled'] = v),
                  ),
                  ListTile(
                    title: const Text('Largest file to share'),
                    subtitle: const Text(
                        'Every viewer downloads the original file: 5 people on a 25 Mbps movie need 125 Mbps of upload'),
                    trailing: _limit('AppMaxMbps', const [0, 5, 10, 15, 20, 30, 50, 80]),
                  ),
                ] else
                  const ListTile(
                    leading: Icon(Icons.info_outline_rounded),
                    title: Text('Update the Watch Team plugin'),
                    subtitle: Text('Sharing from PR1ME and its settings need version 1.2 or later'),
                  ),
              ]),
              _section('Browsers', [
                ListTile(
                  title: const Text('Shared stream quality'),
                  subtitle: const Text('The most each viewer downloads when a team is run from a browser'),
                  trailing: _limit('MaxMbps', const [2, 4, 6, 8, 10, 15, 20]),
                ),
              ]),
              _section('Voice', [
                SwitchListTile(
                  title: const Text('Voice chat'),
                  subtitle: const Text(
                      'In PR1ME and browsers. Members’ devices can see each other’s internet address. '
                      'The connection servers are set in Jellyfin’s dashboard'),
                  value: c['VoiceEnabled'] == true,
                  onChanged: _saving ? null : (v) => _save((c) => c['VoiceEnabled'] = v),
                ),
              ]),
              _section('Who can use it', [
                for (final u in _users)
                  Builder(builder: (_) {
                    final id = '${u['Id']}'.replaceAll('-', '').toLowerCase();
                    return SwitchListTile(
                      title: Text('${u['Name']}'),
                      value: !_hidden(c).contains(id),
                      onChanged: _saving
                          ? null
                          : (v) => _save((c) {
                                final l = _hidden(c);
                                v ? l.remove(id) : l.add(id);
                                c['HiddenUserIds'] = l.join(',');
                              }),
                    );
                  }),
              ]),
              _section('Teams (${_teams.length})', [
                if (_teams.isEmpty) const ListTile(title: Text('Nobody has created a team yet')),
                for (final t in _teams)
                  ListTile(
                    title: Text('${t['name']}${t['live'] == true ? '  ·  watching now' : ''}'),
                    subtitle: Text([
                      'Run by ${t['owner']}',
                      if ((t['members'] as List).isNotEmpty) 'with ${(t['members'] as List).join(', ')}',
                      if (((t['invited'] as num?) ?? 0) > 0) '${t['invited']} invited',
                    ].join('  ·  ')),
                    trailing: IconButton(
                      tooltip: 'Delete team',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => _delete(t),
                    ),
                  ),
              ]),
            ]),
    );
  }
}
