import 'dart:async';

import 'package:dpad/dpad.dart';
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
import 'tv_widgets.dart';

class TvPlayerScreen extends ConsumerStatefulWidget {
  const TvPlayerScreen({
    super.key,
    required this.item,
    this.seriesEpisodes = const [],
    this.overrideStartPositionS,
  });

  final MediaItem item;
  final List<MediaItem> seriesEpisodes;
  final int? overrideStartPositionS;

  @override
  ConsumerState<TvPlayerScreen> createState() => _TvPlayerScreenState();
}

class _TvPlayerScreenState extends ConsumerState<TvPlayerScreen> {
  late final PlaybackEngine _engine;
  late final HomeflixApiClient? _apiClient;
  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'tv_player_root');
  final FocusNode _playPauseFocusNode =
      FocusNode(debugLabel: 'tv_player_play_pause');

  late MediaItem _currentItem = widget.item;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffered = Duration.zero;
  bool _playing = false;
  bool _buffering = true;
  bool _overlayVisible = true;
  bool _refreshingUrl = false;
  String? _error;

  Tracks _tracks = const Tracks();
  Track _selectedTracks = const Track();

  // Scrubbing & quick-skip feedback state
  bool _isScrubbing = false;
  Duration _scrubTarget = Duration.zero;
  int _scrubStepSeconds = 10;
  String? _skipFeedback;
  Timer? _skipFeedbackTimer;

  Timer? _hideTimer;
  Timer? _progressTimer;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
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
        _error = 'TV is not paired.';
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
      _startProgressTimer();
      _showOverlayTemporarily();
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
    final currentPos = _position.inSeconds;
    try {
      await _openItem(_currentItem, startPositionS: currentPos);
    } finally {
      _refreshingUrl = false;
    }
  }

  void _startProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(
      Env.progressSaveInterval,
      (_) => _saveProgress(),
    );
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

  void _showOverlayTemporarily({bool focusPlayButton = false}) {
    _hideTimer?.cancel();
    if (!_overlayVisible) {
      setState(() => _overlayVisible = true);
    }
    if (focusPlayButton) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _overlayVisible) {
          _playPauseFocusNode.requestFocus();
        }
      });
    }
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _playing && !_isScrubbing) {
        setState(() => _overlayVisible = false);
        _rootFocusNode.requestFocus();
      }
    });
  }

  void _flashSkipBadge(String label) {
    _skipFeedbackTimer?.cancel();
    setState(() => _skipFeedback = label);
    _skipFeedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _skipFeedback = null);
    });
  }

  Future<void> _togglePlayPause() async {
    await _engine.playOrPause();
    if (!_engine.isPlaying) {
      await _saveProgress();
    }
    _showOverlayTemporarily(focusPlayButton: true);
  }

  Future<void> _seekBy(Duration delta) async {
    final maxMs = _duration.inMilliseconds;
    final nextMs = (_position + delta).inMilliseconds.clamp(
          0,
          maxMs > 0 ? maxMs : 1 << 30,
        );
    await _engine.seek(Duration(milliseconds: nextMs));
    final secs = delta.inSeconds;
    _flashSkipBadge(secs >= 0 ? '+${secs}s' : '${secs}s');
    _showOverlayTemporarily();
  }

  void _stepScrub(int directionSign) {
    _isScrubbing = true;
    _scrubStepSeconds = (_scrubStepSeconds + 10).clamp(10, 60);
    final maxMs = _duration.inMilliseconds;
    final nextMs =
        (_scrubTarget.inMilliseconds + directionSign * _scrubStepSeconds * 1000)
            .clamp(0, maxMs > 0 ? maxMs : 1 << 30);
    setState(() {
      _scrubTarget = Duration(milliseconds: nextMs);
      _skipFeedback = formatDuration(_scrubTarget);
    });
    _showOverlayTemporarily();
  }

  Future<void> _commitOrSkip(int directionSign) async {
    if (_isScrubbing) {
      final target = _scrubTarget;
      setState(() {
        _isScrubbing = false;
        _skipFeedback = null;
      });
      await _engine.seek(target);
      _showOverlayTemporarily();
    } else {
      await _seekBy(Duration(seconds: directionSign * 10));
    }
  }

  MediaItem? get _nextEpisode {
    if (widget.seriesEpisodes.length < 2) return null;
    final idx =
        widget.seriesEpisodes.indexWhere((ep) => ep.id == _currentItem.id);
    if (idx < 0 || idx + 1 >= widget.seriesEpisodes.length) return null;
    return widget.seriesEpisodes[idx + 1];
  }

  Future<void> _exitPlayer() async {
    await _saveProgress();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  KeyEventResult _handleRootKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;

    // Back hides overlay first; second press exits player & saves position.
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.browserBack) {
      if (event is KeyDownEvent) {
        if (_overlayVisible) {
          _hideTimer?.cancel();
          setState(() => _overlayVisible = false);
          _rootFocusNode.requestFocus();
        } else {
          _exitPlayer();
        }
      }
      return KeyEventResult.handled;
    }

    // Dedicated media transport keys work in any overlay state.
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (event is KeyDownEvent) _togglePlayPause();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaRewind) {
      final sign = key == LogicalKeyboardKey.mediaFastForward ? 1 : -1;
      if (event is KeyDownEvent) {
        _scrubStepSeconds = 10;
        _scrubTarget = _position;
        _showOverlayTemporarily();
      } else if (event is KeyRepeatEvent) {
        _stepScrub(sign);
      } else if (event is KeyUpEvent) {
        _commitOrSkip(sign);
      }
      return KeyEventResult.handled;
    }

    // Continue an active scrub (repeat/release) even after _stepScrub reveals the overlay,
    // or handle Left/Right directly when the overlay is hidden.
    if (_isScrubbing || !_overlayVisible) {
      if (key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowLeft) {
        final sign = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
        if (event is KeyDownEvent) {
          _scrubStepSeconds = 10;
          _scrubTarget = _position;
          return KeyEventResult.handled;
        }
        if (event is KeyRepeatEvent) {
          _stepScrub(sign);
          return KeyEventResult.handled;
        }
        if (event is KeyUpEvent) {
          _commitOrSkip(sign);
          return KeyEventResult.handled;
        }
      }
    }

    if (!_overlayVisible) {
      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown)) {
        _showOverlayTemporarily(focusPlayButton: true);
        return KeyEventResult.handled;
      }

      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.space)) {
        _togglePlayPause();
        return KeyEventResult.handled;
      }
    } else if (event is KeyDownEvent) {
      // Any D-pad activity inside visible overlay resets the 5s auto-hide timer.
      _showOverlayTemporarily();
    }

    return KeyEventResult.ignored;
  }

  Future<void> _showTrackSheet({required bool audio}) async {
    final list = audio ? _tracks.audio : _tracks.subtitle;
    if (list.isEmpty) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: Text(audio ? 'Audio Tracks' : 'Subtitles'),
        content: SizedBox(
          width: 360,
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
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: DpadFocusable(
                  autofocus: selected || index == 0,
                  onSelect: () {
                    if (audio && track is AudioTrack) {
                      _engine.setAudioTrack(track);
                    } else if (!audio && track is SubtitleTrack) {
                      _engine.setSubtitleTrack(track);
                    }
                    Navigator.of(ctx).pop();
                  },
                  effects: tvFocusEffects(radius: 6, scale: 1.02),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? HomeflixColors.surfaceElevated
                          : HomeflixColors.background,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(title)),
                        if (selected)
                          const Icon(
                            LucideIcons.check,
                            size: 18,
                            color: HomeflixColors.accent,
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    _showOverlayTemporarily(focusPlayButton: true);
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    _skipFeedbackTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _saveProgress();
    // Stop immediately so libmpv frees network streams & RAM buffers on exit.
    _engine.stop();
    _engine.dispose();
    _playPauseFocusNode.dispose();
    _rootFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final displayPos = _isScrubbing ? _scrubTarget : _position;
    final remaining =
        _duration > displayPos ? _duration - displayPos : Duration.zero;
    final durMs = _duration.inMilliseconds;
    final playedRatio =
        durMs > 0 ? (displayPos.inMilliseconds / durMs).clamp(0.0, 1.0) : 0.0;
    final bufferedRatio =
        durMs > 0 ? (_buffered.inMilliseconds / durMs).clamp(0.0, 1.0) : 0.0;
    final bufferedAheadSec =
        (_buffered - _position).inSeconds.clamp(0, 999);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_overlayVisible) {
          _hideTimer?.cancel();
          setState(() => _overlayVisible = false);
          _rootFocusNode.requestFocus();
        } else {
          _exitPlayer();
        }
      },
      child: Focus(
        focusNode: _rootFocusNode,
        autofocus: true,
        onKeyEvent: _handleRootKeyEvent,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              _engine.buildVideo(),
              if (!_overlayVisible && _buffering && _error == null)
                const Center(
                  child: CircularProgressIndicator(
                    color: HomeflixColors.accent,
                    strokeWidth: 4,
                  ),
                ),
              if (_skipFeedback != null)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xCC141414),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: HomeflixColors.divider),
                    ),
                    child: Text(
                      _skipFeedback!,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              if (_error != null)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: HomeflixColors.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          style: const TextStyle(
                            color: HomeflixColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TvActionButton(
                          label: 'Retry',
                          icon: LucideIcons.refreshCw,
                          brandAccent: true,
                          autofocus: true,
                          onSelect: _refreshAndResume,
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
                        Color(0xD9141414),
                        Colors.transparent,
                        Colors.transparent,
                        Color(0xF0141414),
                      ],
                    ),
                  ),
                  child: TvSafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Top bar: title, episode label, and live buffer badge
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _currentItem.displayTitle,
                                    style: const TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w700,
                                      color: HomeflixColors.textPrimary,
                                    ),
                                  ),
                                  if (_currentItem.episodeLabel != null)
                                    Text(
                                      _currentItem.episodeLabel!,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        color: HomeflixColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: HomeflixColors.surface,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                _buffering
                                    ? 'Buffering...'
                                    : 'Buffer +${bufferedAheadSec}s',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _buffering
                                      ? HomeflixColors.warning
                                      : HomeflixColors.matchGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        // Focusable Seek Bar: Left/Right seeks ±10s directly, Down moves to buttons
                        DpadFocusable(
                          onSelect: _togglePlayPause,
                          onDirection: (direction) {
                            if (direction == TraversalDirection.left) {
                              _seekBy(const Duration(seconds: -10));
                              return true;
                            }
                            if (direction == TraversalDirection.right) {
                              _seekBy(const Duration(seconds: 10));
                              return true;
                            }
                            return false;
                          },
                          builder: (context, state, _) {
                            final barFocused = state.focused;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (barFocused)
                                  const Padding(
                                    padding: EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          LucideIcons.chevronLeft,
                                          size: 14,
                                          color: HomeflixColors.textSecondary,
                                        ),
                                        SizedBox(width: 4),
                                        Text(
                                          'Seek -10s / +10s',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: HomeflixColors.textSecondary,
                                          ),
                                        ),
                                        SizedBox(width: 4),
                                        Icon(
                                          LucideIcons.chevronRight,
                                          size: 14,
                                          color: HomeflixColors.textSecondary,
                                        ),
                                      ],
                                    ),
                                  ),
                                _ThreeLayerProgressBar(
                                  played: playedRatio,
                                  buffered: bufferedRatio,
                                  height: barFocused ? 10 : 6,
                                  focused: barFocused,
                                ),
                              ],
                            );
                          },
                          child: const SizedBox.shrink(),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              formatDuration(displayPos),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: HomeflixColors.textPrimary,
                              ),
                            ),
                            Text(
                              '-${formatDuration(remaining)}',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: HomeflixColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        // Navigable Button Row: Left/Right moves cleanly across buttons
                        DpadRegion(
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            children: [
                              DpadFocusable(
                                focusNode: _playPauseFocusNode,
                                autofocus: true,
                                entry: true,
                                onSelect: _togglePlayPause,
                                effects: tvFocusEffects(
                                  radius: 4,
                                  scale: 1.05,
                                  borderColor: HomeflixColors.accent,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: HomeflixColors.textPrimary,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (_buffering && _error == null)
                                        const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.5,
                                            color: HomeflixColors.background,
                                          ),
                                        )
                                      else
                                        Icon(
                                          _playing
                                              ? LucideIcons.pause
                                              : LucideIcons.play,
                                          size: 20,
                                          color: HomeflixColors.background,
                                        ),
                                      const SizedBox(width: 8),
                                      Text(
                                        _playing ? 'Pause' : 'Play',
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: HomeflixColors.background,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              TvActionButton(
                                label: '-10s',
                                icon: LucideIcons.rotateCcw,
                                onSelect: () =>
                                    _seekBy(const Duration(seconds: -10)),
                              ),
                              TvActionButton(
                                label: '+10s',
                                icon: LucideIcons.rotateCw,
                                onSelect: () =>
                                    _seekBy(const Duration(seconds: 10)),
                              ),
                              TvActionButton(
                                label: 'Audio',
                                icon: LucideIcons.volume2,
                                onSelect: () => _showTrackSheet(audio: true),
                              ),
                              TvActionButton(
                                label: 'Subtitles',
                                icon: LucideIcons.captions,
                                onSelect: () => _showTrackSheet(audio: false),
                              ),
                              if (_nextEpisode != null)
                                TvActionButton(
                                  label: 'Next Episode',
                                  icon: LucideIcons.skipForward,
                                  onSelect: () async {
                                    await _saveProgress();
                                    await _openItem(_nextEpisode!);
                                  },
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThreeLayerProgressBar extends StatelessWidget {
  const _ThreeLayerProgressBar({
    required this.played,
    required this.buffered,
    this.height = 6,
    this.focused = false,
  });

  final double played;
  final double buffered;
  final double height;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: focused
            ? Border.all(color: HomeflixColors.textPrimary, width: 1.5)
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return Stack(
              fit: StackFit.expand,
              children: [
                Container(color: HomeflixColors.emptyTrack),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: width * buffered.clamp(0.0, 1.0),
                    color: HomeflixColors.bufferTrack,
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: width * played.clamp(0.0, 1.0),
                    color: HomeflixColors.accent,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
