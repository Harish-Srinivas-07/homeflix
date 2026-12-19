import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:media_kit/media_kit.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/player_config.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../env.dart';

class MobilePlayerScreen extends ConsumerStatefulWidget {
  const MobilePlayerScreen({
    super.key,
    required this.item,
    this.seriesEpisodes = const [],
    this.overrideStartPositionS,
  });

  final MediaItem item;
  final List<MediaItem> seriesEpisodes;
  final int? overrideStartPositionS;

  @override
  ConsumerState<MobilePlayerScreen> createState() => _MobilePlayerScreenState();
}

class _MobilePlayerScreenState extends ConsumerState<MobilePlayerScreen> {
  late final PlaybackEngine _engine;
  late final HomeflixApiClient? _apiClient;

  late MediaItem _currentItem = widget.item;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffered = Duration.zero;
  bool _playing = false;
  bool _buffering = true;
  bool _overlayVisible = true;
  bool _refreshingUrl = false;
  double? _dragSeconds;
  String? _error;

  Tracks _tracks = const Tracks();
  Track _selectedTracks = const Track();

  Timer? _hideTimer;
  Timer? _progressTimer;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
      DeviceOrientation.portraitUp,
    ]);
    _apiClient = ref.read(tvApiClientProvider);
    _engine = ref.read(playbackEngineFactoryProvider)();
    _bindStreams();
    _openItem(_currentItem, startPositionS: widget.overrideStartPositionS);
  }

  void _bindStreams() {
    _subs.add(
      _engine.positionStream.listen((pos) {
        if (mounted) setState(() => _position = pos);
      }),
    );
    _subs.add(
      _engine.durationStream.listen((dur) {
        if (mounted) setState(() => _duration = dur);
      }),
    );
    _subs.add(
      _engine.bufferStream.listen((buf) {
        if (mounted) setState(() => _buffered = buf);
      }),
    );
    _subs.add(
      _engine.bufferingStream.listen((buf) {
        if (mounted) setState(() => _buffering = buf);
      }),
    );
    _subs.add(
      _engine.playingStream.listen((playing) {
        if (mounted) setState(() => _playing = playing);
      }),
    );
    _subs.add(
      _engine.tracksStream.listen((tracks) {
        if (mounted) setState(() => _tracks = tracks);
      }),
    );
    _subs.add(
      _engine.trackStream.listen((track) {
        if (mounted) setState(() => _selectedTracks = track);
      }),
    );
    _subs.add(
      _engine.errorStream.listen((message) {
        if (!mounted || message.isEmpty) return;
        if (message.contains('403') && !_refreshingUrl) {
          _refreshAndResume();
        } else {
          setState(() => _error = message);
        }
      }),
    );
  }

  Future<void> _openItem(MediaItem item, {int? startPositionS}) async {
    final client = _apiClient;
    if (client == null) {
      setState(() {
        _error = 'Watch access is not paired.';
        _buffering = false;
      });
      return;
    }

    setState(() {
      _currentItem = item;
      _error = null;
      _buffering = true;
    });

    try {
      final session = await client.getPlaybackSession(item.id);
      if (!mounted) return;
      final resumeSec = startPositionS ?? session.positionS;
      await _engine.open(
        session.url,
        start: resumeSec > 0 ? Duration(seconds: resumeSec) : null,
        play: true,
      );
      _progressTimer?.cancel();
      _progressTimer = Timer.periodic(
        Env.progressSaveInterval,
        (_) => _saveProgress(),
      );
      _scheduleOverlayHide();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Playback failed: $e';
        _buffering = false;
      });
    }
  }

  Future<void> _refreshAndResume() async {
    _refreshingUrl = true;
    try {
      await _openItem(_currentItem, startPositionS: _position.inSeconds);
    } finally {
      _refreshingUrl = false;
    }
  }

  Future<void> _saveProgress() async {
    final client = _apiClient;
    if (client == null) return;
    final posSec = _position.inSeconds;
    if (posSec <= 0) return;
    try {
      await client.saveProgress(_currentItem.id, posSec);
    } catch (_) {
      // Best-effort resume save
    }
  }

  void _scheduleOverlayHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _playing && _dragSeconds == null) {
        setState(() => _overlayVisible = false);
      }
    });
  }

  void _toggleOverlay() {
    setState(() => _overlayVisible = !_overlayVisible);
    if (_overlayVisible) _scheduleOverlayHide();
  }

  Future<void> _seekBy(Duration delta) async {
    final maxMs = _duration.inMilliseconds;
    final nextMs = (_position + delta).inMilliseconds.clamp(
          0,
          maxMs > 0 ? maxMs : 1 << 30,
        );
    await _engine.seek(Duration(milliseconds: nextMs));
    _scheduleOverlayHide();
  }

  MediaItem? get _nextEpisode {
    if (widget.seriesEpisodes.length < 2) return null;
    final idx =
        widget.seriesEpisodes.indexWhere((ep) => ep.id == _currentItem.id);
    if (idx < 0 || idx + 1 >= widget.seriesEpisodes.length) return null;
    return widget.seriesEpisodes[idx + 1];
  }

  Future<void> _showTrackSheet({required bool audio}) async {
    final list = audio ? _tracks.audio : _tracks.subtitle;
    if (list.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: HomeflixColors.surface,
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: list.length,
          itemBuilder: (_, index) {
            final track = list[index];
            final selected = audio
                ? track == _selectedTracks.audio
                : track == _selectedTracks.subtitle;
            final title = track is AudioTrack
                ? (track.title ?? track.language ?? track.id)
                : track is SubtitleTrack
                    ? (track.title ?? track.language ?? track.id)
                    : 'Track';
            return ListTile(
              title: Text(title),
              trailing: selected
                  ? const Icon(LucideIcons.check, color: HomeflixColors.accent)
                  : null,
              onTap: () {
                if (audio && track is AudioTrack) {
                  _engine.setAudioTrack(track);
                } else if (!audio && track is SubtitleTrack) {
                  _engine.setSubtitleTrack(track);
                }
                Navigator.of(ctx).pop();
              },
            );
          },
        ),
      ),
    );
    _scheduleOverlayHide();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _saveProgress();
    _engine.stop();
    _engine.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final durSec = _duration.inSeconds.toDouble();
    final posSec = _dragSeconds ??
        _position.inSeconds
            .toDouble()
            .clamp(0.0, durSec > 0 ? durSec : 1.0);
    final bufRatio = durSec > 0
        ? (_buffered.inSeconds / durSec).clamp(0.0, 1.0)
        : 0.0;
    final remaining = _duration > Duration(seconds: posSec.round())
        ? _duration - Duration(seconds: posSec.round())
        : Duration.zero;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleOverlay,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _engine.buildVideo(),
            if (_buffering && _error == null)
              const Center(
                child: CircularProgressIndicator(
                  color: HomeflixColors.accent,
                ),
              ),
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton(
                        onPressed: _refreshAndResume,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_overlayVisible)
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xCC000000),
                      Colors.transparent,
                      Colors.transparent,
                      Color(0xEE000000),
                    ],
                  ),
                ),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(LucideIcons.arrowLeft),
                              onPressed: () async {
                                await _saveProgress();
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _currentItem.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (_currentItem.episodeLabel != null)
                                    Text(
                                      _currentItem.episodeLabel!,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: HomeflixColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              iconSize: 30,
                              icon: const Icon(LucideIcons.rotateCcw),
                              onPressed: () =>
                                  _seekBy(const Duration(seconds: -10)),
                            ),
                            const SizedBox(width: 24),
                            IconButton(
                              iconSize: 44,
                              icon: Icon(
                                _playing
                                    ? LucideIcons.circlePause
                                    : LucideIcons.circlePlay,
                                color: HomeflixColors.accent,
                              ),
                              onPressed: () async {
                                await _engine.playOrPause();
                                if (!_engine.isPlaying) {
                                  await _saveProgress();
                                }
                                _scheduleOverlayHide();
                              },
                            ),
                            const SizedBox(width: 24),
                            IconButton(
                              iconSize: 30,
                              icon: const Icon(LucideIcons.rotateCw),
                              onPressed: () =>
                                  _seekBy(const Duration(seconds: 10)),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            Container(
                              height: 4,
                              margin:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: HomeflixColors.emptyTrack,
                                borderRadius: BorderRadius.circular(2),
                              ),
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: bufRatio,
                                child: Container(
                                  color: HomeflixColors.bufferTrack,
                                ),
                              ),
                            ),
                            Slider(
                              value: durSec > 0 ? posSec : 0,
                              max: durSec > 0 ? durSec : 1,
                              activeColor: HomeflixColors.accent,
                              inactiveColor: Colors.transparent,
                              onChanged: (v) =>
                                  setState(() => _dragSeconds = v),
                              onChangeEnd: (v) async {
                                setState(() => _dragSeconds = null);
                                await _engine.seek(
                                  Duration(seconds: v.round()),
                                );
                                _scheduleOverlayHide();
                              },
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Text(
                              formatDuration(Duration(seconds: posSec.round())),
                              style: const TextStyle(fontSize: 12),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: () => _showTrackSheet(audio: true),
                              icon: const Icon(LucideIcons.volume2, size: 17),
                              label: const Text('Audio'),
                            ),
                            TextButton.icon(
                              onPressed: () => _showTrackSheet(audio: false),
                              icon: const Icon(LucideIcons.captions, size: 17),
                              label: const Text('Subtitles'),
                            ),
                            if (_nextEpisode != null)
                              TextButton.icon(
                                onPressed: () async {
                                  await _saveProgress();
                                  await _openItem(_nextEpisode!);
                                },
                                icon: const Icon(
                                  LucideIcons.skipForward,
                                  size: 17,
                                ),
                                label: const Text('Next'),
                              ),
                            const Spacer(),
                            Text(
                              '-${formatDuration(remaining)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: HomeflixColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
