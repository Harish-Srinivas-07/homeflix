import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'config.dart';
import 'r2_proxy.dart';

const MethodChannel _playerChannel = MethodChannel('com.harish.homeflix/player');

/// Builds `libmpv` properties for smooth HTTP-range streaming.
///
/// - **RAM mode (default):** 64 MB forward buffer, 8 MB back-buffer, 3-minute
///   read-ahead, 5 s resume wait after stall, 10 s hysteresis, 20 s timeout.
/// - **TV disk cache (guarded):** Enables `cache-on-disk=yes` with a 10-minute
///   read-ahead only when [diskCacheDir] is available and [usableDiskBytes] is
///   at least [AppConfig.playerMinFreeDiskCacheBytes] (4 GB).
Map<String, String> buildMpvStreamingProperties({
  String? diskCacheDir,
  int? usableDiskBytes,
}) {
  final useDiskCache = diskCacheDir != null &&
      diskCacheDir.isNotEmpty &&
      usableDiskBytes != null &&
      usableDiskBytes >= AppConfig.playerMinFreeDiskCacheBytes;
  final readaheadSeconds = useDiskCache
      ? AppConfig.playerDiskReadaheadSeconds
      : AppConfig.playerReadaheadSeconds;

  return <String, String>{
    'cache': 'yes',
    'cache-on-disk': useDiskCache ? 'yes' : 'no',
    if (useDiskCache) 'demuxer-cache-dir': diskCacheDir,
    'demuxer-max-bytes': '${AppConfig.playerBufferSizeBytes}',
    'demuxer-max-back-bytes': '${AppConfig.playerBackBufferSizeBytes}',
    'demuxer-readahead-secs': '$readaheadSeconds',
    'cache-secs': '$readaheadSeconds',
    'demuxer-hysteresis-secs': '${AppConfig.playerDemuxerHysteresisSeconds}',
    'cache-pause-initial': 'yes',
    'cache-pause-wait': '${AppConfig.playerCachePauseWaitSeconds}',
    'network-timeout': '${AppConfig.playerNetworkTimeoutSeconds}',
    'hwdec': 'auto-safe',
    'stream-lavf-o':
        'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
    'sub-back-color': '#00000000',
    'sub-border-size': '2',
    'sub-border-color': '#CC000000',
    'sub-shadow-offset': '1',
    'sub-shadow-color': '#CC000000',
  };
}

/// Creates a [Player] tuned for smooth HTTP-range streaming on phones and
/// low-RAM Android TVs.
Player createLowRamStreamingPlayer() {
  final player = Player(
    configuration: const PlayerConfiguration(
      bufferSize: AppConfig.playerBufferSizeBytes,
    ),
  );

  final platform = player.platform;
  if (platform is NativePlayer) {
    final props = buildMpvStreamingProperties();
    for (final entry in props.entries) {
      platform.setProperty(entry.key, entry.value);
    }
  }

  return player;
}

Future<({String path, int usableBytes})?> _prepareAndroidDiskCache() async {
  if (!Platform.isAndroid) return null;
  try {
    final raw = await _playerChannel.invokeMethod<dynamic>('prepareDiskCache');
    if (raw is Map) {
      final path = raw['path'];
      final usable = raw['usableBytes'];
      if (path is String && path.isNotEmpty && usable is num) {
        return (path: path, usableBytes: usable.toInt());
      }
    }
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
  return null;
}

Future<void> _clearAndroidDiskCache() async {
  if (!Platform.isAndroid) return;
  try {
    await _playerChannel.invokeMethod<dynamic>('clearDiskCache');
  } on MissingPluginException {
    // Ignore when channel is unavailable.
  } on PlatformException {
    // Best-effort cleanup.
  }
}

/// Thin abstraction over [Player] + [VideoController] so both TV & Mobile
/// players share identical low-RAM streaming logic and can be unit/widget
/// tested with a fake engine without requiring native `libmpv` FFI.
abstract class PlaybackEngine {
  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<Duration> get bufferStream;
  Stream<bool> get bufferingStream;
  Stream<bool> get playingStream;
  Stream<Tracks> get tracksStream;
  Stream<Track> get trackStream;
  Stream<String> get errorStream;

  bool get isPlaying;

  /// `true` streams through the Worker via the parallel loopback proxy;
  /// `false` lets the player read the R2 URL directly. Applies to the next
  /// [open].
  abstract bool prefersWorkerStream;

  Future<void> open(String url, {Duration? start, bool play = true});
  Future<void> seek(Duration position);
  Future<void> playOrPause();
  Future<void> setAudioTrack(AudioTrack track);
  Future<void> setSubtitleTrack(SubtitleTrack track);
  Future<void> stop();
  Future<void> dispose();
  Widget buildVideo({BoxFit fit = BoxFit.contain});
}

typedef Chapter = ({String title, Duration start});

/// What the real engine can do beyond plain playback. Kept apart from
/// [PlaybackEngine] so simple engines need not support it.
abstract interface class PlaybackTuning {
  /// Emits true when the video has played to its end.
  Stream<bool> get completedStream;

  Future<void> setRate(double rate);

  /// Positive shows subtitles later, negative earlier.
  Future<void> setSubtitleDelay(Duration delay);

  /// 1.0 is the normal subtitle size.
  ValueNotifier<double> get subtitleScale;

  /// Chapters of the open video; empty when it has none.
  Future<List<Chapter>> readChapters();
}

const _diskCacheProperties = {
  'cache-on-disk',
  'demuxer-readahead-secs',
  'cache-secs',
};

class MediaKitPlaybackEngine implements PlaybackEngine, PlaybackTuning {
  MediaKitPlaybackEngine({
    this.enableDiskCache = false,
    bool useParallelProxy = AppConfig.useParallelProxy,
    this.proxyParallel = AppConfig.proxyParallel,
    this.workerHost,
  })  : prefersWorkerStream = useParallelProxy,
        _player = createLowRamStreamingPlayer() {
    _controller = VideoController(_player);
    _errorSub = _player.stream.error.listen((msg) {
      if (!_errorCtrl.isClosed) _errorCtrl.add(msg);
    });
  }

  final bool enableDiskCache;
  @override
  bool prefersWorkerStream;
  final int proxyParallel;
  final String? workerHost;
  final Player _player;
  late final VideoController _controller;
  final _errorCtrl = StreamController<String>.broadcast();
  late final StreamSubscription<String> _errorSub;
  R2ParallelProxy? _proxy;
  Future<void>? _configureFuture;
  Map<String, String>? _diskCacheRestore;
  bool _diskCacheActive = false;
  bool _disposed = false;
  int _openSeq = 0;

  Future<void> _ensureConfigured() {
    return _configureFuture ??= _applyRuntimeProperties();
  }

  Future<void> _applyRuntimeProperties() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;

    String? cacheDir;
    int? usableBytes;
    if (enableDiskCache) {
      final info = await _prepareAndroidDiskCache();
      if (_disposed) return;
      cacheDir = info?.path;
      usableBytes = info?.usableBytes;
    }

    final props = buildMpvStreamingProperties(
      diskCacheDir: cacheDir,
      usableDiskBytes: usableBytes,
    );
    final usedDiskCache = props['cache-on-disk'] == 'yes';
    _diskCacheActive = usedDiskCache;
    _diskCacheRestore = usedDiskCache
        ? {
            for (final key in _diskCacheProperties)
              if (props[key] case final String value) key: value,
          }
        : null;
    debugPrint(
      '[PlayerConfig] diskCache=$usedDiskCache '
      'proxy=$prefersWorkerStream parallel=$proxyParallel',
    );
    for (final entry in props.entries) {
      if (_disposed) return;
      await platform.setProperty(entry.key, entry.value);
    }
  }

  @override
  Stream<Duration> get positionStream => _player.stream.position;

  @override
  Stream<Duration> get durationStream => _player.stream.duration;

  @override
  Stream<Duration> get bufferStream => _player.stream.buffer;

  @override
  Stream<bool> get bufferingStream => _player.stream.buffering;

  @override
  Stream<bool> get playingStream => _player.stream.playing;

  @override
  Stream<Tracks> get tracksStream => _player.stream.tracks;

  @override
  Stream<Track> get trackStream => _player.stream.track;

  @override
  Stream<String> get errorStream => _errorCtrl.stream;

  @override
  bool get isPlaying => _player.state.playing;

  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    final seq = ++_openSeq;
    final useProxy = prefersWorkerStream;
    await _ensureConfigured();
    if (_disposed || seq != _openSeq) return;
    var targetUrl = url;
    if (useProxy) {
      final proxy = _proxy ??= R2ParallelProxy(
        parallel: proxyParallel,
        workerHost: workerHost,
        onForbidden: () {
          if (!_disposed && !_errorCtrl.isClosed) {
            _errorCtrl.add('HTTP 403 Forbidden (stream link expired)');
          }
        },
      );
      targetUrl = await proxy.registerSource(url);
      // A newer open() (e.g. a source switch) wins over this one.
      if (_disposed || seq != _openSeq) return;
    }
    final platform = _player.platform;
    if (platform is NativePlayer) {
      // A torrent's local stream answers only once peers send the data.
      final local = !useProxy && Uri.tryParse(url)?.host == '127.0.0.1';
      await platform.setProperty(
        'network-timeout',
        '${local ? 180 : AppConfig.playerNetworkTimeoutSeconds}',
      );
      if (_disposed || seq != _openSeq) return;
      // A torrent keeps its own data on disk; a second copy would fill it.
      final restore = _diskCacheRestore;
      if (restore != null) {
        final wantDiskCache = !local;
        if (wantDiskCache != _diskCacheActive) {
          final next = wantDiskCache ? restore : buildMpvStreamingProperties();
          for (final key in _diskCacheProperties) {
            if (next[key] case final String value) {
              await platform.setProperty(key, value);
            }
          }
          _diskCacheActive = wantDiskCache;
          if (_disposed || seq != _openSeq) return;
        }
      }
    }
    return _player.open(
      Media(
        targetUrl,
        start: (start != null && start > Duration.zero) ? start : null,
      ),
      play: play,
    );
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> setAudioTrack(AudioTrack track) => _player.setAudioTrack(track);

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) =>
      _player.setSubtitleTrack(track);

  @override
  Stream<bool> get completedStream => _player.stream.completed;

  @override
  final ValueNotifier<double> subtitleScale = ValueNotifier(1);

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> setSubtitleDelay(Duration delay) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    await platform.setProperty('sub-delay', '${delay.inMilliseconds / 1000}');
  }

  @override
  Future<List<Chapter>> readChapters() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return const [];
    final count =
        int.tryParse(await platform.getProperty('chapter-list/count')) ?? 0;
    return [
      for (var i = 0; i < count && i < 200; i++)
        (
          title: await platform.getProperty('chapter-list/$i/title'),
          start: Duration(
            milliseconds: ((double.tryParse(
                          await platform.getProperty('chapter-list/$i/time'),
                        ) ??
                        0) *
                    1000)
                .round(),
          ),
        ),
    ];
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _proxy?.dispose();
    _proxy = null;
    await _errorSub.cancel();
    await _errorCtrl.close();
    await _player.dispose();
    subtitleScale.dispose();
    if (_diskCacheRestore != null) {
      await _clearAndroidDiskCache();
    }
  }

  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) {
    return ValueListenableBuilder<double>(
      valueListenable: subtitleScale,
      builder: (_, scale, _) => _video(fit, scale),
    );
  }

  Widget _video(BoxFit fit, double scale) {
    return Video(
      controller: _controller,
      fit: fit,
      controls: NoVideoControls,
      subtitleViewConfiguration: SubtitleViewConfiguration(
        style: TextStyle(
          height: 1.3,
          fontSize: 48.0 * scale,
          letterSpacing: 0.2,
          wordSpacing: 0.0,
          color: const Color(0xffffffff),
          fontWeight: FontWeight.w600,
          shadows: const [
            Shadow(
              color: Color(0xE6000000),
              blurRadius: 4,
              offset: Offset(0, 1.5),
            ),
            Shadow(
              color: Color(0xCC000000),
              blurRadius: 10,
              offset: Offset(0, 2),
            ),
            Shadow(
              color: Color(0xB3000000),
              blurRadius: 2,
              offset: Offset(1, 0),
            ),
            Shadow(
              color: Color(0xB3000000),
              blurRadius: 2,
              offset: Offset(-1, 0),
            ),
          ],
        ),
        textAlign: TextAlign.center,
        padding: const EdgeInsets.fromLTRB(32.0, 0.0, 32.0, 36.0),
      ),
    );
  }
}
