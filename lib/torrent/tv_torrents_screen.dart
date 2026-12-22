import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/models.dart';
import '../core/theme.dart';
import '../tv/tv_widgets.dart';
import 'torrent_link.dart';
import 'torrent_play_screen.dart';
import 'torrent_send_server.dart';
import 'torrent_store.dart';

class TvTorrentsScreen extends ConsumerStatefulWidget {
  const TvTorrentsScreen({super.key});

  @override
  ConsumerState<TvTorrentsScreen> createState() => _TvTorrentsScreenState();
}

class _TvTorrentsScreenState extends ConsumerState<TvTorrentsScreen> {
  late final SavedTorrentsNotifier _store =
      ref.read(savedTorrentsProvider.notifier);
  final _focus = <String, FocusNode>{};
  RunningTorrentSend? _send;
  bool _noNetwork = false;
  bool _refreshing = false;
  bool _playing = false;
  String? _message;
  Timer? _timer;

  bool get _onTop => ModalRoute.of(context)?.isCurrent ?? false;

  @override
  void initState() {
    super.initState();
    _startServer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  Future<void> _startServer() async {
    try {
      final send = await ref.read(torrentSendProvider)(_received);
      if (!mounted) {
        await send.stop();
        return;
      }
      setState(() => _send = send);
    } catch (_) {
      if (mounted) setState(() => _noNetwork = true);
    }
  }

  Future<void> _refresh() async {
    if (!mounted || _refreshing || !_onTop) return;
    _refreshing = true;
    try {
      await _store.refresh();
    } finally {
      _refreshing = false;
    }
  }

  void _received(TorrentLink link) {
    if (!mounted) return;
    unawaited(_store.add(link));
    // Sent while something else is open: it only joins the list.
    if (_playing || !_onTop) return;
    _play(
      _store.find(link.hash) ??
          SavedTorrent(
            hash: link.hash,
            name: link.name,
            magnet: link.magnet,
            sizeBytes: link.sizeBytes,
            addedAt: DateTime.now().toUtc(),
          ),
    );
  }

  Future<void> _play(SavedTorrent torrent) async {
    _playing = true;
    setState(() => _message = null);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TorrentPlayScreen(torrent: torrent),
      ),
    );
    _playing = false;
    if (mounted) setState(() {});
  }

  Future<void> _remove(SavedTorrent torrent) async {
    setState(() => _message = null);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: const Text('Remove this torrent?'),
        content: SizedBox(
          width: 420,
          child: Text(
            torrent.name,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        actions: [
          TvDialogButtonPair(
            secondaryLabel: 'Cancel',
            primaryLabel: 'Remove',
            focusPrimaryFirst: false,
            onSecondary: () => Navigator.of(ctx).pop(false),
            onPrimary: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _store.remove(torrent.hash);
    } on TorrentException catch (e) {
      if (mounted) setState(() => _message = e.message);
    }
  }

  /// Gives focus back when the focused row is gone.
  void _keepFocus(String first) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_onTop) return;
      final focus = FocusManager.instance.primaryFocus;
      if (focus == null || focus is FocusScopeNode) {
        _focus[first]?.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _send?.stop();
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _sendPanel() {
    final send = _send;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Torrents',
          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 14),
        if (send != null) ...[
          Container(
            padding: const EdgeInsets.all(8),
            color: Colors.white,
            child: QrImageView(
              data: send.url,
              size: 180,
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          Text(send.url, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 10),
          const Text(
            'Scan with your phone (same Wi-Fi) to send a magnet link or '
            '.torrent file.',
            style: TextStyle(
              fontSize: 14,
              color: HomeflixColors.textSecondary,
            ),
          ),
        ] else if (_noNetwork)
          const Text(
            'No Wi-Fi address found. Connect this TV to Wi-Fi and open this '
            'screen again.',
            style: TextStyle(color: HomeflixColors.warning),
          ),
      ],
    );
  }

  Widget _list(List<SavedTorrent>? torrents) {
    if (torrents == null) return const SizedBox.shrink();
    if (torrents.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'No torrents yet. Scan the QR code with your phone to send one.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                color: HomeflixColors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            TvActionButton(
              label: 'Back',
              autofocus: true,
              onSelect: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
      );
    }
    _keepFocus(torrents.first.hash);
    return DpadRegion(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          children: [
            for (final (i, t) in torrents.indexed)
              Padding(
                key: ValueKey(t.hash),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TorrentTvRow(
                        title: t.name,
                        detail: [
                          if (t.sizeBytes != null) formatBytes(t.sizeBytes),
                          ?t.progressLabel,
                        ].join('  ·  '),
                        focusNode: _focus.putIfAbsent(t.hash, FocusNode.new),
                        autofocus: i == 0,
                        onSelect: () => _play(t),
                      ),
                    ),
                    const SizedBox(width: 12),
                    TvActionButton(
                      label: 'Remove',
                      icon: LucideIcons.trash2,
                      onSelect: () => _remove(t),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final torrents = ref.watch(savedTorrentsProvider).value;
    return Scaffold(
      body: TvSafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 260, child: _sendPanel()),
            const SizedBox(width: 24),
            Expanded(
              child: Column(
                children: [
                  if (_message != null)
                    Text(
                      _message!,
                      style: const TextStyle(color: HomeflixColors.warning),
                    ),
                  Expanded(child: _list(torrents)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
