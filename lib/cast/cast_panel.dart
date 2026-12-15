import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../player/panels.dart' show PanelShell;
import 'cast_service.dart';

/// The device the video is being sent to right now, and how far along it is.
class CastSession extends ChangeNotifier {
  CastDevice? device;
  CastStatus? status;
  Timer? _t;

  bool get active => device != null;

  void begin(CastDevice d) {
    device = d;
    status = null;
    _t?.cancel();
    _t = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    notifyListeners();
  }

  Future<void> _poll() async {
    final d = device;
    if (d == null) return;
    final s = d.kind == CastKind.dlna
        ? await castService.dlnaStatus(d)
        : await castService.jellyfinStatus(d.sessionId!);
    if (device != d) return;
    status = s;
    notifyListeners();
  }

  Future<void> playPause() async {
    final d = device;
    if (d == null) return;
    final paused = status?.state == 'paused';
    try {
      if (d.kind == CastKind.dlna) {
        paused ? await castService.dlnaPlay(d) : await castService.dlnaPause(d);
      } else {
        await api.sessionPlaystate(d.sessionId!, paused ? 'Unpause' : 'Pause');
      }
    } catch (_) {}
    _poll();
  }

  Future<void> seekTo(Duration to) async {
    final d = device;
    if (d == null) return;
    if (to < Duration.zero) to = Duration.zero;
    try {
      d.kind == CastKind.dlna
          ? await castService.dlnaSeek(d, to)
          : await api.sessionSeek(d.sessionId!, to);
    } catch (_) {}
    _poll();
  }

  /// Stops the other device and forgets it. Returns where it had got to.
  Future<Duration?> stop() async {
    final d = device;
    if (d == null) return null;
    final at = status?.position;
    try {
      d.kind == CastKind.dlna
          ? await castService.dlnaStop(d)
          : await api.sessionPlaystate(d.sessionId!, 'Stop');
    } catch (_) {}
    _t?.cancel();
    device = null;
    status = null;
    notifyListeners();
    return at;
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }
}

String _clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '${d.inMinutes}:$ss';
}

class CastPanel extends StatefulWidget {
  final CastSession session;

  /// Sends the video to [device]; throws a readable error if the device says no.
  final Future<void> Function(CastDevice device) onCast;

  /// The person ended casting; resume locally at [at] if known.
  final void Function(Duration? at) onStopped;
  const CastPanel({
    super.key,
    required this.session,
    required this.onCast,
    required this.onStopped,
  });

  @override
  State<CastPanel> createState() => _CastPanelState();
}

class _CastPanelState extends State<CastPanel> {
  List<CastDevice> _tv = const [], _jf = const [];
  bool _scanning = true;
  String? _busyId, _error;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
    _scan();
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    final jf = castService.jellyfinDevices();
    final tv = castService.discoverDlna();
    final j = await jf;
    if (mounted) setState(() => _jf = j);
    final t = await tv;
    if (mounted) {
      setState(() {
        _tv = t;
        _scanning = false;
      });
    }
  }

  Future<void> _pick(CastDevice d) async {
    setState(() {
      _busyId = d.id;
      _error = null;
    });
    try {
      await widget.onCast(d);
    } catch (e) {
      if (mounted) {
        setState(() => _error = '${d.name}: ${'$e'.replaceFirst('Exception: ', '')}');
      }
    }
    if (mounted) setState(() => _busyId = null);
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
        child: Text(title.toUpperCase(),
            style: const TextStyle(fontSize: 11, letterSpacing: 1, color: Colors.white38)),
      );

  Widget _deviceRow(CastDevice d) {
    final busy = _busyId == d.id;
    return InkWell(
      onTap: _busyId == null ? () => _pick(d) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            Icon(d.kind == CastKind.dlna ? Icons.tv : Icons.devices, size: 22, color: Colors.white70),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  if ((d.subtitle ?? '').isNotEmpty)
                    Text(d.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Colors.white38)),
                ],
              ),
            ),
            if (busy)
              const SizedBox(
                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ),
      ),
    );
  }

  Widget _remote(CastSession s) {
    final st = s.status;
    final paused = st?.state == 'paused';
    final pos = st?.position ?? Duration.zero;
    final dur = st?.duration ?? Duration.zero;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cast_connected, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Casting to ${s.device!.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (dur > Duration.zero)
            LinearProgressIndicator(
                value: (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0),
                minHeight: 3,
                backgroundColor: Colors.white12)
          else
            const LinearProgressIndicator(minHeight: 3, backgroundColor: Colors.white12),
          const SizedBox(height: 6),
          Text(
            st == null
                ? 'Starting…'
                : st.state == 'loading'
                    ? 'Loading on the device…'
                    : '${_clock(pos)}${dur > Duration.zero ? ' / ${_clock(dur)}' : ''}',
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                  iconSize: 30,
                  onPressed: () => s.seekTo(pos - const Duration(seconds: 10)),
                  icon: const Icon(Icons.replay_10)),
              IconButton(
                  iconSize: 44,
                  onPressed: s.playPause,
                  icon: Icon(paused ? Icons.play_circle_fill : Icons.pause_circle_filled)),
              IconButton(
                  iconSize: 30,
                  onPressed: () => s.seekTo(pos + const Duration(seconds: 10)),
                  icon: const Icon(Icons.forward_10)),
            ],
          ),
          Center(
            child: TextButton.icon(
              onPressed: () async => widget.onStopped(await s.stop()),
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Stop casting and keep watching here'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return PanelShell(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Cast to',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ),
                  if (_scanning)
                    const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    IconButton(
                        tooltip: 'Search again',
                        onPressed: _scan,
                        icon: const Icon(Icons.refresh, size: 22)),
                ],
              ),
            ),
            if (s.active) _remote(s),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
              ),
            if (_tv.isNotEmpty) _section('TVs and speakers on this network'),
            for (final d in _tv) _deviceRow(d),
            if (_jf.isNotEmpty) _section('Jellyfin apps that are open'),
            for (final d in _jf) _deviceRow(d),
            if (!_scanning && _tv.isEmpty && _jf.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
                child: Text(
                  'No devices found. Turn the TV on, put it on the same Wi-Fi as this device, '
                  'and make sure its media sharing / DLNA / screen sharing is switched on.',
                  style: TextStyle(color: Colors.white54, fontSize: 13),
                ),
              ),
            const SizedBox(height: 14),
          ],
        ),
      ),
    );
  }
}
