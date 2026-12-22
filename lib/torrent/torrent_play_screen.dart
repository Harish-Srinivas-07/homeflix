import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/device.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../player/player_screen.dart';
import '../tv/tv_widgets.dart';
import 'torrent_engine.dart';
import 'torrent_store.dart';

/// Lets the player stream files of the open torrent.
class TorrentPlaybackSource implements PlaybackSource {
  TorrentPlaybackSource({
    required this.engine,
    required this.store,
    required this.hash,
    required this.videos,
  });

  final TorrentEngine engine;
  final SavedTorrentsNotifier store;
  final String hash;
  final List<TorrentVideo> videos;

  /// Length of the file now playing, when the player knows it.
  int? durationS;

  int? _index;
  Future<String>? _url;

  static String itemId(String hash, int fileIndex) =>
      'torrent:$hash:$fileIndex';

  String _name(int index) =>
      videos.where((v) => v.index == index).firstOrNull?.name ?? '';

  @override
  Future<PlaybackSession> getPlaybackSession(
    String itemId, {
    bool preferWorkerStream = false,
  }) async {
    final index = int.parse(itemId.split(':').last);
    if (index != _index) {
      _index = index;
      durationS = null;
      _url = engine.startStream(index);
    }
    final String url;
    try {
      url = await _url!;
    } catch (_) {
      if (_index == index) _index = null;
      rethrow;
    }
    final saved = store.find(hash);
    final position = saved?.fileIndex == index ? saved!.positionS : 0;
    // Not awaited: an unreachable server must not delay playback.
    unawaited(store.started(hash, index, _name(index)));
    return PlaybackSession(
      itemId: itemId,
      url: url,
      expiresAt: '',
      ttlS: 86400,
      positionS: position,
    );
  }

  @override
  Future<void> saveProgress(String itemId, int positionS) async {
    final index = int.parse(itemId.split(':').last);
    unawaited(
      store.progress(
        hash,
        fileIndex: index,
        fileName: _name(index),
        positionS: positionS,
        durationS: index == _index ? durationS : null,
      ),
    );
  }
}

/// A focusable list row for the TV.
class TorrentTvRow extends StatelessWidget {
  const TorrentTvRow({
    super.key,
    required this.title,
    required this.onSelect,
    this.detail = '',
    this.focusNode,
    this.autofocus = false,
  });

  final String title;
  final String detail;
  final VoidCallback onSelect;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return DpadFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      onSelect: onSelect,
      effects: tvFocusEffects(radius: 6, scale: 1.02),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: HomeflixColors.surface,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            if (detail.isNotEmpty)
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  color: HomeflixColors.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

const torrentNotice =
    'Other people sharing this torrent can see your IP address, and your '
    'device uploads while you watch. Use torrents only for videos you have '
    'the right to watch.';

/// Connects to a torrent, lets the user pick a file, and plays it.
class TorrentPlayScreen extends ConsumerStatefulWidget {
  const TorrentPlayScreen({super.key, required this.torrent});

  final SavedTorrent torrent;

  @override
  ConsumerState<TorrentPlayScreen> createState() => _TorrentPlayScreenState();
}

class _TorrentPlayScreenState extends ConsumerState<TorrentPlayScreen> {
  late final TorrentEngine _engine = ref.read(torrentEngineProvider);
  late final SavedTorrentsNotifier _store =
      ref.read(savedTorrentsProvider.notifier);
  late final bool _isTv =
      ref.read(deviceFormFactorProvider).value?.isTv ?? false;
  final _line = ValueNotifier<String>('');
  final _focus = <int, FocusNode>{};

  List<TorrentVideo> _videos = const [];
  TorrentPlaybackSource? _source;
  String? _error;
  Timer? _slowTimer;
  bool _slow = false;
  bool _playing = false;
  bool _closed = false;

  /// Bumped on every (re)start so older async work is ignored.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _engine.status.addListener(_onStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  Future<void> _begin() async {
    final storage = ref.read(secureStorageProvider);
    if (await storage.readSetting('torrent_notice') == null) {
      if (!mounted || _closed) return;
      if (!await _showNotice()) {
        if (mounted && !_closed) Navigator.of(context).pop();
        return;
      }
      await storage.saveSetting('torrent_notice', 'shown');
    }
    if (mounted && !_closed) await _open();
  }

  Future<bool> _showNotice() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: const Text('Before you watch'),
        content: const SizedBox(width: 420, child: Text(torrentNotice)),
        actions: [
          if (_isTv)
            TvDialogButtonPair(
              secondaryLabel: 'Cancel',
              primaryLabel: 'Continue',
              onSecondary: () => Navigator.of(ctx).pop(false),
              onPrimary: () => Navigator.of(ctx).pop(true),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Continue'),
            ),
          ],
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _open() async {
    final attempt = ++_attempt;
    setState(() {
      _error = null;
      _slow = false;
      _videos = const [];
      _source = null;
    });
    _line.value = '';
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(seconds: 60), () {
      if (mounted) setState(() => _slow = true);
    });
    try {
      await _engine.open(widget.torrent.magnet);
      if (mounted && attempt == _attempt) _onStatus();
    } catch (e) {
      if (mounted && attempt == _attempt) _fail(e);
    }
  }

  void _fail(Object error) {
    _slowTimer?.cancel();
    setState(() {
      _playing = false;
      _error = error is TorrentException
          ? error.message
          : 'Could not open this torrent.';
    });
  }

  void _onStatus() {
    if (!mounted || _closed || _attempt == 0 || _error != null) return;
    final status = _engine.status.value;
    _line.value = status.line;
    if (status.error != null) {
      // The player shows its own errors once it is up.
      if (!_playing) _fail(TorrentException(status.error!));
      return;
    }
    if (!status.hasMetadata || _videos.isNotEmpty) return;
    final videos = _engine.videos();
    _slowTimer?.cancel();
    if (videos.isEmpty) {
      _fail(const TorrentException('There is no video in this torrent.'));
      return;
    }
    setState(() => _videos = videos);
    _source = TorrentPlaybackSource(
      engine: _engine,
      store: _store,
      hash: widget.torrent.hash,
      videos: videos,
    );
    if (videos.length == 1) {
      _play(videos.single);
    } else {
      _focusLast();
    }
  }

  int get _lastIndex {
    final saved = _store.find(widget.torrent.hash)?.fileIndex;
    return _videos.any((v) => v.index == saved) ? saved! : _videos.first.index;
  }

  void _focusLast() {
    if (!_isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _videos.isEmpty) return;
      final node = _focus[_lastIndex];
      if (node?.context == null) return;
      node!.requestFocus();
      Scrollable.ensureVisible(node.context!, alignment: 0.5);
    });
  }

  MediaItem _item(TorrentVideo video) {
    final single = _videos.length == 1;
    return MediaItem(
      id: TorrentPlaybackSource.itemId(widget.torrent.hash, video.index),
      kind: single ? ItemKind.movie : ItemKind.episode,
      title: single ? widget.torrent.name : video.name,
      sizeBytes: video.size,
      status: ItemStatus.ready,
      createdAt: '',
    );
  }

  Future<void> _play(TorrentVideo video) async {
    final source = _source;
    if (_playing || source == null) return;
    _playing = true;
    final attempt = _attempt;
    final item = _item(video);
    try {
      // Problems such as a full disk are shown here, not inside the player.
      await source.getPlaybackSession(item.id);
    } catch (e) {
      if (mounted && attempt == _attempt) _fail(e);
      return;
    }
    if (!mounted || _closed || attempt != _attempt) return;
    final factory = ref.read(playbackEngineFactoryProvider);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ProviderScope(
          overrides: [
            // The only place the file's length becomes known.
            playbackEngineFactoryProvider.overrideWithValue(() {
              final engine = factory();
              engine.durationStream.listen((d) {
                if (d.inSeconds > 0) source.durationS = d.inSeconds;
              });
              return engine;
            }),
          ],
          child: PlayerScreen(
            item: item,
            seriesEpisodes:
                _videos.length > 1 ? _videos.map(_item).toList() : const [],
            source: source,
            status: _line,
          ),
        ),
      ),
    );
    if (!mounted) return;
    _playing = false;
    if (_videos.length == 1) {
      Navigator.of(context).pop();
    } else {
      setState(() {});
      _focusLast();
    }
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _attempt++;
    _slowTimer?.cancel();
    _engine.status.removeListener(_onStatus);
    unawaited(_engine.close().catchError((_) {}));
  }

  @override
  void dispose() {
    _close();
    for (final node in _focus.values) {
      node.dispose();
    }
    _line.dispose();
    super.dispose();
  }

  Widget _waiting() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        const Text(
          'Finding people who share this video',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder(
          valueListenable: _line,
          builder: (_, line, _) => Text(
            line,
            style: const TextStyle(color: HomeflixColors.textSecondary),
          ),
        ),
        if (_slow) ...[
          const SizedBox(height: 12),
          const Text(
            'No one is sharing this right now. '
            'Keep waiting or try another torrent.',
            textAlign: TextAlign.center,
            style: TextStyle(color: HomeflixColors.warning),
          ),
        ],
      ],
    );
  }

  Widget _message() {
    final error = _error;
    void cancel() => Navigator.of(context).pop();
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error == null)
              _waiting()
            else
              Text(error, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            Wrap(
              key: ValueKey(error == null),
              spacing: 12,
              children: [
                if (_isTv) ...[
                  if (error != null)
                    TvActionButton(
                      label: 'Retry',
                      primary: true,
                      autofocus: true,
                      onSelect: _open,
                    ),
                  TvActionButton(
                    label: 'Cancel',
                    autofocus: error == null,
                    onSelect: cancel,
                  ),
                ] else ...[
                  if (error != null)
                    FilledButton(onPressed: _open, child: const Text('Retry')),
                  TextButton(onPressed: cancel, child: const Text('Cancel')),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _fileList() {
    final last = _lastIndex;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          for (final video in _videos)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: _isTv
                  ? TorrentTvRow(
                      title: video.name,
                      detail: formatBytes(video.size),
                      focusNode: _focus.putIfAbsent(video.index, FocusNode.new),
                      autofocus: video.index == last,
                      onSelect: () => _play(video),
                    )
                  : ListTile(
                      title: Text(video.name),
                      subtitle: Text(formatBytes(video.size)),
                      selected: video.index == last,
                      onTap: () => _play(video),
                    ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _error == null && _videos.length > 1;
    final title = Text(
      widget.torrent.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_isTv) ...[title, const SizedBox(height: 12)],
        Expanded(child: list ? _fileList() : _message()),
      ],
    );
    return PopScope(
      // Closing at once keeps a late dispose from closing the next torrent.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _close();
      },
      child: Scaffold(
        appBar: _isTv ? null : AppBar(title: title),
        body: _isTv
            ? TvSafeArea(child: body)
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: body,
                ),
              ),
      ),
    );
  }
}
