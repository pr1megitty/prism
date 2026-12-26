import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../disk_cache.dart';
import '../screens/player_screen.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/media_widgets.dart';
import 'watch_team.dart';

/// The app's navigator, for the popup that sits above every page.
final appNavigator = GlobalKey<NavigatorState>();

String _why(Object e) =>
    e is PluginError ? 'That did not work. Please try again.' : friendlyError(e);

void _say(BuildContext context, String s) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(s)));

bool _joining = false;

/// Opens the owner's video at the place where they are.
Future<void> joinTeam(NavigatorState nav, String id) async {
  final itemId = watchTeam.team(id)?.stream?.itemId;
  if (itemId == null || _joining) return;
  _joining = true;
  try {
    final item = await api.item(itemId).timeout(const Duration(seconds: 15));
    final s = watchTeam.team(id)?.stream;
    if (s == null || !nav.mounted) return;
    nav.push(MaterialPageRoute(
        builder: (_) => PlayerScreen(
            item: item, start: Duration(milliseconds: (watchTeam.livePosition(s) * 1000).round()), team: id)));
  } catch (e) {
    if (nav.mounted) _say(nav.context, friendlyError(e));
  } finally {
    _joining = false;
  }
}

/// People icon beside the avatar. Only there when the server has the Watch Team plugin.
class TeamButton extends StatelessWidget {
  const TeamButton({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: watchTeam,
        builder: (context, _) {
          if (!watchTeam.available) return const SizedBox.shrink();
          return IconButton(
            tooltip: 'Watch Team${watchTeam.voice != null ? ', you are in voice chat' : ''}'
                '${watchTeam.news ? ', something new' : ''}',
            style: IconButton.styleFrom(
                minimumSize: const Size.square(44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap, // the avatar's height
                foregroundColor: watchTeam.voice != null ? kAccentText : kText1),
            onPressed: () => openTeams(context),
            icon: Badge(
              isLabelVisible: watchTeam.news,
              backgroundColor: kAccent,
              smallSize: 9,
              child: const Icon(Icons.groups_outlined, size: 26),
            ),
          );
        },
      );
}

/// A page on phones and tablets, a dialog from 800 px.
void openTeams(BuildContext context) {
  if (isWide(context)) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440, maxHeight: 640), child: const TeamScreen()),
      ),
    );
  } else {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamScreen()));
  }
}

class TeamFace extends StatelessWidget {
  final TeamPerson person;
  final double size;
  const TeamFace(this.person, {super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final letter = Container(
      color: kSurface3,
      alignment: Alignment.center,
      child: Text(person.name.isEmpty ? '?' : person.name.characters.first.toUpperCase(),
          style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.w700, color: kText1)),
    );
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: person.image
            ? serverImage(api.userImageUrl(person.id, h: (size * 3).round()),
                fit: BoxFit.cover, cacheWidth: px, cacheHeight: px, errorBuilder: (_, __, ___) => letter)
            : letter,
      ),
    );
  }
}

Future<void> toggleVoice(BuildContext context, String team) async {
  final v = watchTeam.voice;
  if (v != null && v.team == team) {
    v.toggleMute();
    return;
  }
  try {
    await watchTeam.joinVoice(team);
  } catch (e) {
    if (context.mounted) _say(context, WatchTeam.voiceProblem(e));
  }
}

/// Who is in the voice chat, and the buttons to join, mute and leave.
class VoiceBar extends StatelessWidget {
  final Team team;
  const VoiceBar(this.team, {super.key});

  Widget _chip(TeamVoiceMember m, bool talks) => Container(
        padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: talks ? kAccentText : Colors.transparent, width: 1.5),
        ),
        child: Semantics(
          label: '${m.user.name}, ${m.muted ? 'muted' : (talks ? 'talking' : 'in voice chat')}',
          excludeSemantics: true,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            TeamFace(m.user, size: 24),
            const SizedBox(width: 6),
            Text(m.user.id == watchTeam.me ? 'You' : m.user.name, style: T.caption.copyWith(color: kText1)),
            const SizedBox(width: 4),
            Icon(m.muted ? Icons.mic_off_rounded : Icons.mic_rounded, size: 14, color: m.muted ? kText3 : kText2),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!watchTeam.voiceAllowed) return const SizedBox.shrink();
    final v = watchTeam.voice?.team == team.id ? watchTeam.voice : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (team.voice.isNotEmpty) ...[
        ValueListenableBuilder<Set<String>>(
          valueListenable: v?.talking ?? _nobody,
          builder: (_, talking, __) => Wrap(
              spacing: 6, runSpacing: 6, children: [for (final m in team.voice) _chip(m, talking.contains(m.id))]),
        ),
        const SizedBox(height: 8),
      ],
      if (v == null)
        FilledButton.tonalIcon(
          onPressed: () => toggleVoice(context, team.id),
          icon: const Icon(Icons.mic_none_rounded),
          label: const Text('Join voice'),
        )
      else
        Row(children: [
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: v.id == null ? null : v.toggleMute,
              icon: Icon(v.muted ? Icons.mic_off_rounded : Icons.mic_rounded),
              label: Text(v.id == null ? 'Connecting…' : (v.muted ? 'Unmute' : 'Mute')),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: kDanger),
            onPressed: watchTeam.leaveVoice,
            child: const Text('Leave voice'),
          ),
        ]),
      if (v != null) const _VoiceVolume(),
    ]);
  }
}

/// How loud the others are. The movie keeps its own volume.
class _VoiceVolume extends StatefulWidget {
  const _VoiceVolume();
  @override
  State<_VoiceVolume> createState() => _VoiceVolumeState();
}

class _VoiceVolumeState extends State<_VoiceVolume> {
  @override
  Widget build(BuildContext context) {
    final v = settings.voiceVolume;
    return Row(children: [
      Text('Voice volume', style: T.caption),
      Expanded(
        child: Slider(
          value: v,
          max: 2,
          divisions: 20,
          semanticFormatterCallback: (v) => 'Voice volume ${(v * 100).round()}%',
          onChanged: (v) {
            setState(() => settings.voiceVolume = v);
            watchTeam.voice?.volume = v;
          },
          onChangeEnd: (_) => settings.save(),
        ),
      ),
      SizedBox(width: 40, child: Text('${(v * 100).round()}%', textAlign: TextAlign.end, style: T.caption)),
    ]);
  }
}

final _nobody = ValueNotifier<Set<String>>(const {});

String teamNames(Iterable<TeamPerson> l) =>
    l.map((p) => p.id == watchTeam.me ? 'You' : p.name).join(', ');

/// Teams, invitations, members and chat.
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key});
  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> {
  String? _chat; // the team whose chat is open
  String? _invite; // the team people are invited to
  final _name = TextEditingController(), _find = TextEditingController();
  List<TeamPerson>? _people;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    watchTeam.refresh();
  }

  @override
  void dispose() {
    _name.dispose();
    _find.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) _say(context, _why(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sure(String title, String message, String yes, Future<void> Function() f) async {
    if (await confirmAction(context, title: title, message: message, confirm: yes, destructive: true)) await _do(f);
  }

  Future<void> _openInvite(Team t) async {
    _find.clear();
    setState(() {
      _invite = t.id;
      _people = null;
    });
    try {
      final l = await watchTeam.people();
      if (mounted) setState(() => _people = l);
    } catch (e) {
      if (!mounted) return;
      setState(() => _invite = null);
      _say(context, _why(e));
    }
  }

  void _back() {
    if (_chat != null || _invite != null) {
      setState(() => _chat = _invite = null);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: watchTeam,
        builder: (context, _) {
          final chat = _chat == null ? null : watchTeam.team(_chat!);
          final invite = _invite == null ? null : watchTeam.team(_invite!);
          final home = chat == null && invite == null;
          return PopScope(
            canPop: home,
            onPopInvokedWithResult: (did, _) {
              if (!did) _back();
            },
            child: Scaffold(
              backgroundColor: isWide(context) ? kSurface2 : kBg,
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                leading: IconButton(
                    tooltip: home && isWide(context) ? 'Close' : 'Back',
                    onPressed: home ? () => Navigator.of(context).pop() : _back,
                    icon: Icon(home && isWide(context) ? Icons.close_rounded : Icons.arrow_back_rounded)),
                title: Text(chat?.name ?? (invite != null ? 'Invite people' : 'Watch Team'),
                    style: T.titleM.copyWith(fontSize: 20)),
              ),
              body: chat != null
                  ? TeamChat(teamId: chat.id)
                  : invite != null
                      ? _inviteList(invite)
                      : _home(),
            ),
          );
        },
      );

  Widget _card(List<Widget> children) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Material(
          color: isWide(context) ? kSurface3 : kSurface,
          borderRadius: BorderRadius.circular(kRadius),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      );

  Widget _head(Team t) => ListTile(
        leading: TeamFace(t.owner, size: 40),
        title: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(t.isOwner ? 'Your team' : 'Run by ${t.owner.name}'),
        trailing: IconButton(
          tooltip: watchTeam.unread(t) > 0 ? 'Chat, new messages' : 'Chat',
          onPressed: () => setState(() => _chat = t.id),
          icon: Badge(
            isLabelVisible: watchTeam.unread(t) > 0,
            backgroundColor: kAccent,
            textColor: kOnAccent,
            label: Text('${watchTeam.unread(t)}'),
            child: const Icon(Icons.chat_bubble_outline_rounded),
          ),
        ),
      );

  Widget _voice(Team t) => watchTeam.voiceAllowed
      ? Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), child: VoiceBar(t))
      : const SizedBox.shrink();

  Widget _live(Team t) {
    final s = t.stream;
    if (s == null) return const SizedBox.shrink();
    final note = s.itemId == null
        ? 'Watching something your account can’t open'
        : (s.app ? null : 'This file is over the size limit your server set for PR1ME');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(children: [
        const Icon(Icons.play_circle_outline_rounded, size: 20, color: kText2),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.itemId == null ? note! : s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: T.label),
            if (s.itemId != null && note != null) Text(note, style: T.caption),
            Text('Watching: ${teamNames(t.watching)}', maxLines: 2, overflow: TextOverflow.ellipsis, style: T.caption),
          ]),
        ),
        if (!t.isOwner && s.canJoin) ...[
          const SizedBox(width: 12),
          FilledButton(
            onPressed: () {
              final nav = appNavigator.currentState ?? Navigator.of(context);
              nav.pop();
              joinTeam(nav, t.id);
            },
            child: const Text('Join'),
          ),
        ],
      ]),
    );
  }

  Widget _person(Team t, TeamPerson p, {required bool invited}) => ListTile(
        dense: true,
        leading: TeamFace(p, size: 32),
        title: Text(p.name, style: T.label),
        subtitle: invited ? const Text('Invited') : null,
        trailing: TextButton(
          onPressed: _busy
              ? null
              : invited
                  ? () => _do(() => watchTeam.remove(t.id, p.id))
                  : () => _sure('Remove ${p.name}?', 'They can no longer join what you watch.', 'Remove',
                      () => watchTeam.remove(t.id, p.id)),
          child: Text(invited ? 'Cancel' : 'Remove'),
        ),
      );

  Widget _home() {
    final own = watchTeam.own;
    final others = watchTeam.teams.where((t) => !t.isOwner);
    return ListView(
      padding: EdgeInsets.fromLTRB(0, 8, 0, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        for (final i in watchTeam.invites)
          _card([
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Text('${i.owner.name} invited you to ${i.name}', style: T.label),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(children: [
                Expanded(
                    child: FilledButton(
                        onPressed: _busy ? null : () => _do(() => watchTeam.accept(i.id)), child: const Text('Join team'))),
                const SizedBox(width: 12),
                Expanded(
                    child: OutlinedButton(
                        onPressed: _busy ? null : () => _do(() => watchTeam.leave(i.id)), child: const Text('Decline'))),
              ]),
            ),
          ]),
        if (own == null) _create() else _own(own),
        for (final t in others)
          _card([
            _head(t),
            _live(t),
            _voice(t),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: TextButton(
                  style: TextButton.styleFrom(foregroundColor: kText2),
                  onPressed: _busy
                      ? null
                      : () => _sure('Leave ${t.name}?', 'You need a new invitation to come back.', 'Leave',
                          () => watchTeam.leave(t.id)),
                  child: const Text('Leave team'),
                ),
              ),
            ),
          ]),
      ],
    );
  }

  Widget _create() {
    void go() => _do(() => watchTeam.create(_name.text.trim()));
    return _card([
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Watch together', style: T.titleM.copyWith(fontSize: 18)),
          const SizedBox(height: 8),
          const Text('Create a team, invite people, then play anything. They get a popup to join you.', style: T.body),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            maxLength: 40,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => go(),
            decoration: const InputDecoration(labelText: 'Team name', counterText: ''),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : go, child: const Text('Create team')),
        ]),
      ),
    ]);
  }

  Widget _own(Team t) => _card([
        _head(t),
        _live(t),
        _voice(t),
        if (watchTeam.canHost)
          SwitchListTile(
            title: const Text('Share what I watch'),
            subtitle: Text(t.sharing ? 'Your team can join any video you play' : 'Off: you watch alone'),
            value: t.sharing,
            onChanged: _busy ? null : (v) => _do(() => watchTeam.setSharing(t.id, v)),
          )
        else
          const ListTile(
            leading: Icon(Icons.info_outline_rounded),
            title: Text('Sharing from PR1ME needs a newer plugin'),
            subtitle: Text('Ask your server’s admin to update Watch Team. You can already join others.'),
          ),
        for (final p in t.members) _person(t, p, invited: false),
        for (final p in t.invited) _person(t, p, invited: true),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(children: [
            Expanded(
              child: FilledButton.icon(
                  onPressed: () => _openInvite(t),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('Invite people')),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: kDanger),
              onPressed: _busy
                  ? null
                  : () => _sure('Delete ${t.name}?', 'The team and its chat are gone for everyone.', 'Delete',
                      () => watchTeam.delete(t.id)),
              child: const Text('Delete'),
            ),
          ]),
        ),
      ]);

  Widget _inviteList(Team t) {
    final all = _people;
    if (all == null) return const Center(child: CircularProgressIndicator());
    final taken = {for (final p in [...t.members, ...t.invited]) p.id};
    final q = _find.text.trim().toLowerCase();
    final hits = all.where((p) => !taken.contains(p.id) && p.name.toLowerCase().contains(q)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: TextField(
          controller: _find,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Find someone'),
        ),
      ),
      Expanded(
        child: hits.isEmpty
            ? const Center(child: Text('Nobody left to invite', style: T.body))
            : ListView.builder(
                itemCount: hits.length,
                itemBuilder: (_, i) => ListTile(
                  leading: TeamFace(hits[i]),
                  title: Text(hits[i].name),
                  trailing: FilledButton.tonal(
                    onPressed: _busy ? null : () => _do(() => watchTeam.invite(t.id, hits[i].id)),
                    child: const Text('Invite'),
                  ),
                ),
              ),
      ),
    ]);
  }
}

/// The team's messages and a box to write one. Used on the team page and inside the player.
class TeamChat extends StatefulWidget {
  final String teamId;
  final bool dense;
  const TeamChat({super.key, required this.teamId, this.dense = false});
  @override
  State<TeamChat> createState() => _TeamChatState();
}

class _TeamChatState extends State<TeamChat> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _sending = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final s = _text.text.trim();
    if (s.isEmpty || _sending) return;
    _sending = true;
    _text.clear();
    _focus.requestFocus();
    try {
      await watchTeam.say(widget.teamId, s);
    } catch (e) {
      if (mounted) {
        if (_text.text.isEmpty) _text.text = s; // not lost
        _say(context, _why(e));
      }
    } finally {
      _sending = false;
    }
  }

  Widget _line(TeamLine l) {
    final who = l.user?.name ?? 'Someone';
    if (l.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text('$who ${l.text}', textAlign: TextAlign.center, style: T.caption),
      );
    }
    final mine = l.user?.id == watchTeam.me;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.fromLTRB(mine ? 40 : 0, 3, mine ? 0 : 40, 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
            color: mine ? kAccent.withValues(alpha: 0.32) : Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(kRadiusControl)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!mine) Text(who, style: T.caption.copyWith(color: kAccentLight)),
          Text(l.text, style: const TextStyle(fontSize: 14, height: 1.35, color: kText1)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: watchTeam,
        builder: (context, _) {
          final t = watchTeam.team(widget.teamId);
          if (t == null) return const SizedBox.shrink();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final now = watchTeam.team(widget.teamId);
            if (mounted && now != null) watchTeam.markRead(now);
          });
          final chat = t.chat;
          return Column(children: [
            Expanded(
              child: chat.isEmpty
                  ? const Center(child: Text('No messages yet', style: T.caption))
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      itemCount: chat.length,
                      itemBuilder: (_, i) => _line(chat[chat.length - 1 - i]),
                    ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(12, 4, 4, widget.dense ? 4 : 8 + MediaQuery.paddingOf(context).bottom),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    maxLength: 500,
                    textInputAction: TextInputAction.send,
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: (_) => _send(),
                    onEditingComplete: () {}, // keep the keyboard up
                    decoration: const InputDecoration(hintText: 'Message', counterText: '', isDense: true),
                  ),
                ),
                IconButton(tooltip: 'Send', onPressed: _send, icon: const Icon(Icons.send_rounded)),
              ]),
            ),
          ]);
        },
      );
}

/// "Anna is watching ... Join", above every page but never over a video.
class TeamPopup extends StatefulWidget {
  final Widget child;
  const TeamPopup({super.key, required this.child});
  @override
  State<TeamPopup> createState() => _TeamPopupState();
}

class _TeamPopupState extends State<TeamPopup> {
  final _dismissed = <String>{};
  late final StreamSubscription<String> _notes = watchTeam.notes.listen((s) {
    if (mounted) _say(context, s);
  });

  @override
  void initState() {
    super.initState();
    _notes; // start listening
  }

  @override
  void dispose() {
    _notes.cancel();
    super.dispose();
  }

  void _no(String key) => setState(() => _dismissed.add(key));

  Future<void> _answer(TeamInvite i, bool yes) async {
    _no(i.id);
    try {
      await (yes ? watchTeam.accept(i.id) : watchTeam.leave(i.id));
    } catch (_) {
      if (mounted) setState(() => _dismissed.remove(i.id)); // ask again
    }
  }

  Widget? _content() {
    if (!watchTeam.available || watchTeam.players.value > 0) return null;
    for (final t in watchTeam.teams) {
      final s = t.stream;
      if (t.isOwner || s == null || !s.canJoin || _dismissed.contains(s.id)) continue;
      return _box(
        key: s.id,
        art: ClipRRect(
          borderRadius: BorderRadius.circular(kRadiusArt),
          child: SizedBox(
              width: 48,
              height: 72,
              child: serverImage(api.imageUrl(s.itemId!, h: 220),
                  fit: BoxFit.cover, errorBuilder: (_, __, ___) => ColoredBox(color: kSurface3))),
        ),
        over: '${t.owner.name} is watching',
        title: s.title,
        under: s.subtitle,
        yes: 'Join',
        onYes: () {
          _no(s.id);
          final nav = appNavigator.currentState;
          if (nav != null) joinTeam(nav, t.id);
        },
        no: 'Not now',
        onNo: () => _no(s.id),
      );
    }
    for (final i in watchTeam.invites) {
      if (_dismissed.contains(i.id)) continue;
      return _box(
        key: i.id,
        art: TeamFace(i.owner, size: 44),
        over: '${i.owner.name} invited you to',
        title: i.name,
        under: '',
        yes: 'Join team',
        onYes: () => _answer(i, true),
        no: 'Decline',
        onNo: () => _answer(i, false),
      );
    }
    return null;
  }

  Widget _box({
    required String key,
    required Widget art,
    required String over,
    required String title,
    required String under,
    required String yes,
    required VoidCallback onYes,
    required String no,
    required VoidCallback onNo,
  }) =>
      Material(
        key: ValueKey(key),
        color: kSurface3,
        elevation: 8,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadius), side: const BorderSide(color: kLine)),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            art,
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(over, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.caption.copyWith(color: kText2)),
                Text(title,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: T.label.copyWith(fontSize: 15)),
                if (under.isNotEmpty) Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.caption),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  FilledButton(onPressed: onYes, child: Text(yes)),
                  TextButton(onPressed: onNo, child: Text(no)),
                ]),
              ]),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Stack(children: [
        widget.child,
        ListenableBuilder(
          listenable: Listenable.merge([watchTeam, watchTeam.players]),
          builder: (context, _) {
            final box = _content();
            final wide = isWide(context);
            return Positioned(
              left: wide ? null : 12,
              right: wide ? 24 : 12,
              top: wide ? null : 8,
              bottom: wide ? 24 : null,
              width: wide ? 380 : null,
              child: SafeArea(
                child: AnimatedSwitcher(
                    duration: Motion.standard,
                    child: box == null
                        ? const SizedBox.shrink()
                        : Semantics(key: box.key, liveRegion: true, container: true, child: box)),
              ),
            );
          },
        ),
      ]);
}
