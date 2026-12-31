import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../disk_cache.dart';
import '../screens/collection_screen.dart';
import '../screens/detail_screen.dart';
import '../screens/list_screen.dart';
import '../screens/player_screen.dart';
import '../screens/series_screen.dart';
import '../theme.dart';

/// Bumped when you come back from browsing or playing, so Home refreshes.
final ValueNotifier<int> libraryChanged = ValueNotifier<int>(0);

/// Which main tab is showing (0 = Home). Lets animated parts rest while you are elsewhere.
final ValueNotifier<int> shellTab = ValueNotifier<int>(0);

String fmt(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '${d.inMinutes}:$s';
}

/// 1 h 55 min
String fmtRuntime(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

void openItem(BuildContext context, Item item) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => item.isPlayable
          ? DetailScreen(item: item)
          : (item.type == 'Series' || item.type == 'Season')
              ? SeriesScreen(item: item)
              : item.type == 'BoxSet'
                  ? CollectionScreen(item: item)
                  : ListScreen(parent: item),
    ),
  ).then((_) => libraryChanged.value++);
}

class PosterCard extends StatefulWidget {
  final Item item;
  final double width;
  final VoidCallback? onLongPress;
  final bool showType; // show "2002 · Movie" under the title
  final String? caption; // the line under the title, when the usual one doesn't fit the page
  final bool forceWide; // 16:9 even for a movie (its backdrop), so a mixed row stays one height
  final bool playDirect; // Continue watching: a tap resumes playback instead of opening Details
  const PosterCard({
    super.key,
    required this.item,
    this.playDirect = false,
    this.width = 130,
    this.onLongPress,
    this.showType = false,
    this.caption,
    this.forceWide = false,
  });

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hover = false, _focus = false, _down = false;

  void _open() {
    if (!widget.playDirect) return openItem(context, widget.item);
    final r = widget.item.resumePosition;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            PlayerScreen(item: widget.item, start: r > const Duration(seconds: 10) ? r : Duration.zero),
      ),
    ).then((_) => libraryChanged.value++);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final wide = item.isWide || widget.forceWide;
    final w = wide ? widget.width * 1.75 : widget.width;
    // a movie shown wide uses its backdrop when it has one, not a cropped poster
    final backdrop = !item.isWide && wide ? item.backdropOwnerId : null;
    final still = Motion.reduced(context);
    final lift = _down ? 0.98 : (_hover || _focus) && !still ? 1.03 : 1.0;
    final left = item.progress != null && item.runtime > Duration.zero
        ? item.runtime - item.resumePosition
        : null;
    final second = widget.caption ?? (widget.showType
        ? [if (item.year != null) '${item.year}', item.typeLabel].join(' · ')
        : left != null && left > const Duration(minutes: 1)
            ? ['${fmtRuntime(left)} left', if (item.subtitle.isNotEmpty) item.subtitle].join(' · ')
            : item.subtitle);
    return SizedBox(
      width: w,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _open())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _open,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          onLongPress: widget.onLongPress,
          onSecondaryTap: widget.onLongPress,
          child: Semantics(
            button: true,
            label: widget.playDirect
                ? 'Play ${item.name}'
                : [item.name, if (item.collectionSize case final n?) '$n in collection'].join(', '),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedScale(
                  scale: lift,
                  duration: Motion.standard,
                  curve: Motion.curve,
                  child: AspectRatio(
                    aspectRatio: wide ? 16 / 9 : 2 / 3,
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(kRadiusArt + 3),
                        border: _focus ? Border.all(color: kText1, width: 2) : null,
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(_focus ? 3 : 0),
                        child: _art(item, backdrop),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.label),
                if (second.isNotEmpty)
                  Text(second, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.caption),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _badge(Widget child) => Container(
        height: 18,
        constraints: const BoxConstraints(minWidth: 18),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(color: const Color(0xBF09090C), borderRadius: BorderRadius.circular(9)),
        child: Center(widthFactor: 1, child: child),
      );

  Widget _art(Item item, String? backdrop) => ClipRRect(
        borderRadius: BorderRadius.circular(kRadiusArt),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: kSurface),
            if (backdrop != null || item.hasPrimary)
              serverImage(
                backdrop != null
                    ? api.imageUrl(backdrop, type: 'Backdrop', h: 300)
                    : api.imageUrl(item.id),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox(),
              )
            else
              const Center(child: Icon(Icons.movie_outlined, color: kText3, size: 32)),
            // 1 px inner highlight so dark artwork doesn't melt into the page
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(kRadiusArt),
                border: Border.all(color: kLine),
              ),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: Row(spacing: 4, children: [
                if (item.played) _badge(const Icon(Icons.check_rounded, size: 12, color: kText1)),
                if (item.collectionSize case final n?)
                  _badge(Text('$n',
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                          fontSize: 11, height: 1, fontWeight: FontWeight.w700, color: kText1))),
              ]),
            ),
            if (item.progress != null)
              Positioned(
                left: 6,
                right: 6,
                bottom: 6,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(value: item.progress, minHeight: 3),
                ),
              ),
            if (widget.playDirect)
              Center(
                child: AnimatedOpacity(
                  opacity: _hover || _focus ? 1 : 0,
                  duration: Motion.standard,
                  child: const _GlassPlay(),
                ),
              ),
          ],
        ),
      );
}

/// Frosted round play button shown over a Continue watching card on hover.
class _GlassPlay extends StatelessWidget {
  const _GlassPlay();

  @override
  Widget build(BuildContext context) => ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.38)),
            ),
            child: const Icon(Icons.play_arrow_rounded, size: 32, color: Colors.white),
          ),
        ),
      );
}

/// A centred message for empty results and errors, with an optional action.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: kText3),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: T.section),
              if (message != null) ...[
                const SizedBox(height: 8),
                Text(message!, textAlign: TextAlign.center, style: T.body.copyWith(fontSize: 14)),
              ],
              if (onAction != null) ...[
                const SizedBox(height: 20),
                OutlinedButton(onPressed: onAction, child: Text(actionLabel ?? 'Try again')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Turns an exception into a sentence for people.
String friendlyError(Object e) {
  final s = '$e'.replaceFirst('Exception: ', '');
  if (s.contains('SocketException') || s.contains('ClientException') || s.contains('TimeoutException')) {
    return "Can't reach the server. Check the connection and try again.";
  }
  return s;
}

/// Exactly what a row of cards needs: picture, gap, title and one line under it, list padding.
double rowHeight(BuildContext context, {bool wide = false}) {
  final cw = posterWidth(context);
  final ts = MediaQuery.textScalerOf(context);
  final pic = wide ? cw * 1.75 * 9 / 16 : cw * 1.5;
  return pic + 8 + (ts.scale(13) + ts.scale(12)) * 1.45 + 20;
}

/// A titled row of cards that scrolls sideways: by swipe or drag, and with a mouse also by the
/// arrows at its edges, which only show while there is more on that side.
class SideRow extends StatefulWidget {
  final String title;
  final String? note; // a sentence under the title
  final int? count;
  final bool wide; // 16:9 cards
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  const SideRow({
    super.key,
    required this.title,
    this.note,
    this.count,
    this.wide = false,
    required this.itemCount,
    required this.itemBuilder,
  });

  @override
  State<SideRow> createState() => _SideRowState();
}

class _SideRowState extends State<SideRow> {
  final _sc = ScrollController();
  bool _hover = false;

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _scrollBy(int dir) {
    final p = _sc.position;
    _sc.animateTo(
      (p.pixels + p.viewportDimension * 0.8 * dir).clamp(0.0, p.maxScrollExtent),
      duration: Motion.reduced(context) ? const Duration(milliseconds: 1) : const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Widget _arrow(int dir) => Positioned(
        top: 10,
        height: rowHeight(context, wide: widget.wide) - 60, // beside the pictures, not the titles
        left: dir < 0 ? 6 : null,
        right: dir > 0 ? 6 : null,
        child: ListenableBuilder(
          listenable: _sc,
          builder: (_, __) {
            final p = _sc.hasClients && _sc.position.hasContentDimensions ? _sc.position : null;
            final more = p != null && (dir < 0 ? p.pixels > 1 : p.pixels < p.maxScrollExtent - 1);
            if (!_hover || !more) return const SizedBox.shrink();
            return Center(
              child: IconButton.filled(
                tooltip: dir < 0 ? 'Back' : 'More',
                style: IconButton.styleFrom(backgroundColor: Colors.black87, foregroundColor: kText1),
                onPressed: () => _scrollBy(dir),
                icon: Icon(dir < 0 ? Icons.chevron_left : Icons.chevron_right),
              ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(gutter(context), 28, gutter(context), 4),
            child: Text.rich(TextSpan(text: widget.title, style: T.section, children: [
              if (widget.count != null)
                TextSpan(text: '  ${widget.count}', style: T.caption.copyWith(fontSize: 14)),
            ])),
          ),
          if (widget.note != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter(context)),
              child: Text(widget.note!, style: const TextStyle(color: kText3, fontSize: 13)),
            ),
          if (widget.itemCount > 0 || widget.note == null) // room is kept while loading, not under an error
          MouseRegion(
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: SizedBox(
              height: rowHeight(context, wide: widget.wide),
              child: Stack(clipBehavior: Clip.none, children: [
                ListView.separated(
                  controller: _sc,
                  // vertical room so the 1.03 focus scale and outline aren't clipped
                  padding: EdgeInsets.symmetric(horizontal: gutter(context), vertical: 10),
                  clipBehavior: Clip.none,
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.itemCount,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: widget.itemBuilder,
                ),
                _arrow(-1),
                _arrow(1),
              ]),
            ),
          ),
        ],
      );
}

class ItemRow extends StatefulWidget {
  final String title;
  final Future<List<Item>> Function() loader;
  final bool wide; // only used for the loading placeholder size
  final bool removable; // press and hold offers "Remove from Continue watching"
  final bool playDirect; // a tap plays instead of opening Details

  /// Home's rows: the name the answer is kept under, shown at once at the next start. These rows
  /// also reload when [libraryChanged] fires, with the old cards on screen until the new ones are in.
  final String? keep;
  const ItemRow({
    super.key,
    required this.title,
    required this.loader,
    this.wide = false,
    this.removable = false,
    this.playDirect = false,
    this.keep,
  });

  @override
  State<ItemRow> createState() => _ItemRowState();
}

class _ItemRowState extends State<ItemRow> with AutomaticKeepAliveClientMixin {
  late List<Item>? _items = widget.keep == null ? null : api.kept(widget.keep!);
  int _fails = 0, _seq = 0;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    if (widget.keep != null) libraryChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    _again?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _again?.cancel();
    final my = ++_seq;
    try {
      final r = await widget.loader();
      if (!mounted || my != _seq) return;
      _fails = 0;
      setState(() => _items = r);
    } catch (_) {
      if (!mounted || my != _seq) return;
      if (widget.keep == null || ++_fails > 4) {
        if (_items == null) setState(() => _items = const []); // give up: hide the row
      } else {
        _again = Timer(Duration(seconds: 2 * _fails), _load);
      }
    }
  }

  // Stay built when scrolled off screen: otherwise scrolling back up refetches the row and
  // swaps a placeholder for it mid-scroll, which stutters.
  @override
  bool get wantKeepAlive => true;

  Future<void> _confirmRemove(Item it) async {
    final ok = await confirmAction(
      context,
      title: 'Remove from Continue watching?',
      message: '"${it.type == 'Episode' ? (it.seriesName ?? it.name) : it.name}" will leave this row. '
          'It stays in your watch history.',
      confirm: 'Remove',
      destructive: true,
    );
    if (!ok) return;
    try {
      await api.removeFromResume(it.id);
      libraryChanged.value++;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  Widget _title() => Padding(
        padding: EdgeInsets.fromLTRB(gutter(context), 28, gutter(context), 4),
        child: Text(widget.title, style: T.section),
      );

  Widget _skeleton() {
    final cw = posterWidth(context) * (widget.wide ? 1.75 : 1);
    final ch = widget.wide ? cw * 9 / 16 : cw * 1.5;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(),
        SizedBox(
          height: rowHeight(context, wide: widget.wide),
          child: ListView.separated(
            physics: const NeverScrollableScrollPhysics(),
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: gutter(context), vertical: 10),
            itemCount: 8,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, __) => Align(
              alignment: Alignment.topCenter,
              child: Container(
                width: cw,
                height: ch,
                decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(kRadiusArt)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final items = _items;
    if (items == null) return _skeleton();
    if (items.isEmpty) return const SizedBox.shrink();
    final allWide = widget.wide || items.every((i) => i.isWide);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(),
        // no arrow buttons: drag or swipe the row (mouse drag works on desktop)
        SizedBox(
          height: rowHeight(context, wide: allWide),
          child: ListView.separated(
            // vertical room so the 1.03 focus scale and outline aren't clipped
            padding: EdgeInsets.symmetric(horizontal: gutter(context), vertical: 10),
            clipBehavior: Clip.none,
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, i) => PosterCard(
              key: ValueKey(items[i].id),
              item: items[i],
              forceWide: widget.wide,
              width: posterWidth(context),
              onLongPress: widget.removable ? () => _confirmRemove(items[i]) : null,
              playDirect: widget.playDirect,
            ),
          ),
        ),
      ],
    );
  }
}

/// Asks before an action: a bottom sheet on phones and tablets, a dialog from 800 px.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool destructive = false,
}) async {
  final confirmBtn = (BuildContext ctx) => destructive
      ? TextButton(
          style: TextButton.styleFrom(foregroundColor: kDanger),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm))
      : FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(confirm));
  if (isWide(context)) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          confirmBtn(ctx),
        ],
      ),
    );
    return ok == true;
  }
  final ok = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: T.titleM.copyWith(fontSize: 20)),
          const SizedBox(height: 8),
          Text(message, style: T.body),
          const SizedBox(height: 24),
          Row(children: [
            Expanded(
                child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel'))),
            const SizedBox(width: 12),
            Expanded(child: confirmBtn(ctx)),
          ]),
        ],
      ),
    ),
  );
  return ok == true;
}

/// Bumped when the profile picture changes, so every avatar loads the new one.
final ValueNotifier<int> avatarVersion = ValueNotifier<int>(0);

/// The signed-in user's Jellyfin picture in a circle, or the first letter of the name without one.
class UserAvatar extends StatelessWidget {
  final double size;
  final VoidCallback? onTap;
  final String? tooltip;
  const UserAvatar({super.key, this.size = 34, this.onTap, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final name = (api.userName ?? '').trim();
    final initial = Container(
      color: kSurface3,
      alignment: Alignment.center,
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(),
          style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.w700, color: kText1)),
    );
    // decode at the size it is shown: the server sends animated pictures at full size
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    // own layer, so an animated picture repaints only this circle, not the page under it
    final circle = RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: avatarVersion,
        builder: (_, v, __) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white24)),
          child: ClipOval(
            child: api.userId == null
                ? initial
                : serverImage(
                    // &v= skips the cached copy after a change
                    '${api.userImageUrl(api.userId!, h: (size * 3).round())}&v=$v',
                    fit: BoxFit.cover,
                    cacheWidth: px,
                    cacheHeight: px,
                    errorBuilder: (_, __, ___) => initial,
                  ),
          ),
        ),
      ),
    );
    if (onTap == null) return circle;
    final tip = tooltip ?? (name.isEmpty ? 'Settings' : '$name · Settings');
    return Tooltip(
      message: tip,
      child: Semantics(
        button: true,
        label: tip,
        excludeSemantics: true,
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          // 44 dp target around the visible circle
          child: Padding(padding: EdgeInsets.all((44 - size).clamp(0, 22) / 2), child: circle),
        ),
      ),
    );
  }
}

/// Lets the user pick a new profile picture, or remove it, and saves it on the Jellyfin server.
Future<void> changeAvatar(BuildContext context) async {
  final wide = isWide(context);
  Widget option(BuildContext ctx, IconData icon, String label, String value, {Color? color}) => ListTile(
        leading: Icon(icon, color: color),
        title: Text(label, style: TextStyle(color: color)),
        onTap: () => Navigator.pop(ctx, value),
      );
  List<Widget> options(BuildContext ctx) => [
        option(ctx, Icons.image_outlined, 'Choose a new picture', 'pick'),
        option(ctx, Icons.delete_outline_rounded, 'Remove picture', 'remove', color: kDanger),
      ];
  final choice = wide
      ? await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Profile picture'),
            children: options(ctx),
          ),
        )
      : await showModalBottomSheet<String>(
          context: context,
          useSafeArea: true,
          builder: (ctx) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Profile picture', style: T.titleM.copyWith(fontSize: 20))),
              ),
              ...options(ctx),
            ]),
          ),
        );
  if (choice == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String s) => messenger?.showSnackBar(SnackBar(content: Text(s)));
  try {
    if (choice == 'remove') {
      await api.removeUserImage();
      diskCache.forgetAvatars();
      avatarVersion.value++;
      say('Picture removed');
      return;
    }
    // compression makes phones hand over a JPEG, never HEIC (Jellyfin can't show HEIC)
    final file = await FilePicker.pickFile(
        dialogTitle: 'Choose a profile picture', type: FileType.image, compressionQuality: 90);
    if (file == null) return;
    final bytes = await file.xFile.readAsBytes();
    if (bytes.length > 10 * 1024 * 1024) {
      say('That picture is over 10 MB. Choose a smaller one.');
      return;
    }
    final mime = imageMime(bytes);
    if (mime == null) {
      say('Choose a JPEG, PNG, WebP or GIF picture.');
      return;
    }
    await api.setUserImage(bytes, mime);
    diskCache.forgetAvatars();
    avatarVersion.value++;
    say('Picture updated');
  } catch (e) {
    say(friendlyError(e));
  }
}

/// The picture's type from its first bytes (a file name can lie); null when it isn't one Jellyfin takes.
String? imageMime(List<int> b) {
  bool starts(List<int> sig) => b.length >= sig.length && Iterable.generate(sig.length).every((i) => b[i] == sig[i]);
  if (starts([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (starts([0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (starts([0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (b.length >= 12 && starts([0x52, 0x49, 0x46, 0x46]) && String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') {
    return 'image/webp';
  }
  return null;
}

// A main page (History, Leaderboard) opened on its own, with a back button over it.
class SubPage extends StatelessWidget {
  final Widget child;
  const SubPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: pageBackground(),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(backgroundColor: Colors.transparent, toolbarHeight: 48),
        body: child,
      ),
    );
  }
}

/// The top bar of pages that open over artwork: transparent, with a 44 px back button on a dark disc.
PreferredSizeWidget overlayBar(BuildContext context) => AppBar(
      backgroundColor: Colors.transparent,
      automaticallyImplyLeading: false,
      leading: Navigator.canPop(context)
          ? Center(
              child: IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.arrow_back_rounded),
                style: IconButton.styleFrom(
                  backgroundColor: kBg.withValues(alpha: 0.55),
                  foregroundColor: kText1,
                  fixedSize: const Size(44, 44),
                ),
              ),
            )
          : null,
    );

/// Grid of portrait posters: columns about 1.2 poster widths wide, each cell tall enough for
/// the poster and its two text lines at the current text size.
SliverGridDelegate posterGrid(BuildContext context) {
  final max = posterWidth(context) * 1.2;
  final ts = MediaQuery.textScalerOf(context);
  return SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: max,
    mainAxisExtent: max * 1.5 + 8 + (ts.scale(13) + ts.scale(12)) * 1.45 + 6,
    crossAxisSpacing: 12,
    mainAxisSpacing: 16,
  );
}
