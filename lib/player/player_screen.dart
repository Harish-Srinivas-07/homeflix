import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/device.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../tv/tv_widgets.dart';
import 'player_controller.dart';
import 'track_picker.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.item,
    this.seriesEpisodes = const [],
    this.overrideStartPositionS,
  });

  final MediaItem item;
  final List<MediaItem> seriesEpisodes;
  final int? overrideStartPositionS;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  late final PlayerController c;
  late final bool isTv;
  final _root = FocusNode(debugLabel: 'player_root');
  final _playFocus = FocusNode(debugLabel: 'player_play');
  final _barFocus = FocusNode(debugLabel: 'player_bar');

  bool overlay = true;
  bool panelOpen = false;
  bool panelAudio = true;
  Timer? _hide, _badgeTimer, _skipAccumTimer, _pendingSeekTimer;
  bool scrubbing = false;
  bool _barScrubbing = false;
  DateTime? _scrubStartedAt;
  DateTime? _lastScrubStepAt;
  Duration scrubStartPos = Duration.zero;
  Duration scrubTarget = Duration.zero;
  Duration? _skipAccumTarget;
  int _skipAccumDelta = 0;
  Duration? _pendingSeekTarget;
  Duration? dragPos;
  String? badge;
  double _tapX = 0;

  @override
  void initState() {
    super.initState();
    isTv = ref.read(deviceFormFactorProvider).value?.isTv ?? false;
    c = PlayerController(
      engine: ref.read(playbackEngineFactoryProvider)(),
      api: ref.read(tvApiClientProvider),
      item: widget.item,
      episodes: widget.seriesEpisodes,
    )
      ..addListener(() {
        final pending = _pendingSeekTarget;
        if (pending != null &&
            (c.position - pending).abs() <= const Duration(seconds: 2)) {
          _pendingSeekTarget = null;
          _pendingSeekTimer?.cancel();
        }
        if (mounted) setState(() {});
      })
      ..start(startS: widget.overrideStartPositionS);
    if (!isTv) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    _showOverlay(focusPlay: true);
  }

  void _showOverlay({bool focusPlay = false}) {
    _hide?.cancel();
    if (!overlay) setState(() => overlay = true);
    if (focusPlay && isTv) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && overlay) _playFocus.requestFocus();
      });
    }
    _hide = Timer(Duration(seconds: isTv ? 5 : 4), () {
      if (mounted && c.playing && !scrubbing && dragPos == null && !panelOpen) {
        setState(() => overlay = false);
        _root.requestFocus();
      }
    });
  }

  void _hideNow() {
    _hide?.cancel();
    setState(() => overlay = false);
    _root.requestFocus();
  }

  void _flash(String s) {
    _badgeTimer?.cancel();
    setState(() => badge = s);
    _badgeTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => badge = null);
    });
  }

  Duration _clampSeek(Duration target) {
    final maxMs = c.duration.inMilliseconds;
    final clamped = target.inMilliseconds.clamp(0, maxMs > 0 ? maxMs : 1 << 30);
    return Duration(milliseconds: clamped);
  }

  /// Duration-aware, time-based scrub step so short clips scrub precisely and
  /// long movies ramp smoothly without flying minutes past in one second.
  int _scrubStepSeconds(Duration elapsed) {
    final totalS = c.duration.inSeconds;
    if (totalS > 0 && totalS <= 180) {
      return elapsed.inMilliseconds >= 1500 ? 10 : 5;
    }
    if (totalS > 0 && totalS <= 1200) {
      if (elapsed.inMilliseconds >= 2500) return 20;
      if (elapsed.inMilliseconds >= 1000) return 15;
      return 10;
    }
    if (elapsed.inMilliseconds >= 4500) return 60;
    if (elapsed.inMilliseconds >= 2500) return 30;
    if (elapsed.inMilliseconds >= 1000) return 15;
    return 10;
  }

  void _setPendingSeek(Duration target) {
    _pendingSeekTarget = target;
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted && _pendingSeekTarget == target) {
        setState(() => _pendingSeekTarget = null);
      }
    });
  }

  Future<void> _seekAndHold(Duration target) async {
    final clamped = _clampSeek(target);
    _setPendingSeek(clamped);
    await c.seekTo(clamped);
  }

  Future<void> _skip(int sec) async {
    final base = _skipAccumTarget ?? _pendingSeekTarget ?? c.position;
    final next = _clampSeek(base + Duration(seconds: sec));
    _skipAccumTarget = next;
    _skipAccumDelta += sec;
    _skipAccumTimer?.cancel();
    _skipAccumTimer = Timer(const Duration(milliseconds: 700), () {
      _skipAccumTarget = null;
      _skipAccumDelta = 0;
    });

    final d = _skipAccumDelta;
    _flash(d >= 0 ? '+${d}s' : '${d}s');
    _setPendingSeek(next);
    await c.seekTo(next);
    _showOverlay();
  }

  Future<void> _togglePlay() async {
    await c.togglePlay();
    _showOverlay(focusPlay: true);
  }

  void _beginScrub({bool fromBar = false}) {
    final base = _pendingSeekTarget ?? c.position;
    _scrubStartedAt = DateTime.now();
    _lastScrubStepAt = null;
    _barScrubbing = fromBar;
    scrubStartPos = base;
    scrubTarget = base;
  }

  void _stepScrub(int directionSign) {
    final now = DateTime.now();
    // Soft throttle against ultra-fast hardware repeat bursts.
    if (_lastScrubStepAt != null &&
        now.difference(_lastScrubStepAt!).inMilliseconds < 65) {
      return;
    }
    _lastScrubStepAt = now;
    _scrubStartedAt ??= now;
    final elapsed = now.difference(_scrubStartedAt!);
    final stepS = _scrubStepSeconds(elapsed);
    scrubbing = true;
    final next = _clampSeek(scrubTarget + Duration(seconds: directionSign * stepS));
    setState(() {
      scrubTarget = next;
      badge = _formatScrubLabel(next);
    });
    _showOverlay();
  }

  String _formatScrubLabel(Duration target) {
    final delta = target - scrubStartPos;
    final sign = delta.isNegative ? '-' : '+';
    final absDelta = formatDuration(delta.abs());
    return '${formatDuration(target)}  ($sign$absDelta)';
  }

  Future<void> _commitOrSkip(int directionSign) async {
    final wasBar = _barScrubbing;
    _barScrubbing = false;
    _scrubStartedAt = null;
    _lastScrubStepAt = null;

    if (scrubbing) {
      final target = scrubTarget;
      setState(() {
        scrubbing = false;
        badge = null;
      });
      await _seekAndHold(target);
      if (isTv) {
        _showOverlay(focusPlay: !wasBar);
        if (wasBar) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && overlay) _barFocus.requestFocus();
          });
        }
      } else {
        _showOverlay();
      }
    } else {
      await _skip(directionSign * 10);
    }
  }

  Future<void> _exit() async {
    await c.saveProgress();
    if (mounted) Navigator.of(context).pop();
  }

  KeyEventResult _handleRootKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;

    // Back closes panel first, then hides overlay, then exits player & saves position.
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.browserBack) {
      if (event is KeyDownEvent) {
        if (panelOpen) {
          _closePanel();
          return KeyEventResult.handled;
        }
        if (overlay) {
          _hide?.cancel();
          setState(() => overlay = false);
          _root.requestFocus();
        } else {
          _exit();
        }
      }
      return KeyEventResult.handled;
    }

    if (panelOpen) return KeyEventResult.ignored;

    // Dedicated media transport keys work in any overlay state.
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (event is KeyDownEvent) _togglePlay();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaRewind) {
      final sign = key == LogicalKeyboardKey.mediaFastForward ? 1 : -1;
      if (event is KeyDownEvent) {
        _beginScrub();
        _showOverlay();
      } else if (event is KeyRepeatEvent) {
        _stepScrub(sign);
      } else if (event is KeyUpEvent) {
        _commitOrSkip(sign);
      }
      return KeyEventResult.handled;
    }

    // Continue an active scrub (repeat/release) even after _stepScrub reveals the overlay,
    // or handle Left/Right directly when the overlay is hidden.
    if (scrubbing || !overlay) {
      if (key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowLeft) {
        final sign = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
        if (event is KeyDownEvent) {
          _beginScrub();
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

    // Commit a scrub initiated on the focused TV progress bar on key release.
    if (_barScrubbing &&
        event is KeyUpEvent &&
        (key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.arrowLeft)) {
      _commitOrSkip(key == LogicalKeyboardKey.arrowRight ? 1 : -1);
      return KeyEventResult.handled;
    }

    if (!overlay) {
      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown)) {
        _showOverlay(focusPlay: true);
        return KeyEventResult.handled;
      }

      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.space)) {
        _togglePlay();
        return KeyEventResult.handled;
      }
    } else if (event is KeyDownEvent) {
      // Any D-pad activity inside visible overlay resets the 5s auto-hide timer.
      _showOverlay();
    }

    return KeyEventResult.ignored;
  }

  void _openPanel() {
    _hide?.cancel();
    setState(() {
      panelOpen = true;
      overlay = false;
    });
  }

  void _closePanel() {
    setState(() => panelOpen = false);
    _showOverlay(focusPlay: true);
  }

  Widget _safe(Widget child) => isTv
      ? TvSafeArea(child: child)
      : SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: child,
          ),
        );

  // Progress bar: touch drag/tap on phone, D-pad focus + smooth scrub on TV.
  Widget _bar(Duration shown) {
    final ms = c.duration.inMilliseconds;
    final isPeeking = scrubbing || dragPos != null;
    double ratio(Duration d) =>
        ms > 0 ? (d.inMilliseconds / ms).clamp(0.0, 1.0) : 0.0;
    Widget bar(bool focused) => PlayerProgressBar(
          played: ratio(shown),
          buffered: ratio(c.buffered),
          focused: focused || isPeeking,
          showThumb: !isTv || focused || isPeeking,
          isTv: isTv,
          previewLabel: isPeeking ? formatDuration(shown) : null,
          onTap: ms <= 0
              ? null
              : (r) {
                  _seekAndHold(Duration(milliseconds: (r * ms).round()));
                  _showOverlay();
                },
          onDrag: ms <= 0
              ? null
              : (r) {
                  _hide?.cancel();
                  setState(
                    () => dragPos = Duration(milliseconds: (r * ms).round()),
                  );
                },
          onDragEnd: () async {
            final t = dragPos;
            setState(() => dragPos = null);
            if (t != null) await _seekAndHold(t);
            _showOverlay();
          },
        );
    if (!isTv) return bar(false);
    return DpadFocusable(
      focusNode: _barFocus,
      onSelect: _togglePlay,
      onDirection: (d) {
        if (d == TraversalDirection.left || d == TraversalDirection.right) {
          final sign = d == TraversalDirection.right ? 1 : -1;
          if (!_barScrubbing) {
            _beginScrub(fromBar: true);
          } else {
            _stepScrub(sign);
          }
          return true;
        }
        return false;
      },
      builder: (ctx, state, _) => bar(state.focused),
      child: const SizedBox.shrink(),
    );
  }

  Widget _phoneCenter() => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (c.previousEpisode != null) ...[
            IconButton(
              key: const Key('player_prev'),
              tooltip: 'Previous',
              iconSize: 32,
              color: Colors.white,
              onPressed: () => c.playEpisode(c.previousEpisode!),
              icon: const Icon(LucideIcons.skipBack),
            ),
            const SizedBox(width: 24),
          ],
          IconButton(
            key: const Key('player_back10'),
            tooltip: '-10s',
            iconSize: 40,
            color: Colors.white,
            onPressed: () => _skip(-10),
            icon: const Icon(LucideIcons.rotateCcw),
          ),
          const SizedBox(width: 32),
          IconButton(
            key: const Key('player_play'),
            tooltip: c.playing ? 'Pause' : 'Play',
            iconSize: 64,
            color: Colors.white,
            onPressed: _togglePlay,
            icon: (c.buffering && c.error == null)
                ? const SizedBox(
                    width: 48,
                    height: 48,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: Colors.white,
                    ),
                  )
                : Icon(c.playing ? LucideIcons.pause : LucideIcons.play),
          ),
          const SizedBox(width: 32),
          IconButton(
            key: const Key('player_fwd10'),
            tooltip: '+10s',
            iconSize: 40,
            color: Colors.white,
            onPressed: () => _skip(10),
            icon: const Icon(LucideIcons.rotateCw),
          ),
          if (c.nextEpisode != null) ...[
            const SizedBox(width: 24),
            IconButton(
              key: const Key('player_next'),
              tooltip: 'Next',
              iconSize: 32,
              color: Colors.white,
              onPressed: () => c.playEpisode(c.nextEpisode!),
              icon: const Icon(LucideIcons.skipForward),
            ),
          ],
        ],
      );

  Widget _tvCenter() => DpadRegion(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (c.previousEpisode != null) ...[
              TvIconButton(
                key: const Key('player_prev'),
                label: 'Previous',
                icon: LucideIcons.skipBack,
                onTap: () => c.playEpisode(c.previousEpisode!),
              ),
              const SizedBox(width: 28),
            ],
            TvIconButton(
              key: const Key('player_back10'),
              label: '-10s',
              icon: LucideIcons.rotateCcw,
              onTap: () => _skip(-10),
            ),
            const SizedBox(width: 28),
            TvIconButton(
              key: const Key('player_play'),
              focusNode: _playFocus,
              autofocus: true,
              primary: true,
              loading: c.buffering && c.error == null,
              label: c.playing ? 'Pause' : 'Play',
              icon: c.playing ? LucideIcons.pause : LucideIcons.play,
              onTap: _togglePlay,
            ),
            const SizedBox(width: 28),
            TvIconButton(
              key: const Key('player_fwd10'),
              label: '+10s',
              icon: LucideIcons.rotateCw,
              onTap: () => _skip(10),
            ),
            if (c.nextEpisode != null) ...[
              const SizedBox(width: 28),
              TvIconButton(
                key: const Key('player_next'),
                label: 'Next',
                icon: LucideIcons.skipForward,
                onTap: () => c.playEpisode(c.nextEpisode!),
              ),
            ],
          ],
        ),
      );

  Widget _bottomRow() {
    if (isTv) {
      return DpadRegion(
        child: Row(
          children: [
            const Spacer(),
            TvIconButton(
              key: const Key('player_audio_subs'),
              label: 'Audio & Subtitles',
              icon: LucideIcons.captions,
              showLabel: true,
              onTap: _openPanel,
            ),
          ],
        ),
      );
    }
    return Row(
      children: [
        const Spacer(),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const Key('player_audio_subs'),
            borderRadius: BorderRadius.circular(8),
            onTap: _openPanel,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      LucideIcons.captions,
                      size: 20,
                      color: HomeflixColors.textPrimary,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Audio & Subtitles',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = scrubbing
        ? scrubTarget
        : (dragPos ?? _pendingSeekTarget ?? c.position);
    final remaining = c.duration > shown ? c.duration - shown : Duration.zero;
    final ahead = (c.buffered - c.position).inSeconds.clamp(0, 999);
    final showBadge = c.buffering || ahead < 10;
    final epLabel = c.currentItem.episodeLabel?.trim();
    final hasEpLabel = epLabel != null && epLabel.isNotEmpty;
    final titleSize = isTv ? 28.0 : 19.0;
    final epSize = isTv ? 18.0 : 12.0;
    final timeSize = isTv ? 20.0 : 12.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (panelOpen) {
          _closePanel();
          return;
        }
        (isTv && overlay) ? _hideNow() : _exit();
      },
      child: Focus(
        focusNode: _root,
        autofocus: true,
        onKeyEvent: _handleRootKeyEvent,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap:
                      isTv ? null : () => overlay ? _hideNow() : _showOverlay(),
                  onDoubleTapDown:
                      isTv ? null : (d) => _tapX = d.localPosition.dx,
                  onDoubleTap: isTv
                      ? null
                      : () {
                          final w = MediaQuery.sizeOf(context).width;
                          _skip(_tapX < w / 2 ? -10 : 10);
                        },
                  child: c.engine.buildVideo(),
                ),
              ),
              if (!overlay && !panelOpen && c.buffering && c.error == null)
                  const Center(
                    child: CircularProgressIndicator(
                      color: HomeflixColors.accent,
                      strokeWidth: 4,
                    ),
                  ),
                if (badge != null)
                  Align(
                    alignment: const Alignment(0, -0.44),
                    child: _Badge(text: badge!, size: isTv ? 24 : 18),
                  ),
                if (c.error != null)
                  ExcludeFocus(
                    excluding: panelOpen,
                    child: Center(
                      child: _ErrorPanel(
                        message: c.error!,
                        isTv: isTv,
                        onRetry: c.refreshAndResume,
                      ),
                    ),
                  ),
                if (overlay) ...[
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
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
                      ),
                    ),
                  ),
                  _safe(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: hasEpLabel
                                ? CrossAxisAlignment.start
                                : CrossAxisAlignment.center,
                            children: [
                              if (!isTv)
                                IconButton(
                                  icon: const Icon(LucideIcons.arrowLeft),
                                  onPressed: _exit,
                                ),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      c.currentItem.displayTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: titleSize,
                                        fontWeight: FontWeight.w700,
                                        color: HomeflixColors.textPrimary,
                                      ),
                                    ),
                                    if (hasEpLabel)
                                      Text(
                                        epLabel,
                                        style: TextStyle(
                                          fontSize: epSize,
                                          color: HomeflixColors.textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (showBadge)
                                Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: isTv ? 14 : 10,
                                    vertical: isTv ? 7 : 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: HomeflixColors.surface,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    c.buffering
                                        ? 'Buffering...'
                                        : 'Buffer +${ahead}s',
                                    style: TextStyle(
                                      fontSize: isTv ? 16 : 12,
                                      fontWeight: FontWeight.w600,
                                      color: c.buffering
                                          ? HomeflixColors.warning
                                          : HomeflixColors.matchGreen,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const Spacer(),
                          isTv ? _tvCenter() : _phoneCenter(),
                          const Spacer(),
                          _bar(shown),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                formatDuration(shown),
                                style: TextStyle(
                                  fontSize: timeSize,
                                  fontWeight: FontWeight.w600,
                                  color: HomeflixColors.textPrimary,
                                ),
                              ),
                              Text(
                                '-${formatDuration(remaining)}',
                                style: TextStyle(
                                  fontSize: timeSize,
                                  fontWeight: FontWeight.w600,
                                  color: HomeflixColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: isTv ? 12 : 4),
                          _bottomRow(),
                        ],
                      ),
                    ),
                  ],
                if (panelOpen) ...[
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: _closePanel,
                      child: const ColoredBox(color: Color(0x73000000)),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: TrackSidePanel(
                      key: const Key('track_panel'),
                      tracks: c.tracks,
                      selected: c.selected,
                      isTv: isTv,
                      initialAudio: panelAudio,
                      onPick: c.pickTrack,
                      onClose: _closePanel,
                    ),
                  ),
                ],
              ],
            ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hide?.cancel();
    _badgeTimer?.cancel();
    _skipAccumTimer?.cancel();
    _pendingSeekTimer?.cancel();
    c.dispose();
    _root.dispose();
    _playFocus.dispose();
    _barFocus.dispose();
    if (!isTv) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
    super.dispose();
  }
}

class PlayerProgressBar extends StatelessWidget {
  const PlayerProgressBar({
    super.key,
    required this.played,
    required this.buffered,
    this.focused = false,
    this.showThumb = false,
    this.isTv = false,
    this.previewLabel,
    this.onTap,
    this.onDrag,
    this.onDragEnd,
  });

  final double played, buffered;
  final bool focused, showThumb, isTv;
  final String? previewLabel;
  final ValueChanged<double>? onTap, onDrag;
  final VoidCallback? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final h = focused ? (isTv ? 12.0 : 10.0) : (isTv ? 8.0 : 6.0);
    final thumbSize = focused ? (isTv ? 26.0 : 22.0) : (isTv ? 20.0 : 18.0);
    final bubbleWidth = isTv ? 116.0 : 88.0;
    final bubbleTop = isTv ? -40.0 : -32.0;
    return LayoutBuilder(
      builder: (_, box) {
        final w = box.maxWidth;
        double r(double dx) => w > 0 ? (dx / w).clamp(0.0, 1.0) : 0.0;
        final p = played.clamp(0.0, 1.0);
        final thumbX = w * p;
        final bubbleLeft =
            w > bubbleWidth ? (thumbX - bubbleWidth / 2).clamp(0.0, w - bubbleWidth) : 0.0;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: onTap == null ? null : (d) => onTap!(r(d.localPosition.dx)),
          onHorizontalDragUpdate:
              onDrag == null ? null : (d) => onDrag!(r(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => onDragEnd?.call(),
          child: SizedBox(
            height: 44,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                if (previewLabel != null)
                  Positioned(
                    left: bubbleLeft,
                    top: bubbleTop,
                    width: bubbleWidth,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: isTv ? 12 : 9,
                            vertical: isTv ? 6 : 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xF21F1F1F),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: HomeflixColors.divider,
                              width: 1.2,
                            ),
                          ),
                          child: Text(
                            previewLabel!,
                            style: TextStyle(
                              fontSize: isTv ? 16 : 13,
                              fontWeight: FontWeight.w700,
                              color: HomeflixColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: h,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: focused
                        ? Border.all(
                            color: HomeflixColors.textPrimary,
                            width: 1.5,
                          )
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: HomeflixColors.emptyTrack),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            width: w * buffered.clamp(0.0, 1.0),
                            color: HomeflixColors.bufferTrack,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            width: thumbX,
                            color: HomeflixColors.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (showThumb)
                  Positioned(
                    left: thumbX - thumbSize / 2,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: thumbSize,
                      height: thumbSize,
                      decoration: BoxDecoration(
                        color: HomeflixColors.accent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: HomeflixColors.textPrimary,
                          width: focused ? 2.5 : 1.5,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0xAA000000),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class TvIconButton extends StatelessWidget {
  const TvIconButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
    this.loading = false,
    this.autofocus = false,
    this.focusNode,
    this.showLabel = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary, loading, autofocus, showLabel;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final size = primary ? 84.0 : 64.0;
    return Semantics(
      button: true,
      label: label,
      child: DpadFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        entry: primary,
        onSelect: onTap,
        builder: (ctx, s, _) {
          final f = s.focused;
          final fg = f ? HomeflixColors.background : HomeflixColors.textPrimary;
          return AnimatedScale(
            scale: f ? 1.1 : 1.0,
            duration: const Duration(milliseconds: 140),
            child: Container(
              width: showLabel ? null : size,
              height: size,
              padding: showLabel
                  ? const EdgeInsets.symmetric(horizontal: 22)
                  : null,
              decoration: BoxDecoration(
                color: f
                    ? HomeflixColors.textPrimary
                    : Colors.black.withValues(alpha: 0.35),
                shape: showLabel ? BoxShape.rectangle : BoxShape.circle,
                borderRadius:
                    showLabel ? BorderRadius.circular(size / 2) : null,
                border:
                    f ? Border.all(color: HomeflixColors.accent, width: 2) : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  loading
                      ? SizedBox(
                          width: size * 0.4,
                          height: size * 0.4,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: fg,
                          ),
                        )
                      : Icon(icon, size: size * 0.45, color: fg),
                  if (showLabel) ...[
                    const SizedBox(width: 10),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
        child: const SizedBox.shrink(),
      ),
    );
  }
}

class PlayerButton extends StatelessWidget {
  const PlayerButton({
    super.key,
    required this.isTv,
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
    this.autofocus = false,
    this.loading = false,
    this.focusNode,
  });

  final bool isTv;
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary;
  final bool autofocus;
  final bool loading;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final fg =
        primary ? HomeflixColors.background : HomeflixColors.textPrimary;
    final bg =
        primary ? HomeflixColors.textPrimary : HomeflixColors.surfaceElevated;
    final spinnerSize = isTv ? 18.0 : 16.0;

    final face = Container(
      padding: EdgeInsets.symmetric(
        horizontal: isTv ? 22 : 14,
        vertical: isTv ? 12 : 8,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            SizedBox(
              width: spinnerSize,
              height: spinnerSize,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: fg,
              ),
            )
          else
            Icon(icon, size: isTv ? 20 : 17, color: fg),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: isTv ? 16 : 14,
              fontWeight: primary ? FontWeight.w700 : FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );

    if (isTv) {
      return DpadFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        entry: primary,
        onSelect: onTap,
        effects: tvFocusEffects(
          radius: 4,
          scale: 1.05,
          borderColor: HomeflixColors.accent,
        ),
        child: face,
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: face,
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xCC141414),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: HomeflixColors.divider),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w700,
          color: HomeflixColors.textPrimary,
        ),
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({
    required this.message,
    required this.isTv,
    required this.onRetry,
  });

  final String message;
  final bool isTv;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: HomeflixColors.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: HomeflixColors.textPrimary),
          ),
          const SizedBox(height: 16),
          PlayerButton(
            key: const Key('player_retry'),
            isTv: isTv,
            label: 'Retry',
            icon: LucideIcons.refreshCw,
            primary: true,
            autofocus: true,
            onTap: onRetry,
          ),
        ],
      ),
    );
  }
}
