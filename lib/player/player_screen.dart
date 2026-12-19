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

  bool overlay = true;
  Timer? _hide, _badgeTimer;
  bool scrubbing = false;
  Duration scrubTarget = Duration.zero;
  int scrubStep = 10;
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
    _showOverlay();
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
      if (mounted && c.playing && !scrubbing && dragPos == null) {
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

  Future<void> _skip(int sec) async {
    await c.seekBy(Duration(seconds: sec));
    _flash(sec >= 0 ? '+${sec}s' : '${sec}s');
    _showOverlay();
  }

  Future<void> _togglePlay() async {
    await c.togglePlay();
    _showOverlay(focusPlay: true);
  }

  void _stepScrub(int directionSign) {
    scrubbing = true;
    scrubStep = (scrubStep + 10).clamp(10, 60);
    final maxMs = c.duration.inMilliseconds;
    final nextMs =
        (scrubTarget.inMilliseconds + directionSign * scrubStep * 1000)
            .clamp(0, maxMs > 0 ? maxMs : 1 << 30);
    setState(() {
      scrubTarget = Duration(milliseconds: nextMs);
      badge = formatDuration(scrubTarget);
    });
    _showOverlay();
  }

  Future<void> _commitOrSkip(int directionSign) async {
    if (scrubbing) {
      final target = scrubTarget;
      setState(() {
        scrubbing = false;
        badge = null;
      });
      await c.seekTo(target);
      _showOverlay();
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

    // Back hides overlay first; second press exits player & saves position.
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.browserBack) {
      if (event is KeyDownEvent) {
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
        scrubStep = 10;
        scrubTarget = c.position;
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
          scrubStep = 10;
          scrubTarget = c.position;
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

  Future<void> _pick({required bool audio}) async {
    _hide?.cancel();
    await showTrackPicker(
      context,
      audio: audio,
      tracks: c.tracks,
      selected: c.selected,
      isTv: isTv,
      onPick: c.pickTrack,
    );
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

  // Progress bar: touch drag/tap on phone, D-pad focus + left/right on TV.
  Widget _bar(Duration shown) {
    final ms = c.duration.inMilliseconds;
    double ratio(Duration d) =>
        ms > 0 ? (d.inMilliseconds / ms).clamp(0.0, 1.0) : 0.0;
    Widget bar(bool focused) => PlayerProgressBar(
          played: ratio(shown),
          buffered: ratio(c.buffered),
          focused: focused,
          showThumb: !isTv || focused,
          onTap: (r) {
            c.seekTo(Duration(milliseconds: (r * ms).round()));
            _showOverlay();
          },
          onDrag: (r) {
            _hide?.cancel();
            setState(() => dragPos = Duration(milliseconds: (r * ms).round()));
          },
          onDragEnd: () async {
            final t = dragPos;
            setState(() => dragPos = null);
            if (t != null) await c.seekTo(t);
            _showOverlay();
          },
        );
    if (!isTv) return bar(false);
    return DpadFocusable(
      onSelect: _togglePlay,
      onDirection: (d) {
        if (d == TraversalDirection.left) {
          _skip(-10);
          return true;
        }
        if (d == TraversalDirection.right) {
          _skip(10);
          return true;
        }
        return false;
      },
      builder: (ctx, state, _) => bar(state.focused),
      child: const SizedBox.shrink(),
    );
  }

  Widget _controls() {
    final row = Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        PlayerButton(
          isTv: isTv,
          primary: true,
          autofocus: true,
          focusNode: _playFocus,
          label: c.playing ? 'Pause' : 'Play',
          icon: c.playing ? LucideIcons.pause : LucideIcons.play,
          loading: c.buffering && c.error == null,
          onTap: _togglePlay,
        ),
        if (c.previousEpisode != null)
          PlayerButton(
            isTv: isTv,
            label: 'Previous',
            icon: LucideIcons.skipBack,
            onTap: () => c.playEpisode(c.previousEpisode!),
          ),
        PlayerButton(
          isTv: isTv,
          label: '-10s',
          icon: LucideIcons.rotateCcw,
          onTap: () => _skip(-10),
        ),
        PlayerButton(
          isTv: isTv,
          label: '+10s',
          icon: LucideIcons.rotateCw,
          onTap: () => _skip(10),
        ),
        PlayerButton(
          isTv: isTv,
          label: 'Audio',
          icon: LucideIcons.volume2,
          onTap: () => _pick(audio: true),
        ),
        PlayerButton(
          isTv: isTv,
          label: 'Subtitles',
          icon: LucideIcons.captions,
          onTap: () => _pick(audio: false),
        ),
        if (c.nextEpisode != null)
          PlayerButton(
            isTv: isTv,
            label: 'Next',
            icon: LucideIcons.skipForward,
            onTap: () => c.playEpisode(c.nextEpisode!),
          ),
      ],
    );
    return isTv ? DpadRegion(child: row) : row;
  }

  @override
  Widget build(BuildContext context) {
    final shown = scrubbing ? scrubTarget : (dragPos ?? c.position);
    final remaining = c.duration > shown ? c.duration - shown : Duration.zero;
    final ahead = (c.buffered - c.position).inSeconds.clamp(0, 999);
    final t = isTv ? 1.0 : 0.75;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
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
                if (!overlay && c.buffering && c.error == null)
                  const Center(
                    child: CircularProgressIndicator(
                      color: HomeflixColors.accent,
                      strokeWidth: 4,
                    ),
                  ),
                if (badge != null)
                  Center(child: _Badge(text: badge!, size: 24 * t)),
                if (c.error != null)
                  Center(
                    child: _ErrorPanel(
                      message: c.error!,
                      isTv: isTv,
                      onRetry: c.refreshAndResume,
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
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (!isTv)
                                IconButton(
                                  icon: const Icon(LucideIcons.arrowLeft),
                                  onPressed: _exit,
                                ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      c.currentItem.displayTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 26 * t,
                                        fontWeight: FontWeight.w700,
                                        color: HomeflixColors.textPrimary,
                                      ),
                                    ),
                                    if (c.currentItem.episodeLabel != null)
                                      Text(
                                        c.currentItem.episodeLabel!,
                                        style: TextStyle(
                                          fontSize: 15 * t,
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
                                  c.buffering
                                      ? 'Buffering...'
                                      : 'Buffer +${ahead}s',
                                  style: TextStyle(
                                    fontSize: 12,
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
                          _bar(shown),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                formatDuration(shown),
                                style: TextStyle(
                                  fontSize: 14 * t,
                                  fontWeight: FontWeight.w600,
                                  color: HomeflixColors.textPrimary,
                                ),
                              ),
                              Text(
                                '-${formatDuration(remaining)}',
                                style: TextStyle(
                                  fontSize: 14 * t,
                                  fontWeight: FontWeight.w600,
                                  color: HomeflixColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 12 * t),
                          _controls(),
                        ],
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
    c.dispose();
    _root.dispose();
    _playFocus.dispose();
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
    this.onTap,
    this.onDrag,
    this.onDragEnd,
  });

  final double played, buffered;
  final bool focused, showThumb;
  final ValueChanged<double>? onTap, onDrag;
  final VoidCallback? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final h = focused ? 10.0 : 6.0;
    return LayoutBuilder(
      builder: (_, box) {
        final w = box.maxWidth;
        double r(double dx) => (dx / w).clamp(0.0, 1.0);
        final p = played.clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: onTap == null ? null : (d) => onTap!(r(d.localPosition.dx)),
          onHorizontalDragUpdate:
              onDrag == null ? null : (d) => onDrag!(r(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => onDragEnd?.call(),
          child: SizedBox(
            height: 28,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: h,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: focused
                        ? Border.all(
                            color: HomeflixColors.textPrimary,
                            width: 1.5,
                          )
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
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
                            width: w * p,
                            color: HomeflixColors.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (showThumb)
                  Positioned(
                    left: w * p - 7,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: const BoxDecoration(
                        color: HomeflixColors.accent,
                        shape: BoxShape.circle,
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
