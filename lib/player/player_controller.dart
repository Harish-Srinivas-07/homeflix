import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../core/models.dart';
import '../core/player_config.dart';
import '../core/subtitle_file.dart';
import '../core/config.dart';

class PlayerController extends ChangeNotifier {
  PlayerController({
    required this.engine,
    required this.api,
    required MediaItem item,
    this.episodes = const [],
  }) : currentItem = item;

  final PlaybackEngine engine;
  final PlaybackSource? api;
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

  /// True while [switchStream] is reopening the video from the other source.
  bool switching = false;

  /// True when R2 direct was requested but the Worker has no R2 keys.
  bool directUnavailable = false;

  bool get usesWorkerStream => engine.prefersWorkerStream;

  /// The stream address of the open video.
  String? sessionUrl;

  /// The marked intro of the open video.
  IntroTimes? intro;

  /// Counts successful opens.
  int opened = 0;

  /// True from asking for another video until the engine is given it. The old
  /// video's timeline is ignored meanwhile.
  bool changingVideo = false;

  /// Saved position to check once the engine reports how long the video is.
  int? _finishCheckS;

  bool _refreshing = false;
  int _openSeq = 0;
  int? _startS;
  bool _engineOpened = false;
  bool _loaded = false; // The open video has reported a real position.
  bool _holdTimeline = false; // Keep the bar still while reopening.
  AudioTrack? _pickedAudio, _restoreAudio;
  SubtitleTrack? _pickedSubtitle, _restoreSubtitle;
  List<ExternalSubtitle> _savedSubs = const [];
  final _localSubs = <ExternalSubtitle>[];
  final _uploadedSubs = <ExternalSubtitle>{};

  /// Files added by the user, with titles unique within this video. The
  /// title is how a file is recognised once the engine has loaded it.
  List<ExternalSubtitle> get _externalSubs {
    final used = <String>{};
    return [
      for (final s in [..._savedSubs, ..._localSubs])
        () {
          final base = '${s.label} (added)';
          var title = base;
          for (var n = 2; !used.add(title); n++) {
            title = '$base $n';
          }
          return s.withLabel(title);
        }(),
    ];
  }

  static SubtitleTrack _toTrack(ExternalSubtitle s) => s.url != null
      ? SubtitleTrack.uri(s.url!, title: s.label, language: s.language)
      : SubtitleTrack.data(s.text!, title: s.label, language: s.language);

  ExternalSubtitle? _externalFor(SubtitleTrack t) => t.title == null
      ? null
      : _externalSubs.where((s) => s.label == t.title).firstOrNull;

  /// The video's own subtitle tracks plus the added files, each listed once.
  Tracks get panelTracks => Tracks(
        video: tracks.video,
        audio: tracks.audio,
        subtitle: [
          ...tracks.subtitle.where((t) => _externalFor(t) == null),
          ..._externalSubs.map(_toTrack),
        ],
      );

  Track get panelSelected {
    final ext = _externalFor(selected.subtitle);
    return ext == null
        ? selected
        : selected.copyWith(subtitle: _toTrack(ext));
  }

  /// Shows a subtitle file picked on this device right away.
  void addLocalSubtitle(ExternalSubtitle sub) {
    _localSubs.add(sub);
    pickTrack(_toTrack(_externalSubs.last));
    _notify();
  }

  /// Call once [sub] is saved on the Worker, so reopening lists it once.
  void markSubtitleUploaded(ExternalSubtitle sub) => _uploadedSubs.add(sub);

  void _setSubtitle(SubtitleTrack t) {
    final ext = _externalFor(t);
    if (ext == null) {
      engine.setSubtitleTrack(t);
      return;
    }
    // Reuse the copy the engine already loaded instead of adding it twice.
    final loaded = tracks.subtitle
        .where((s) => s.title == ext.label && !s.uri && !s.data)
        .firstOrNull;
    engine.setSubtitleTrack(loaded ?? _toTrack(ext));
  }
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
    on(engine.positionStream, (v) {
      if (changingVideo) return;
      if (v > Duration.zero && _engineOpened) {
        _loaded = true;
        _holdTimeline = false;
      }
      if (_holdTimeline && v == Duration.zero) return;
      position = v;
    });
    on(engine.durationStream, (v) {
      if (changingVideo || (_holdTimeline && v == Duration.zero)) return;
      duration = v;
      final saved = _finishCheckS;
      if (saved != null && v > Duration.zero) {
        _finishCheckS = null;
        if (_isFinished(saved, v.inSeconds)) engine.seek(Duration.zero);
      }
    });
    on(engine.bufferStream, (v) {
      if (!changingVideo) buffered = v;
    });
    on(engine.bufferingStream, (v) => buffering = v);
    on(engine.playingStream, (v) => playing = v);
    on(engine.tracksStream, (v) {
      tracks = v;
      _restorePickedTracks(v);
    });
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

  static bool _isFinished(int positionS, int durationS) =>
      positionS > 0 &&
      (durationS - positionS <= 60 || positionS > durationS * 0.95);

  Future<void> open(
    MediaItem item, {
    int? startS,
    bool play = true,
    bool restartIfFinished = false,
  }) async {
    final seq = ++_openSeq;
    final client = api;
    if (client == null) {
      error = 'Playback access is not paired.';
      buffering = false;
      _notify();
      return;
    }
    final sameItem = item.id == currentItem.id;
    if (!sameItem) {
      _pickedAudio = null;
      _pickedSubtitle = null;
      _savedSubs = const [];
      _localSubs.clear();
      _uploadedSubs.clear();
      // Never save the old video's position under the new one.
      _progressTimer?.cancel();
      position = duration = buffered = Duration.zero;
      changingVideo = true;
      sessionUrl = null;
      intro = null;
    }
    _finishCheckS = null;
    _holdTimeline = sameItem && position > Duration.zero;
    _startS = startS;
    _engineOpened = false;
    _loaded = false;
    directUnavailable = false;
    currentItem = item;
    error = null;
    buffering = true;
    _notify();
    try {
      final session = await client.getPlaybackSession(
        item.id,
        preferWorkerStream: engine.prefersWorkerStream,
      );
      if (_disposed || seq != _openSeq) return;
      if (!engine.prefersWorkerStream && session.isWorkerStream) {
        directUnavailable = true;
        engine.prefersWorkerStream = true;
      }
      _savedSubs = session.subtitles;
      // The Worker now lists these itself.
      _localSubs.removeWhere(_uploadedSubs.contains);
      tracks = const Tracks(); // Files loaded into the old stream are gone.
      _restoreAudio = _pickedAudio;
      _restoreSubtitle = _pickedSubtitle;
      var resume = startS ?? session.positionS;
      if (restartIfFinished) {
        final length = item.durationS ?? 0;
        if (length <= 0) {
          _finishCheckS = resume;
        } else if (_isFinished(resume, length)) {
          resume = _startS = 0;
        }
      }
      sessionUrl = session.url;
      intro = session.intro;
      changingVideo = false;
      await engine.open(
        session.url,
        start: resume > 0 ? Duration(seconds: resume) : null,
        play: play,
      );
      if (_disposed || seq != _openSeq) return;
      _engineOpened = true;
      opened++;
      _progressTimer?.cancel();
      _progressTimer = Timer.periodic(
        AppConfig.progressSaveInterval,
        (_) => saveProgress(),
      );
      _notify();
    } catch (e) {
      if (_disposed || seq != _openSeq) return;
      error = 'Playback failed: $e';
      buffering = false;
      _notify();
    }
  }

  Future<void> refreshAndResume() async {
    _refreshing = true;
    try {
      await open(currentItem, startS: _resumeS);
    } finally {
      _refreshing = false;
    }
  }

  /// Where to resume when reopening the current video. Before the first real
  /// position arrives, fall back to the start point that was asked for.
  int? get _resumeS => _loaded ? position.inSeconds : _startS;

  /// Reopens the current video from the Worker or directly from R2, keeping
  /// the position, play/pause state and picked tracks. Returns true when the
  /// requested source is the one now in use.
  Future<bool> switchStream({required bool worker}) async {
    if (switching || worker == engine.prefersWorkerStream) return false;
    switching = true;
    final play = engine.isPlaying || !_loaded || error != null;
    engine.prefersWorkerStream = worker;
    try {
      await open(currentItem, startS: _resumeS, play: play);
    } finally {
      switching = false;
      _notify();
    }
    return error == null && engine.prefersWorkerStream == worker;
  }

  void _restorePickedTracks(Tracks t) {
    final audio = _restoreAudio;
    final subtitle = _restoreSubtitle;
    if (audio == null && subtitle == null) return;
    // `auto`/`no` are always listed; wait for the file's own tracks.
    if (!t.audio.any((a) => a.id != 'auto' && a.id != 'no')) return;
    _restoreAudio = null;
    _restoreSubtitle = null;
    if (audio != null && t.audio.any((a) => a.id == audio.id)) {
      engine.setAudioTrack(audio);
    }
    if (subtitle != null &&
        (_externalFor(subtitle) != null ||
            t.subtitle.any((s) => s.id == subtitle.id))) {
      _setSubtitle(subtitle);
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

  /// Moves on to [ep], from the start if it was already watched to the end.
  Future<void> playNext(MediaItem ep) async {
    await saveProgress();
    if (!_disposed) await open(ep, restartIfFinished: true);
  }

  void pickTrack(Object t) {
    if (t is AudioTrack) {
      _pickedAudio = t;
      engine.setAudioTrack(t);
    } else if (t is SubtitleTrack) {
      _pickedSubtitle = t;
      _setSubtitle(t);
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
