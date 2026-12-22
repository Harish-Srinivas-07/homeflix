import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../core/share_intent.dart';
import '../core/subtitle_file.dart';
import '../core/theme.dart';
import 'torrent_link.dart';
import 'torrent_play_screen.dart';
import 'torrent_store.dart';

class MobileTorrentsScreen extends ConsumerStatefulWidget {
  const MobileTorrentsScreen({super.key, this.shared});

  /// Shared text ([String]) or an opened file ([SharedFile]) waiting to be
  /// added. Set back to null once taken.
  final ValueNotifier<Object?>? shared;

  @override
  ConsumerState<MobileTorrentsScreen> createState() =>
      _MobileTorrentsScreenState();
}

class _MobileTorrentsScreenState extends ConsumerState<MobileTorrentsScreen> {
  late final SavedTorrentsNotifier _store =
      ref.read(savedTorrentsProvider.notifier);
  final _magnet = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.shared?.addListener(_takeShared);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_store.refresh());
      _takeShared();
    });
  }

  @override
  void dispose() {
    widget.shared?.removeListener(_takeShared);
    _magnet.dispose();
    super.dispose();
  }

  void _takeShared() {
    final value = widget.shared?.value;
    if (value == null) return;
    widget.shared!.value = null;
    if (value is String) {
      _addMagnet(value);
    } else if (value case (name: final String? _, bytes: final Uint8List b)) {
      _addFile(b);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _add(TorrentLink link) async {
    final synced = await _store.add(link);
    _say(
      synced
          ? "Saved. It is on your TV's Torrents screen too."
          : 'Saved on this phone.',
    );
  }

  void _addMagnet(String text) {
    final link = parseMagnet(text);
    if (link == null) return _say('That is not a magnet link.');
    _magnet.clear();
    _add(link);
  }

  void _addFile(Uint8List bytes) {
    try {
      _add(parseTorrentFile(bytes));
    } on FormatException catch (e) {
      _say(e.message);
    }
  }

  Future<void> _pick() async {
    try {
      final file = await pickSmallFile();
      if (file != null && mounted) _addFile(file.bytes);
    } on FormatException catch (e) {
      _say(e.message);
    } on MissingPluginException {
      _say('Adding files is not available on this device.');
    }
  }

  Future<void> _remove(SavedTorrent torrent) async {
    try {
      await _store.remove(torrent.hash);
    } on TorrentException catch (e) {
      _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final torrents = ref.watch(savedTorrentsProvider).value ?? const [];
    return Scaffold(
      backgroundColor: HomeflixColors.background,
      appBar: AppBar(title: const Text('Torrents')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _magnet,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      hintText: 'Paste a magnet link',
                    ),
                    onSubmitted: _addMagnet,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _addMagnet(_magnet.text),
                  child: const Text('Add'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _pick,
              icon: const Icon(LucideIcons.file, size: 18),
              label: const Text('Open a .torrent file'),
            ),
            const SizedBox(height: 8),
            if (torrents.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Text(
                  'Torrents you add here or send to your TV show up on both.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: HomeflixColors.textSecondary),
                ),
              ),
            for (final t in torrents)
              ListTile(
                key: ValueKey(t.hash),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  t.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    if (t.sizeBytes != null) formatBytes(t.sizeBytes),
                    ?t.progressLabel,
                  ].join('  ·  '),
                ),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => TorrentPlayScreen(torrent: t),
                  ),
                ),
                trailing: PopupMenuButton<void>(
                  tooltip: 'Options',
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      onTap: () => _remove(t),
                      child: const Text('Remove'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
