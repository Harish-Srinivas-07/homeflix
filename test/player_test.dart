import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/config.dart';
import 'package:homeflix/core/device.dart';
import 'package:homeflix/core/models.dart';
import 'package:homeflix/core/player_config.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/player/player_controller.dart';
import 'package:homeflix/player/player_screen.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlaybackEngine implements PlaybackEngine {
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration>.broadcast();
  final _bufferCtrl = StreamController<Duration>.broadcast();
  final _bufferingCtrl = StreamController<bool>.broadcast();
  final _playingCtrl = StreamController<bool>.broadcast();
  final _tracksCtrl = StreamController<Tracks>.broadcast();
  final _trackCtrl = StreamController<Track>.broadcast();
  final _errorCtrl = StreamController<String>.broadcast();

  final List<({String url, Duration? start, bool play})> openCalls = [];
  final List<Duration> seekCalls = [];
  AudioTrack? lastAudioTrack;
  SubtitleTrack? lastSubtitleTrack;
  Track _selectedTracks = const Track();
  bool stopped = false;
  bool disposed = false;
  bool _playing = false;

  @override
  Stream<Duration> get positionStream => _positionCtrl.stream;
  @override
  Stream<Duration> get durationStream => _durationCtrl.stream;
  @override
  Stream<Duration> get bufferStream => _bufferCtrl.stream;
  @override
  Stream<bool> get bufferingStream => _bufferingCtrl.stream;
  @override
  Stream<bool> get playingStream => _playingCtrl.stream;
  @override
  Stream<Tracks> get tracksStream => _tracksCtrl.stream;
  @override
  Stream<Track> get trackStream => _trackCtrl.stream;
  @override
  Stream<String> get errorStream => _errorCtrl.stream;

  @override
  bool get isPlaying => _playing;

  @override
  bool get prefersWorkerStream => false;

  void emitState({
    Duration? position,
    Duration? duration,
    Duration? buffer,
    bool? buffering,
    bool? playing,
    Tracks? tracks,
    Track? selectedTrack,
    String? error,
  }) {
    if (duration != null) _durationCtrl.add(duration);
    if (position != null) _positionCtrl.add(position);
    if (buffer != null) _bufferCtrl.add(buffer);
    if (buffering != null) _bufferingCtrl.add(buffering);
    if (playing != null) {
      _playing = playing;
      _playingCtrl.add(playing);
    }
    if (tracks != null) {
      _tracksCtrl.add(tracks);
    }
    if (selectedTrack != null) {
      _selectedTracks = selectedTrack;
      _trackCtrl.add(selectedTrack);
    }
    if (error != null) _errorCtrl.add(error);
  }

  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    openCalls.add((url: url, start: start, play: play));
    _playing = play;
    _playingCtrl.add(play);
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls.add(position);
    _positionCtrl.add(position);
  }

  @override
  Future<void> playOrPause() async {
    _playing = !_playing;
    _playingCtrl.add(_playing);
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    lastAudioTrack = track;
    _selectedTracks = Track(
      video: _selectedTracks.video,
      audio: track,
      subtitle: _selectedTracks.subtitle,
    );
    _trackCtrl.add(_selectedTracks);
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    lastSubtitleTrack = track;
    _selectedTracks = Track(
      video: _selectedTracks.video,
      audio: _selectedTracks.audio,
      subtitle: track,
    );
    _trackCtrl.add(_selectedTracks);
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _positionCtrl.close();
    await _durationCtrl.close();
    await _bufferCtrl.close();
    await _bufferingCtrl.close();
    await _playingCtrl.close();
    await _tracksCtrl.close();
    await _trackCtrl.close();
    await _errorCtrl.close();
  }

  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) {
    return const ColoredBox(color: Colors.black);
  }
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

class _FakeTvCreds extends TvCredentialsNotifier {
  @override
  Future<TvCredentials> build() async => const TvCredentials(
        workerUrl: 'https://mock-worker.local',
        deviceToken: 'tv-token',
        deviceId: 'dev-tv',
      );
}

void main() {
  const sampleMovie = MediaItem(
    id: 'm1',
    kind: ItemKind.movie,
    title: 'Big Buck Bunny',
    status: ItemStatus.ready,
    createdAt: '2026-12-18',
    durationS: 600,
    positionS: 120,
  );

  testWidgets(
      'PlayerScreen (TV) opens presigned R2 URL, tracks buffer, recovers from 403, and obeys D-pad controls',
      (tester) async {
    var playRequests = 0;
    final savedPositions = <int>[];
    final engine = _FakePlaybackEngine();

    final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
    dio.httpClientAdapter = _StubAdapter((options) async {
      if (options.path == '/items/m1/play') {
        playRequests++;
        return ResponseBody.fromString(
          jsonEncode({
            'item_id': 'm1',
            'url':
                'https://acc.r2.cloudflarestorage.com/homeflix-media/movies/m1.mp4?v=$playRequests',
            'expires_at': '2026-12-18T18:00:00Z',
            'ttl_s': 21600,
            'position_s': 120,
          }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      if (options.path == '/items/m1/progress') {
        final data = options.data as Map<String, dynamic>;
        savedPositions.add((data['position_s'] as num).toInt());
        return ResponseBody.fromString(
          jsonEncode({'saved': true}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString('{}', 404);
    });

    final client = HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      dio: dio,
      deviceToken: 'tv-token',
    );

    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceFormFactorProvider.overrideWithValue(
            const AsyncData(
              DeviceFormFactor(
                isTv: true,
                deviceName: 'Test TV',
                hasLeanbackFeature: true,
              ),
            ),
          ),
          tvCredentialsProvider.overrideWith(_FakeTvCreds.new),
          tvApiClientProvider.overrideWithValue(client),
          playbackEngineFactoryProvider.overrideWithValue(() => engine),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(isTv: true),
          builder: Dpad.wrap(),
          home: const PlayerScreen(item: sampleMovie),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // 1. Opened presigned R2 URL directly at saved resume point (120 s)
    expect(playRequests, 1);
    expect(engine.openCalls.length, 1);
    expect(engine.openCalls.first.url, contains('movies/m1.mp4?v=1'));
    expect(engine.openCalls.first.start, const Duration(seconds: 120));

    // 2. Buffer badge hidden when buffered ahead >= 10s
    engine.emitState(
      duration: const Duration(seconds: 600),
      position: const Duration(seconds: 120),
      buffer: const Duration(seconds: 145),
      buffering: false,
      playing: true,
      tracks: Tracks(
        audio: [
          AudioTrack.no(),
          AudioTrack.auto(),
          const AudioTrack('1', null, 'eng', channels: '5.1', codec: 'aac'),
        ],
        subtitle: [
          SubtitleTrack.no(),
          SubtitleTrack.auto(),
          const SubtitleTrack('1', null, 'eng', codec: 'subrip'),
        ],
      ),
      selectedTrack: const Track(
        audio: AudioTrack('1', null, 'eng', channels: '5.1', codec: 'aac'),
        subtitle: SubtitleTrack('1', null, 'eng', codec: 'subrip'),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Buffer +25s'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Movie shows only -10, Play, +10 in center cluster (no prev/next)
    expect(find.byKey(const Key('player_prev')), findsNothing);
    expect(find.byKey(const Key('player_next')), findsNothing);
    expect(find.byKey(const Key('player_back10')), findsOneWidget);
    expect(find.byKey(const Key('player_play')), findsOneWidget);
    expect(find.byKey(const Key('player_fwd10')), findsOneWidget);
    // Movie title has no empty episodeLabel second line and centers cleanly
    expect(sampleMovie.episodeLabel, isNull);
    final titleColumn = tester.widget<Column>(
      find.ancestor(
        of: find.text('Big Buck Bunny'),
        matching: find.byType(Column),
      ).first,
    );
    expect(titleColumn.children.length, 1);

    // Low buffer (< 10s ahead) shows badge
    engine.emitState(buffer: const Duration(seconds: 126));
    await tester.pump();
    await tester.pump();
    expect(find.text('Buffer +6s'), findsOneWidget);

    // Trigger buffering spinner when Wi-Fi stalls
    engine.emitState(buffering: true, buffer: const Duration(seconds: 145));
    await tester.pump();
    await tester.pump();
    expect(find.text('Buffering...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    engine.emitState(buffering: false);
    await tester.pump();
    await tester.pump();

    // Open Audio & Subtitles side panel; picking a track keeps panel open
    await tester.tap(find.byKey(const Key('player_audio_subs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('track_panel')), findsOneWidget);
    await tester.tap(find.text('Off (Mute)'));
    await tester.pump();
    expect(engine.lastAudioTrack?.id, 'no');
    expect(find.byKey(const Key('track_panel')), findsOneWidget);

    // Back closes panel first (restores overlay), second Back hides overlay
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('track_panel')), findsNothing);
    expect(find.byKey(const Key('player_play')), findsOneWidget);

    // 3. Back hides overlay without exiting
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(const Key('player_play')), findsNothing);
    expect(find.byType(PlayerScreen), findsOneWidget);

    // 4. Hidden-overlay Right tap skips +10s
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(engine.seekCalls.last, const Duration(seconds: 130));
    expect(find.text('+10s'), findsWidgets);

    // 5. 403 URL expiry auto-refreshes presigned URL and resumes at current position
    engine.emitState(
      position: const Duration(seconds: 240),
      error: 'tcp: HTTP 403 Forbidden',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(playRequests, 2);
    expect(engine.openCalls.length, 2);
    expect(engine.openCalls.last.url, contains('movies/m1.mp4?v=2'));
    expect(engine.openCalls.last.start, const Duration(seconds: 240));

    // Dispose cleans up engine & stops stream immediately
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    expect(engine.stopped, true);
    expect(engine.disposed, true);
    expect(savedPositions, contains(240));
  });

  testWidgets('PlayerScreen (phone) opens stream, tracks buffer, handles gestures, and saves progress',
      (tester) async {
    final savedPositions = <int>[];
    final engine = _FakePlaybackEngine();

    final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
    dio.httpClientAdapter = _StubAdapter((options) async {
      if (options.path == '/items/m1/play') {
        return ResponseBody.fromString(
          jsonEncode({
            'item_id': 'm1',
            'url': 'https://acc.r2.cloudflarestorage.com/homeflix-media/movies/m1.mp4',
            'expires_at': '2026-12-18T18:00:00Z',
            'ttl_s': 21600,
            'position_s': 45,
          }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      if (options.path == '/items/m1/progress') {
        final data = options.data as Map<String, dynamic>;
        savedPositions.add((data['position_s'] as num).toInt());
        return ResponseBody.fromString(
          jsonEncode({'saved': true}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString('{}', 404);
    });

    final client = HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      dio: dio,
      deviceToken: 'tv-token',
    );

    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceFormFactorProvider.overrideWithValue(
            const AsyncData(
              DeviceFormFactor(
                isTv: false,
                deviceName: 'Test Phone',
                hasLeanbackFeature: false,
              ),
            ),
          ),
          tvCredentialsProvider.overrideWith(_FakeTvCreds.new),
          tvApiClientProvider.overrideWithValue(client),
          playbackEngineFactoryProvider.overrideWithValue(() => engine),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const PlayerScreen(item: sampleMovie),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(engine.openCalls.length, 1);
    expect(engine.openCalls.first.start, const Duration(seconds: 45));

    engine.emitState(
      duration: const Duration(seconds: 600),
      position: const Duration(seconds: 45),
      buffer: const Duration(seconds: 70),
      buffering: true,
      playing: true,
      tracks: Tracks(
        audio: [
          AudioTrack.no(),
          AudioTrack.auto(),
          const AudioTrack(
            '1',
            null,
            'eng',
            channels: '5.1',
            codec: 'aac',
            isDefault: true,
          ),
          const AudioTrack(
            '2',
            'Director Commentary',
            'hin',
            channelscount: 2,
            codec: 'eac3',
          ),
        ],
        subtitle: [
          SubtitleTrack.no(),
          SubtitleTrack.auto(),
          const SubtitleTrack('1', null, 'eng', codec: 'subrip'),
        ],
      ),
      selectedTrack: const Track(
        audio: AudioTrack(
          '1',
          null,
          'eng',
          channels: '5.1',
          codec: 'aac',
          isDefault: true,
        ),
        subtitle: SubtitleTrack('1', null, 'eng', codec: 'subrip'),
      ),
    );
    await tester.pump();

    // Buffering renders a single spinner inside the Play/Pause button (not floating above)
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byIcon(LucideIcons.pause), findsNothing);

    engine.emitState(buffering: false);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(LucideIcons.pause), findsOneWidget);

    // Side panel: Audio & Subtitles tabs; picking keeps panel open
    await tester.tap(find.byKey(const Key('player_audio_subs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('track_panel')), findsOneWidget);
    expect(find.text('Off (Mute)'), findsOneWidget);
    expect(find.text('Auto (Default)'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('5.1 · AAC · Default'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Director Commentary'),
      100,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Director Commentary'));
    await tester.pump();
    expect(engine.lastAudioTrack?.id, '2');
    expect(find.byKey(const Key('track_panel')), findsOneWidget);

    // Switch to Subtitles tab inside the same open panel
    await tester.tap(find.byKey(const Key('panel_tab_subtitles')));
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsOneWidget);
    expect(find.text('Hide subtitles'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await tester.tap(find.text('Off'));
    await tester.pump();
    expect(engine.lastSubtitleTrack?.id, 'no');
    expect(find.byKey(const Key('track_panel')), findsOneWidget);

    // Close panel via X button
    await tester.tap(find.byKey(const Key('panel_close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('track_panel')), findsNothing);

    await tester.tap(find.byKey(const Key('player_fwd10')));
    await tester.pump();
    expect(engine.seekCalls.last, const Duration(seconds: 55));

    // Tap toggles overlay off, then back on (wait past kDoubleTapTimeout)
    await tester.tapAt(const Offset(200, 100));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const Key('player_play')), findsNothing);
    await tester.tapAt(const Offset(200, 100));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const Key('player_play')), findsOneWidget);

    // Double-tap right side skips +10s
    await tester.tapAt(const Offset(650, 100));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(650, 100));
    await tester.pump(const Duration(milliseconds: 350));
    expect(engine.seekCalls.last, const Duration(seconds: 65));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    expect(engine.stopped, true);
    expect(engine.disposed, true);
    expect(savedPositions, contains(65));
  });

  group('PlayerController', () {
    const ep1 = MediaItem(
      id: 'ep1',
      kind: ItemKind.episode,
      title: 'Pilot',
      seriesTitle: 'Demo Show',
      season: 1,
      episode: 1,
      status: ItemStatus.ready,
      createdAt: '2026-12-18',
    );
    const ep2 = MediaItem(
      id: 'ep2',
      kind: ItemKind.episode,
      title: 'Second',
      seriesTitle: 'Demo Show',
      season: 1,
      episode: 2,
      status: ItemStatus.ready,
      createdAt: '2026-12-18',
    );
    const ep3 = MediaItem(
      id: 'ep3',
      kind: ItemKind.episode,
      title: 'Third',
      seriesTitle: 'Demo Show',
      season: 1,
      episode: 3,
      status: ItemStatus.ready,
      createdAt: '2026-12-18',
    );

    HomeflixApiClient makeClient({
      required void Function(String id) onPlay,
      required void Function(String id, int pos) onProgress,
    }) {
      final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
      dio.httpClientAdapter = _StubAdapter((options) async {
        final playMatch = RegExp(r'^/items/([^/]+)/play$').firstMatch(options.path);
        if (playMatch != null) {
          final id = playMatch.group(1)!;
          onPlay(id);
          return ResponseBody.fromString(
            jsonEncode({
              'item_id': id,
              'url': 'https://acc.r2.cloudflarestorage.com/homeflix-media/$id.mp4',
              'expires_at': '2026-12-18T18:00:00Z',
              'ttl_s': 21600,
              'position_s': 30,
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        final progMatch =
            RegExp(r'^/items/([^/]+)/progress$').firstMatch(options.path);
        if (progMatch != null) {
          final id = progMatch.group(1)!;
          final data = options.data as Map<String, dynamic>;
          onProgress(id, (data['position_s'] as num).toInt());
          return ResponseBody.fromString(
            jsonEncode({'saved': true}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        return ResponseBody.fromString('{}', 404);
      });
      return HomeflixApiClient(
        baseUrl: 'https://mock-worker.local',
        dio: dio,
        deviceToken: 'tv-token',
      );
    }

    test('403 triggers one refresh and resumes at the same position', () async {
      final plays = <String>[];
      final engine = _FakePlaybackEngine();
      final controller = PlayerController(
        engine: engine,
        api: makeClient(onPlay: plays.add, onProgress: (_, _) {}),
        item: sampleMovie,
      );

      controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(plays.length, 1);

      engine.emitState(
        position: const Duration(seconds: 215),
        error: 'tcp: HTTP 403 Forbidden',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(plays.length, 2);
      expect(engine.openCalls.length, 2);
      expect(engine.openCalls.last.start, const Duration(seconds: 215));
      expect(controller.error, isNull);

      controller.dispose();
    });

    test('nextEpisode and previousEpisode navigate episode list accurately', () {
      final controller = PlayerController(
        engine: _FakePlaybackEngine(),
        api: makeClient(onPlay: (_) {}, onProgress: (_, _) {}),
        item: ep2,
        episodes: const [ep1, ep2, ep3],
      );

      expect(controller.previousEpisode?.id, 'ep1');
      expect(controller.nextEpisode?.id, 'ep3');

      controller.currentItem = ep1;
      expect(controller.previousEpisode, isNull);
      expect(controller.nextEpisode?.id, 'ep2');

      controller.currentItem = ep3;
      expect(controller.previousEpisode?.id, 'ep2');
      expect(controller.nextEpisode, isNull);

      final movieController = PlayerController(
        engine: _FakePlaybackEngine(),
        api: makeClient(onPlay: (_) {}, onProgress: (_, _) {}),
        item: sampleMovie,
      );
      expect(movieController.previousEpisode, isNull);
      expect(movieController.nextEpisode, isNull);

      controller.dispose();
      movieController.dispose();
    });

    test('saves progress on dispose', () async {
      final saved = <(String, int)>[];
      final engine = _FakePlaybackEngine();
      final controller = PlayerController(
        engine: engine,
        api: makeClient(
          onPlay: (_) {},
          onProgress: (id, pos) => saved.add((id, pos)),
        ),
        item: sampleMovie,
      );

      controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      engine.emitState(position: const Duration(seconds: 175));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      controller.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(saved, contains(('m1', 175)));
      expect(engine.stopped, isTrue);
      expect(engine.disposed, isTrue);
    });
  });

  group('buildMpvStreamingProperties', () {
    test('uses Option 1 RAM buffer defaults when disk cache is unavailable', () {
      final props = buildMpvStreamingProperties();
      expect(props['cache'], 'yes');
      expect(props['cache-on-disk'], 'no');
      expect(props.containsKey('demuxer-cache-dir'), isFalse);
      expect(props['demuxer-max-bytes'], '${AppConfig.playerBufferSizeBytes}');
      expect(
        props['demuxer-max-back-bytes'],
        '${AppConfig.playerBackBufferSizeBytes}',
      );
      expect(
        props['demuxer-readahead-secs'],
        '${AppConfig.playerReadaheadSeconds}',
      );
      expect(props['cache-secs'], '${AppConfig.playerReadaheadSeconds}');
      expect(
        props['cache-pause-wait'],
        '${AppConfig.playerCachePauseWaitSeconds}',
      );
      expect(
        props['demuxer-hysteresis-secs'],
        '${AppConfig.playerDemuxerHysteresisSeconds}',
      );
      expect(
        props['network-timeout'],
        '${AppConfig.playerNetworkTimeoutSeconds}',
      );
    });

    test('falls back to RAM buffer when free storage is below threshold', () {
      final props = buildMpvStreamingProperties(
        diskCacheDir: '/data/user/0/com.harish.homeflix/cache/mpv_cache',
        usableDiskBytes: AppConfig.playerMinFreeDiskCacheBytes - 1,
      );
      expect(props['cache-on-disk'], 'no');
      expect(props.containsKey('demuxer-cache-dir'), isFalse);
      expect(
        props['demuxer-readahead-secs'],
        '${AppConfig.playerReadaheadSeconds}',
      );
    });

    test('enables Option 2 10-min disk cache when storage meets threshold', () {
      const dir = '/data/user/0/com.harish.homeflix/cache/mpv_cache';
      final props = buildMpvStreamingProperties(
        diskCacheDir: dir,
        usableDiskBytes: AppConfig.playerMinFreeDiskCacheBytes,
      );
      expect(props['cache-on-disk'], 'yes');
      expect(props['demuxer-cache-dir'], dir);
      expect(
        props['demuxer-readahead-secs'],
        '${AppConfig.playerDiskReadaheadSeconds}',
      );
      expect(props['cache-secs'], '${AppConfig.playerDiskReadaheadSeconds}');
      expect(props['demuxer-max-bytes'], '${AppConfig.playerBufferSizeBytes}');
    });
  });
}
