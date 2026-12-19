import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/player_config.dart';
import '../core/config.dart';

class PlayerController extends ChangeNotifier {
  PlayerController({
    required this.engine,
    required this.api,
    required MediaItem item,
    this.episodes = const [],
  }) : currentItem = item;

  final PlaybackEngine engine;
  final HomeflixApiClient? api;
  final List<MediaItem> episodes;

  MediaItem currentItem;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Duration buffered = Duration.zero;
  bool playing = false;
  bool buffering = true;
  String? error;
  Tracks tracks = const Tracks();
  Track selected = const Track();

  bool _refreshing = false;
  bool _disposed = false;
  Timer? _progressTimer;
  final _subs = <StreamSubscription<dynamic>>[];

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void start({int? startS}) {
    void on<T>(Stream<T> s, void Function(T) f) => _subs.add(
          s.listen((v) {
            f(v);
            _notify();
          }),
        );
    on(engine.positionStream, (v) => position = v);
    on(engine.durationStream, (v) => duration = v);
    on(engine.bufferStream, (v) => buffered = v);
    on(engine.bufferingStream, (v) => buffering = v);
    on(engine.playingStream, (v) => playing = v);
    on(engine.tracksStream, (v) => tracks = v);
    on(engine.trackStream, (v) => selected = v);
    _subs.add(
      engine.errorStream.listen((m) {
        if (m.isEmpty) return;
        if (m.contains('403') && !_refreshing) {
          refreshAndResume();
        } else {
          error = m;
          _notify();
        }
      }),
    );
    open(currentItem, startS: startS);
  }

  Future<void> open(MediaItem item, {int? startS}) async {
    final client = api;
    if (client == null) {
      error = 'Playback access is not paired.';
      buffering = false;
      _notify();
      return;
    }
    currentItem = item;
    error = null;
    buffering = true;
    _notify();
    try {
      final session = await client.getPlaybackSession(
        item.id,
        preferWorkerStream: engine.prefersWorkerStream,
      );
      if (_disposed) return;
      final resume = startS ?? session.positionS;
      await engine.open(
        session.url,
        start: resume > 0 ? Duration(seconds: resume) : null,
        play: true,
      );
      _progressTimer?.cancel();
      _progressTimer = Timer.periodic(
        AppConfig.progressSaveInterval,
        (_) => saveProgress(),
      );
    } catch (e) {
      if (_disposed) return;
      error = 'Playback failed: $e';
      buffering = false;
      _notify();
    }
  }

  Future<void> refreshAndResume() async {
    _refreshing = true;
    try {
      await open(currentItem, startS: position.inSeconds);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> saveProgress() async {
    final client = api;
    final s = position.inSeconds;
    if (client == null || s <= 0) return;
    try {
      await client.saveProgress(currentItem.id, s);
    } catch (_) {}
  }

  Future<void> seekTo(Duration d) => engine.seek(d);

  Future<void> seekBy(Duration delta) {
    final max = duration.inMilliseconds;
    final ms =
        (position + delta).inMilliseconds.clamp(0, max > 0 ? max : 1 << 30);
    return engine.seek(Duration(milliseconds: ms));
  }

  Future<void> togglePlay() async {
    await engine.playOrPause();
    if (!engine.isPlaying) await saveProgress();
  }

  MediaItem? _episodeAt(int delta) {
    if (episodes.length < 2) return null;
    final i = episodes.indexWhere((e) => e.id == currentItem.id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= episodes.length) return null;
    return episodes[j];
  }

  MediaItem? get nextEpisode => _episodeAt(1);
  MediaItem? get previousEpisode => _episodeAt(-1);

  Future<void> playEpisode(MediaItem ep) async {
    await saveProgress();
    await open(ep);
  }

  void pickTrack(Object t) {
    if (t is AudioTrack) {
      engine.setAudioTrack(t);
    } else if (t is SubtitleTrack) {
      engine.setSubtitleTrack(t);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _progressTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    saveProgress();
    engine.stop();
    engine.dispose();
    super.dispose();
  }
}
