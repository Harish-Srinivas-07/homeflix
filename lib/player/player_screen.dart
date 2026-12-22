import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/config.dart';
import '../core/device.dart';
import '../core/models.dart';
import '../core/player_config.dart';
import '../core/providers.dart';
import '../core/api_client.dart';
import '../core/subtitle_file.dart';
import '../core/theme.dart';
import '../tv/tv_widgets.dart';
import 'pip.dart';
import 'playback_settings_panel.dart';
import 'player_controller.dart';
import 'seek_preview.dart';
import 'track_picker.dart';
import 'up_next_card.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.item,
    this.seriesEpisodes = const [],
    this.overrideStartPositionS,
    this.source,
    this.status,
  });

  final MediaItem item;
  final List<MediaItem> seriesEpisodes;
  final int? overrideStartPositionS;

  /// Plays from here instead of the Worker (a torrent on this device).
  final PlaybackSource? source;

  /// One short live line for the top bar, e.g. torrent speed and peers.
  final ValueListenable<String>? status;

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

  final _skipFocus = FocusNode(debugLabel: 'player_skip_intro');
  final _nextFocus = FocusNode(debugLabel: 'player_play_next');
  final _cancelFocus = FocusNode(debugLabel: 'player_cancel_next');
  late final SeekPreview _preview;
  final _pip = Pip();
  StreamSubscription<bool>? _completed;
  bool _pipSupported = false;
  bool _inPip = false;
  bool _settingsPanel = false;
  bool _cardShown = false;
  bool _skipShown = false;

  double _rate = 1;
  double _subtitleScale = 1;
  bool _autoplay = true;

  // These belong to one video and reset when another opens.
  late String _videoId;
  Duration _subtitleDelay = Duration.zero;
  bool _nextCancelled = false;
  bool _advanced = false;
  IntroTimes? _chapterIntro;
  Duration? _markStart, _markEnd;

  int _appliedOpen = 0;
  bool _chaptersRead = true;

  PlaybackTuning? get _tuning {
    final e = c.engine;
    return e is PlaybackTuning ? e as PlaybackTuning : null;
  }

  @override
  void initState() {
    super.initState();
    isTv = ref.read(deviceFormFactorProvider).value?.isTv ?? false;
    _videoId = widget.item.id;
    _preview = SeekPreview(() {
      if (mounted) setState(() {});
    });
    c = PlayerController(
      engine: ref.read(playbackEngineFactoryProvider)(),
      api: widget.source ?? ref.read(tvApiClientProvider),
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
        _syncExtras();
        if (mounted) setState(() {});
      });
    final savedWorker = ref.read(preferWorkerStreamProvider).value;
    if (widget.source != null) {
      c.engine.prefersWorkerStream = false;
    } else if (savedWorker != null) {
      c.engine.prefersWorkerStream = savedWorker;
    }
    _completed = _tuning?.completedStream.listen((done) {
      if (done) _onCompleted();
    });
    c.start(startS: widget.overrideStartPositionS);
    unawaited(_loadSettings());
    if (!isTv) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      _pip.listen((inPip) {
        if (!mounted) return;
        setState(() => _inPip = inPip);
        if (!inPip) {
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        }
      });
      _pip.supported().then((ok) {
        if (mounted && ok) setState(() => _pipSupported = true);
      });
    }
    _showOverlay(focusPlay: true);
  }

  Future<void> _loadSettings() async {
    final storage = ref.read(secureStorageProvider);
    final scale = await storage.readSetting('player_subtitle_scale');
    final rate = await storage.readSetting('player_rate');
    final autoplay = await storage.readSetting('player_autoplay');
    if (!mounted) return;
    setState(() {
      _subtitleScale = double.tryParse(scale ?? '') ?? _subtitleScale;
      _rate = double.tryParse(rate ?? '') ?? _rate;
      _autoplay = autoplay != 'false';
    });
    _tuning?.subtitleScale.value = _subtitleScale;
    if (_appliedOpen > 0) _tuning?.setRate(_rate);
  }

  void _saveSetting(String name, Object value) => unawaited(
        ref.read(secureStorageProvider).saveSetting(name, '$value'),
      );

  void _syncExtras() {
    if (c.currentItem.id != _videoId) {
      _videoId = c.currentItem.id;
      _subtitleDelay = Duration.zero;
      _nextCancelled = false;
      _advanced = false;
      _chapterIntro = null;
      _markStart = _markEnd = null;
      _preview.reset();
    }
    if (c.opened != _appliedOpen) {
      _appliedOpen = c.opened;
      _chaptersRead = false;
      _tuning?.subtitleScale.value = _subtitleScale;
      _tuning?.setRate(_rate);
      _tuning?.setSubtitleDelay(_subtitleDelay);
    }
    if (!_chaptersRead && !c.changingVideo && c.duration > Duration.zero) {
      _chaptersRead = true;
      unawaited(_readChapters(_appliedOpen));
    }
    if (!isTv) _pip.setWanted(c.playing && c.error == null);
  }

  Future<void> _readChapters(int open) async {
    final tuning = _tuning;
    if (tuning == null) return;
    final List<Chapter> chapters;
    try {
      chapters = await tuning.readChapters();
    } catch (_) {
      return; // No chapters just means no skip button.
    }
    if (!mounted || open != c.opened || c.changingVideo) return;
    final title = RegExp(r'\b(intro|opening|op)\b', caseSensitive: false);
    IntroTimes? found;
    for (var i = 0; i < chapters.length - 1; i++) {
      final start = chapters[i].start;
      final end = chapters[i + 1].start;
      if (title.hasMatch(chapters[i].title) &&
          end - start >= const Duration(seconds: 5) &&
          end - start <= const Duration(minutes: 5)) {
        found = (start: start, end: end);
        break;
      }
    }
    setState(() => _chapterIntro = found);
  }

  Duration get _now => _pendingSeekTarget ?? c.position;

  /// The intro the video is inside right now, if any.
  IntroTimes? get _activeIntro {
    final intro = c.intro ?? _chapterIntro;
    if (intro == null || c.error != null || c.duration <= Duration.zero) {
      return null;
    }
    final at = _now;
    return at >= intro.start && intro.end - at > const Duration(seconds: 1)
        ? intro
        : null;
  }

  void _skipIntro() {
    final intro = _activeIntro;
    if (intro != null) unawaited(_seekAndHold(intro.end));
    setState(() {});
  }

  bool get _showUpNext {
    final left = c.duration - _now;
    return c.nextEpisode != null &&
        _autoplay &&
        !_nextCancelled &&
        !scrubbing &&
        dragPos == null &&
        !panelOpen &&
        c.error == null &&
        c.duration > const Duration(minutes: 5) &&
        _now > Duration.zero &&
        left <= const Duration(seconds: 20);
  }

  void _playNext() {
    final next = c.nextEpisode;
    if (next == null || _advanced) return;
    _advanced = true;
    unawaited(c.playNext(next));
  }

  void _onCompleted() {
    if (!mounted || c.changingVideo || c.error != null || _advanced) return;
    if (c.nextEpisode != null && _autoplay && !_nextCancelled) {
      _playNext();
      return;
    }
    unawaited(c.saveProgress());
    if (c.nextEpisode != null) _showOverlay(focusPlay: true);
  }

  void _cancelNext() {
    setState(() => _nextCancelled = true);
  }

  bool get _cardHasFocus => _nextFocus.hasFocus || _cancelFocus.hasFocus;

  void _focusRoot() {
    if (!_cardHasFocus) _root.requestFocus();
  }

  /// Moves focus onto the next-episode card when it appears, and somewhere
  /// sensible when a focused card or skip button goes away.
  void _syncFocus(bool card, bool skip) {
    final lostCard = _cardShown && !card && _cardHasFocus;
    final lostSkip = _skipShown && !skip && _skipFocus.hasFocus;
    final newCard = card && !_cardShown;
    _cardShown = card;
    _skipShown = skip;
    if (!isTv || !(newCard || lostCard || lostSkip)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || panelOpen) return;
      if (newCard) {
        _nextFocus.requestFocus();
      } else {
        (overlay ? _playFocus : _root).requestFocus();
      }
    });
  }

  void _openSettings() {
    _openPanel();
    setState(() => _settingsPanel = true);
  }

  void _setRate(double rate) {
    setState(() => _rate = rate);
    _tuning?.setRate(rate);
    _saveSetting('player_rate', rate);
  }

  void _setSubtitleScale(double scale) {
    setState(() => _subtitleScale = scale);
    _tuning?.subtitleScale.value = scale;
    _saveSetting('player_subtitle_scale', scale);
  }

  void _setSubtitleDelay(Duration delay) {
    setState(() => _subtitleDelay = delay);
    _tuning?.setSubtitleDelay(delay);
  }

  void _setAutoplay(bool value) {
    setState(() => _autoplay = value);
    _saveSetting('player_autoplay', value);
  }

  void _markIntro({Duration? start, Duration? end}) {
    setState(() {
      _markStart = start ?? _markStart;
      _markEnd = end ?? _markEnd;
    });
    final from = _markStart, to = _markEnd;
    if (from == null || to == null) {
      _flash(start != null ? 'Intro start marked' : 'Intro end marked');
    } else if (to <= from) {
      _flash('The intro must end after it starts',
          const Duration(seconds: 3));
    } else {
      unawaited(_saveIntro((start: from, end: to)));
    }
  }

  Future<void> _saveIntro(IntroTimes? intro) async {
    final admin = ref.read(adminApiClientProvider);
    if (admin == null) return;
    final id = c.currentItem.id;
    try {
      await admin.setIntro(id, intro);
      if (!mounted || id != c.currentItem.id) return;
      setState(() {
        c.intro = intro;
        _markStart = _markEnd = null;
      });
      _flash(intro == null ? 'Intro cleared' : 'Intro saved',
          const Duration(seconds: 2));
    } catch (e) {
      if (!mounted) return;
      final message = e is HomeflixApiException ? e.message : '$e';
      _flash(
        message == 'Route not found'
            ? 'Your Worker needs an update first.'
            : message,
        const Duration(seconds: 4),
      );
    }
  }

  void _previewAt(Duration target) {
    final url = c.sessionUrl;
    if (widget.source == null && url != null) _preview.show(url, target);
  }

  Widget _settings() {
    final admin = c.currentItem.kind == ItemKind.episode && widget.source == null
        ? ref.watch(adminApiClientProvider)
        : null;
    return PlaybackSettingsPanel(
      key: const Key('settings_panel'),
      isTv: isTv,
      tuning: _tuning != null,
      rate: _rate,
      subtitleScale: _subtitleScale,
      subtitleDelay: _subtitleDelay,
      autoplay: _autoplay,
      onRate: _setRate,
      onSubtitleScale: _setSubtitleScale,
      onSubtitleDelay: _setSubtitleDelay,
      onAutoplay: _setAutoplay,
      onClose: _closePanel,
      canMarkIntro: (admin?.adminToken ?? '').isNotEmpty,
      introStart: _markStart == null ? null : formatDuration(_markStart!),
      introEnd: _markEnd == null ? null : formatDuration(_markEnd!),
      onIntroStart: () => _markIntro(start: _now),
      onIntroEnd: () => _markIntro(end: _now),
      onIntroClear: () => _saveIntro(null),
    );
  }

  Future<void> _switchStream(bool worker) async {
    _showOverlay();
    if (c.switching || worker == c.usesWorkerStream) return;
    final pref = ref.read(preferWorkerStreamProvider.notifier);
    final ok = await c.switchStream(worker: worker);
    if (ok) unawaited(pref.save(worker));
    if (!mounted) return;
    if (c.directUnavailable) {
      _flash(
        'R2 keys not set on Worker. Using $_workersLabel',
        const Duration(seconds: 3),
      );
    } else if (ok) {
      _flash(worker ? _workersLabel : 'R2 Direct');
    }
    _showOverlay();
  }

  Future<void> _addSubtitle() async {
    final wasPlaying = c.engine.isPlaying;
    final itemId = c.currentItem.id;
    if (wasPlaying) await c.engine.playOrPause();
    ExternalSubtitle? sub;
    String? problem;
    try {
      sub = await pickSubtitleFile();
    } on FormatException catch (e) {
      problem = e.message;
    } on MissingPluginException {
      problem = 'Adding files is not available on this device.';
    }
    if (!mounted) return;
    // The file picker brings the system bars back.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (wasPlaying && !c.engine.isPlaying) await c.engine.playOrPause();
    if (!mounted) return;
    if (sub == null) {
      if (problem != null) _flash(problem, const Duration(seconds: 3));
      return;
    }
    c.addLocalSubtitle(sub);
    _closePanel();
    _flash('Showing ${sub.label} subtitles', const Duration(seconds: 2));

    if (widget.source != null) return; // Not a video on the Worker.
    final admin = ref.read(adminApiClientProvider);
    if (admin == null || (admin.adminToken ?? '').isEmpty) return;
    try {
      await admin.uploadSubtitle(itemId, sub);
      c.markSubtitleUploaded(sub);
      if (mounted) {
        _flash('Saved for your other devices', const Duration(seconds: 2));
      }
    } catch (e) {
      if (!mounted) return;
      final why = e is FormatException ? e.message : 'Check your connection.';
      _flash('Showing here only. $why', const Duration(seconds: 4));
    }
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
        _focusRoot();
      }
    });
  }

  void _hideNow() {
    _hide?.cancel();
    setState(() => overlay = false);
    _focusRoot();
  }

  void _flash(String s, [Duration d = const Duration(milliseconds: 900)]) {
    _badgeTimer?.cancel();
    setState(() => badge = s);
    _badgeTimer = Timer(d, () {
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
    // The card hides while scrubbing; keep the keys coming here.
    if (_cardHasFocus) _root.requestFocus();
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
    _previewAt(next);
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
      _preview.hide();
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
          _focusRoot();
        } else {
          _exit();
        }
      }
      return KeyEventResult.handled;
    }

    if (panelOpen) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.arrowRight && _nextFocus.hasFocus) {
        _cancelFocus.requestFocus();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft && _cancelFocus.hasFocus) {
        _nextFocus.requestFocus();
        return KeyEventResult.handled;
      }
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
              key == LogicalKeyboardKey.enter) &&
          _activeIntro != null) {
        _skipIntro();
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
      _settingsPanel = false;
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
          preview: isPeeking ? _preview.picture : null,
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
                  final target = Duration(milliseconds: (r * ms).round());
                  setState(() => dragPos = target);
                  _previewAt(target);
                },
          onDragEnd: () async {
            final t = dragPos;
            _preview.hide();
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
            const SizedBox(width: 16),
            TvIconButton(
              key: const Key('player_settings'),
              label: 'Playback settings',
              icon: LucideIcons.slidersHorizontal,
              showLabel: true,
              onTap: _openSettings,
            ),
          ],
        ),
      );
    }
    return Row(
      children: [
        const Spacer(),
        _phoneAction(
          const Key('player_audio_subs'),
          'Audio & Subtitles',
          LucideIcons.captions,
          _openPanel,
        ),
        _phoneAction(
          const Key('player_settings'),
          'Playback settings',
          LucideIcons.slidersHorizontal,
          _openSettings,
        ),
      ],
    );
  }

  Widget _phoneAction(Key key, String label, IconData icon, VoidCallback tap) =>
      Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(8),
          onTap: tap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: HomeflixColors.textPrimary),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: const TextStyle(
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
      );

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
    final showCard = !_inPip && _showUpNext;
    final showSkip =
        !_inPip && !showCard && !panelOpen && _activeIntro != null;
    _syncFocus(showCard, showSkip);
    // Above the progress bar while the controls are up.
    final cornerBottom = overlay ? (isTv ? 176.0 : 116.0) : (isTv ? 48.0 : 24.0);
    final cornerRight = isTv ? 48.0 : 24.0;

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
              // Picture-in-picture shows the video alone.
              if (!_inPip) ...[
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
                              if (showBadge) ...[
                                const SizedBox(width: 12),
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
                              if (_pipSupported)
                                IconButton(
                                  key: const Key('player_pip'),
                                  tooltip: 'Picture-in-picture',
                                  color: HomeflixColors.textPrimary,
                                  onPressed: _pip.enter,
                                  icon: const Icon(
                                    LucideIcons.pictureInPicture2,
                                  ),
                                ),
                              const SizedBox(width: 12),
                              // Last, so the badge coming and going never moves it.
                              if (widget.source == null)
                                StreamSourceToggle(
                                  key: const Key('player_stream_toggle'),
                                  worker: c.usesWorkerStream,
                                  isTv: isTv,
                                  onChanged: _switchStream,
                                )
                              else if (widget.status case final status?)
                                ValueListenableBuilder<String>(
                                  valueListenable: status,
                                  builder: (_, text, _) => Text(
                                    text,
                                    style: TextStyle(
                                      fontSize: isTv ? 16 : 12,
                                      fontWeight: FontWeight.w600,
                                      color: HomeflixColors.textSecondary,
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
                if (showSkip)
                  Positioned(
                    right: cornerRight,
                    bottom: cornerBottom,
                    child: PlayerButton(
                      key: const Key('skip_intro'),
                      isTv: isTv,
                      label: 'Skip intro',
                      icon: LucideIcons.skipForward,
                      focusNode: isTv ? _skipFocus : null,
                      onTap: _skipIntro,
                    ),
                  ),
                if (showCard)
                  Positioned(
                    right: cornerRight,
                    bottom: cornerBottom,
                    child: UpNextCard(
                      key: const Key('up_next_card'),
                      isTv: isTv,
                      label: c.nextEpisode!.episodeLabel ??
                          c.nextEpisode!.title,
                      seconds: ((c.duration - _now).inMilliseconds / 1000)
                          .ceil()
                          .clamp(0, 20),
                      playFocus: _nextFocus,
                      cancelFocus: _cancelFocus,
                      onPlay: _playNext,
                      onCancel: _cancelNext,
                    ),
                  ),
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
                    child: _settingsPanel ? _settings() : TrackSidePanel(
                      key: const Key('track_panel'),
                      tracks: c.panelTracks,
                      selected: c.panelSelected,
                      isTv: isTv,
                      initialAudio: panelAudio,
                      onPick: c.pickTrack,
                      onAddSubtitle: isTv ? null : _addSubtitle,
                      onClose: _closePanel,
                    ),
                  ),
                ],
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
    _completed?.cancel();
    _preview.reset();
    _pip.dispose();
    c.dispose();
    _skipFocus.dispose();
    _nextFocus.dispose();
    _cancelFocus.dispose();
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

const _workersLabel = '${AppConfig.proxyParallel}× Workers';

/// Two-way switch between reading R2 directly and the parallel Worker stream.
/// Phone: tap a side. TV: one focus stop, OK flips it.
class StreamSourceToggle extends StatelessWidget {
  const StreamSourceToggle({
    super.key,
    required this.worker,
    required this.isTv,
    required this.onChanged,
  });

  final bool worker, isTv;
  final ValueChanged<bool> onChanged;

  Widget _side(String label, bool value) {
    final active = worker == value;
    final face = Container(
      constraints: BoxConstraints(minHeight: isTv ? 40 : 32),
      padding: EdgeInsets.symmetric(horizontal: isTv ? 16 : 11),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? HomeflixColors.textPrimary : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: isTv ? 16 : 12,
          fontWeight: FontWeight.w700,
          color:
              active ? HomeflixColors.background : HomeflixColors.textSecondary,
        ),
      ),
    );
    if (isTv) return face;
    return Semantics(
      button: true,
      selected: active,
      child: GestureDetector(
        key: Key(value ? 'stream_worker' : 'stream_r2'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(value),
        // Extra vertical padding keeps the touch target at 48 px.
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: face,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sides = IntrinsicHeight(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [_side('R2 Direct', false), _side(_workersLabel, true)],
      ),
    );
    final pill = DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: EdgeInsets.all(isTv ? 4 : 2),
        child: sides,
      ),
    );
    if (!isTv) return pill;
    return Semantics(
      button: true,
      label: 'Stream source: ${worker ? _workersLabel : 'R2 Direct'}',
      excludeSemantics: true,
      child: DpadRegion(
        child: DpadFocusable(
          onSelect: () => onChanged(!worker),
          effects: tvFocusEffects(
            radius: 24,
            scale: 1.05,
            borderColor: HomeflixColors.accent,
          ),
          child: pill,
        ),
      ),
    );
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
    this.preview,
    this.onTap,
    this.onDrag,
    this.onDragEnd,
  });

  final double played, buffered;
  final bool focused, showThumb, isTv;
  final String? previewLabel;

  /// Picture of the seek target, shown above the time bubble.
  final Uint8List? preview;
  final ValueChanged<double>? onTap, onDrag;
  final VoidCallback? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final h = focused ? (isTv ? 12.0 : 10.0) : (isTv ? 8.0 : 6.0);
    final thumbSize = focused ? (isTv ? 26.0 : 22.0) : (isTv ? 20.0 : 18.0);
    final bubbleWidth = isTv ? 116.0 : 88.0;
    final bubbleTop = isTv ? -40.0 : -32.0;
    final pictureWidth = isTv ? 240.0 : 160.0;
    final pictureHeight = pictureWidth * 9 / 16;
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
                if (preview != null)
                  Positioned(
                    left: w > pictureWidth
                        ? (thumbX - pictureWidth / 2)
                            .clamp(0.0, w - pictureWidth)
                        : 0.0,
                    top: bubbleTop - 6 - pictureHeight,
                    width: pictureWidth,
                    height: pictureHeight,
                    child: IgnorePointer(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          preview!,
                          key: const Key('seek_preview_image'),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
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
