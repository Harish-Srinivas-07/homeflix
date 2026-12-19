import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'config.dart';

/// Creates a [Player] tuned for low-RAM HTTP-range streaming:
/// - No disk caching (`cache-on-disk=no`) so full files are never saved.
/// - Compact rolling forward buffer (24 MB) and tiny back-buffer (4 MB) so
///   TV RAM stays lean while keeping seeks and Wi-Fi hiccups smooth.
/// - Hardware decoding (`hwdec=auto-safe`) and HTTP reconnect on drop.
Player createLowRamStreamingPlayer() {
  final player = Player(
    configuration: const PlayerConfiguration(
      bufferSize: AppConfig.playerBufferSizeBytes,
    ),
  );

  final platform = player.platform;
  if (platform is NativePlayer) {
    final props = <String, String>{
      'cache': 'yes',
      'cache-on-disk': 'no',
      'demuxer-max-bytes': '${AppConfig.playerBufferSizeBytes}',
      'demuxer-max-back-bytes': '${AppConfig.playerBackBufferSizeBytes}',
      'demuxer-readahead-secs': '${AppConfig.playerReadaheadSeconds}',
      'cache-pause-initial': 'yes',
      'cache-pause-wait': '2',
      'network-timeout': '15',
      'hwdec': 'auto-safe',
      'stream-lavf-o':
          'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
      'sub-back-color': '#00000000',
      'sub-border-size': '2',
      'sub-border-color': '#CC000000',
      'sub-shadow-offset': '1',
      'sub-shadow-color': '#CC000000',
    };
    for (final entry in props.entries) {
      platform.setProperty(entry.key, entry.value);
    }
  }

  return player;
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

  Future<void> open(String url, {Duration? start, bool play = true});
  Future<void> seek(Duration position);
  Future<void> playOrPause();
  Future<void> setAudioTrack(AudioTrack track);
  Future<void> setSubtitleTrack(SubtitleTrack track);
  Future<void> stop();
  Future<void> dispose();
  Widget buildVideo({BoxFit fit = BoxFit.contain});
}

class MediaKitPlaybackEngine implements PlaybackEngine {
  MediaKitPlaybackEngine()
      : _player = createLowRamStreamingPlayer() {
    _controller = VideoController(_player);
  }

  final Player _player;
  late final VideoController _controller;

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
  Stream<String> get errorStream => _player.stream.error;

  @override
  bool get isPlaying => _player.state.playing;

  @override
  Future<void> open(String url, {Duration? start, bool play = true}) {
    return _player.open(
      Media(
        url,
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
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();

  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) {
    return Video(
      controller: _controller,
      fit: fit,
      controls: NoVideoControls,
      subtitleViewConfiguration: const SubtitleViewConfiguration(
        style: TextStyle(
          height: 1.3,
          fontSize: 48.0,
          letterSpacing: 0.2,
          wordSpacing: 0.0,
          color: Color(0xffffffff),
          fontWeight: FontWeight.w600,
          shadows: [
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
        padding: EdgeInsets.fromLTRB(32.0, 0.0, 32.0, 36.0),
      ),
    );
  }
}
