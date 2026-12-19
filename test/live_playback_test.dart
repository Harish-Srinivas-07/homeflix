import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/device.dart';
import 'package:homeflix/core/models.dart';
import 'package:homeflix/core/player_config.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/player/player_screen.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:media_kit/media_kit.dart';

const _liveVideoUrl = 'https://media.w3.org/2010/05/sintel/trailer.mp4';

class _LiveTestPlaybackEngine implements PlaybackEngine {
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration>.broadcast();
  final _bufferCtrl = StreamController<Duration>.broadcast();
  final _bufferingCtrl = StreamController<bool>.broadcast();
  final _playingCtrl = StreamController<bool>.broadcast();
  final _tracksCtrl = StreamController<Tracks>.broadcast();
  final _trackCtrl = StreamController<Track>.broadcast();
  final _errorCtrl = StreamController<String>.broadcast();

  String? openedUrl;
  Duration? openedStart;
  final List<Duration> seekHistory = [];
  int playPauseCount = 0;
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

  void push({
    Duration? position,
    Duration? duration,
    Duration? buffer,
    bool? buffering,
    bool? playing,
  }) {
    if (duration != null) _durationCtrl.add(duration);
    if (position != null) _positionCtrl.add(position);
    if (buffer != null) _bufferCtrl.add(buffer);
    if (buffering != null) _bufferingCtrl.add(buffering);
    if (playing != null) {
      _playing = playing;
      _playingCtrl.add(playing);
    }
  }

  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    openedUrl = url;
    openedStart = start;
    _playing = play;
    _playingCtrl.add(play);
  }

  @override
  Future<void> seek(Duration position) async {
    seekHistory.add(position);
    _positionCtrl.add(position);
  }

  @override
  Future<void> playOrPause() async {
    playPauseCount++;
    _playing = !_playing;
    _playingCtrl.add(_playing);
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {}

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}

  @override
  Future<void> stop() async {
    _playing = false;
  }

  @override
  Future<void> dispose() async {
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
  Widget buildVideo({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: Colors.black);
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

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  test(
    'Live online Cloudflare-hosted video serves HTTP 206 byte ranges for start & mid-file seek without full download',
    () async {
      // Bypass Flutter test HTTP blocker so Dio hits the real online video.
      await HttpOverrides.runWithHttpOverrides(() async {
        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 15),
          ),
        );

        // 1. Initial 64 KB range (header + moov faststart check)
        final headChunk = await dio.get<List<int>>(
          _liveVideoUrl,
          options: Options(
            responseType: ResponseType.bytes,
            headers: const {'Range': 'bytes=0-65535'},
          ),
        );
        expect(headChunk.statusCode, 206);
        expect(headChunk.data?.length, 65536);

        final headerAscii = ascii.decode(
          headChunk.data!.take(256).toList(),
          allowInvalid: true,
        );
        expect(headerAscii, contains('ftyp'));
        expect(headerAscii, contains('mdat'));

        // 2. Jump-seek directly to ~45% offset (~2.0 MB) and fetch only 64 KB
        final seekChunk = await dio.get<List<int>>(
          _liveVideoUrl,
          options: Options(
            responseType: ResponseType.bytes,
            headers: const {'Range': 'bytes=2000000-2065535'},
          ),
        );
        expect(seekChunk.statusCode, 206);
        expect(seekChunk.data?.length, 65536);
        expect(
          seekChunk.headers.value('content-range'),
          startsWith('bytes 2000000-2065535/'),
        );
      }, _RealHttpOverrides());
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'PlayerScreen (TV) streams online video URL, toggles Play/Pause, scrubs via D-pad, and saves resume position',
    (tester) async {
      final engine = _LiveTestPlaybackEngine();
      final savedPositions = <int>[];

      final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
      dio.httpClientAdapter = _StubAdapter((options) async {
        if (options.path == '/items/sintel/play') {
          return ResponseBody.fromString(
            jsonEncode({
              'item_id': 'sintel',
              'url': _liveVideoUrl,
              'expires_at': '2026-12-18T18:00:00Z',
              'ttl_s': 21600,
              'position_s': 0,
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        if (options.path == '/items/sintel/progress') {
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

      const sintel = MediaItem(
        id: 'sintel',
        kind: ItemKind.movie,
        title: 'Sintel Trailer',
        status: ItemStatus.ready,
        createdAt: '2026-12-18',
        durationS: 52,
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
            home: const PlayerScreen(item: sintel),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(engine.openedUrl, _liveVideoUrl);
      expect(engine.openedStart, isNull);

      engine.push(
        duration: const Duration(seconds: 52),
        position: const Duration(seconds: 5),
        buffer: const Duration(seconds: 22),
        buffering: false,
        playing: true,
      );
      await tester.pump();

      expect(find.text('Sintel Trailer'), findsOneWidget);
      expect(find.byIcon(LucideIcons.pause), findsOneWidget);
      // Buffer badge is hidden when buffered ahead >= 10s
      expect(find.text('Buffer +17s'), findsNothing);

      // Pause via media Play/Pause key -> overlay button updates to Play & saves progress
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(engine.isPlaying, isFalse);
      expect(find.byIcon(LucideIcons.play), findsOneWidget);
      expect(savedPositions, contains(5));

      // Resume via media Play/Pause key -> overlay button updates back to Pause
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pump();
      expect(engine.isPlaying, isTrue);
      expect(find.byIcon(LucideIcons.pause), findsOneWidget);

      // Hide overlay with Back/Escape, then hold-scrub forward and release
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const Key('player_play')), findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      // 52s trailer uses gentle 5s scrub steps (5s + 5s = 10s).
      expect(engine.seekHistory.last, const Duration(seconds: 10));

      // Exit player and verify progress saved
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      expect(savedPositions, contains(10));
    },
  );
}
