import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/device.dart';
import 'package:homeflix/core/player_config.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/core/updater.dart';
import 'package:homeflix/player/player_screen.dart';
import 'package:homeflix/tv/tv_details_screen.dart';
import 'package:homeflix/tv/tv_home_screen.dart';
import 'package:homeflix/tv/tv_pairing_screen.dart';
import 'package:homeflix/tv/tv_shell.dart';
import 'package:media_kit/media_kit.dart';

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

ResponseBody _jsonBody(Map<String, dynamic> body, [int statusCode = 200]) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

class _FakeTvCreds extends TvCredentialsNotifier {
  _FakeTvCreds(this.paired);

  final bool paired;

  @override
  Future<TvCredentials> build() async => TvCredentials(
        workerUrl: 'https://mock-worker.local',
        deviceToken: paired ? 'tv-token-1' : null,
        deviceId: paired ? 'dev-tv-1' : null,
      );
}

class _FakePlaybackEngine implements PlaybackEngine {
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _buf = StreamController<Duration>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _tracks = StreamController<Tracks>.broadcast();
  final _track = StreamController<Track>.broadcast();
  final _error = StreamController<String>.broadcast();

  final List<Duration> seekCalls = [];
  int playOrPauseCalls = 0;
  AudioTrack? lastAudioTrack;
  SubtitleTrack? lastSubtitleTrack;
  Track _selected = const Track();
  bool _isPlaying = true;

  @override
  Stream<Duration> get positionStream => _pos.stream;
  @override
  Stream<Duration> get durationStream => _dur.stream;
  @override
  Stream<Duration> get bufferStream => _buf.stream;
  @override
  Stream<bool> get bufferingStream => _buffering.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<Tracks> get tracksStream => _tracks.stream;
  @override
  Stream<Track> get trackStream => _track.stream;
  @override
  Stream<String> get errorStream => _error.stream;
  @override
  bool get isPlaying => _isPlaying;
  @override
  bool get prefersWorkerStream => false;

  void emit({
    Duration? position,
    Duration? duration,
    Duration? buffer,
    bool? buffering,
    bool? playing,
    Tracks? tracks,
    Track? selected,
  }) {
    if (duration != null) _dur.add(duration);
    if (position != null) _pos.add(position);
    if (buffer != null) _buf.add(buffer);
    if (buffering != null) _buffering.add(buffering);
    if (playing != null) {
      _isPlaying = playing;
      _playing.add(playing);
    }
    if (tracks != null) _tracks.add(tracks);
    if (selected != null) {
      _selected = selected;
      _track.add(selected);
    }
  }

  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    _isPlaying = play;
    _playing.add(play);
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls.add(position);
    _pos.add(position);
  }

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
    _isPlaying = !_isPlaying;
    _playing.add(_isPlaying);
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    lastAudioTrack = track;
    _selected = Track(
      video: _selected.video,
      audio: track,
      subtitle: _selected.subtitle,
    );
    _track.add(_selected);
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    lastSubtitleTrack = track;
    _selected = Track(
      video: _selected.video,
      audio: _selected.audio,
      subtitle: track,
    );
    _track.add(_selected);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _pos.close();
    await _dur.close();
    await _buf.close();
    await _buffering.close();
    await _playing.close();
    await _tracks.close();
    await _track.close();
    await _error.close();
  }

  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: Colors.black);
}

HomeflixApiClient _buildTvMockClient(List<Map<String, dynamic>> savedProgress) {
  final movie = {
    'id': 'm1',
    'kind': 'movie',
    'title': 'Interstellar',
    'year': 2014,
    'overview': 'Explorers travel through a wormhole.',
    'genres': ['Sci-Fi'],
    'duration_s': 10140,
    'position_s': 0,
    'status': 'ready',
    'created_at': '2026-12-18',
  };
  final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
  dio.httpClientAdapter = _StubAdapter((options) async {
    switch (options.path) {
      case '/pair/start':
        return _jsonBody({
          'code': '123456',
          'poll_id': 'p1',
          'expires_in_s': 600,
        });
      case '/pair/poll':
        return _jsonBody({'status': 'pending'});
      case '/items':
        return _jsonBody({'items': [movie]});
      case '/continue':
        return _jsonBody({'items': []});
      case '/items/m1':
        return _jsonBody({'item': movie, 'episodes': []});
      case '/items/m1/play':
        return _jsonBody({
          'url': 'https://mock-r2.local/m1.mkv',
          'position_s': 0,
          'expires_in_s': 3600,
        });
      case '/items/m1/progress':
        if (options.data is Map<String, dynamic>) {
          savedProgress.add(options.data as Map<String, dynamic>);
        }
        return _jsonBody({'ok': true});
      default:
        return _jsonBody({'error': 'not found'}, 404);
    }
  });
  return HomeflixApiClient(
    baseUrl: 'https://mock-worker.local',
    deviceToken: 'tv-token-1',
    dio: dio,
  );
}

Widget _wrapTv({
  required bool paired,
  required HomeflixApiClient api,
  required _FakePlaybackEngine engine,
}) {
  return ProviderScope(
    key: ValueKey(paired),
    overrides: [
      deviceFormFactorProvider.overrideWith(
        (ref) async => const DeviceFormFactor(
          isTv: true,
          deviceName: 'Android TV',
          hasLeanbackFeature: true,
        ),
      ),
      tvCredentialsProvider.overrideWith(() => _FakeTvCreds(paired)),
      tvApiClientProvider.overrideWithValue(api),
      playbackEngineFactoryProvider.overrideWithValue(() => engine),
    ],
    child: Consumer(
      builder: (_, ref, _) {
        ref.watch(deviceFormFactorProvider);
        return const TvShell();
      },
    ),
  );
}

void main() {
  testWidgets('C1: Unpaired shows TvPairingScreen; paired shows TvHomeScreen and calls Updater(isTv: true)', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final calls = <bool>[];
    Updater.debugCheckObserver = calls.add;
    addTearDown(() => Updater.debugCheckObserver = null);

    await tester.pumpWidget(_wrapTv(
      paired: false,
      api: _buildTvMockClient([]),
      engine: _FakePlaybackEngine(),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(TvPairingScreen), findsOneWidget);
    expect(calls, [true]);

    calls.clear();
    await tester.pumpWidget(_wrapTv(
      paired: true,
      api: _buildTvMockClient([]),
      engine: _FakePlaybackEngine(),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(TvHomeScreen), findsOneWidget);
    expect(calls, [true]);
  });

  testWidgets('C2–C4: D-pad home -> details -> PlayerScreen, controls, hold-Right scrub, side panel, Back order, progress save', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final savedProgress = <Map<String, dynamic>>[];
    final engine = _FakePlaybackEngine();
    final api = _buildTvMockClient(savedProgress);

    await tester.pumpWidget(_wrapTv(paired: true, api: api, engine: engine));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(TvHomeScreen), findsOneWidget);

    // Home -> D-pad down to hero Play, right to More Info, enter -> TvDetailsScreen
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(TvDetailsScreen), findsOneWidget);

    // Details -> Play -> PlayerScreen
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(PlayerScreen), findsOneWidget);

    final enAudio = AudioTrack('en', 'English', 'eng');
    final taAudio = AudioTrack('ta', 'Tamil', 'tam');
    final enSub = SubtitleTrack('s1', 'English', 'eng');
    engine.emit(
      position: const Duration(seconds: 120),
      duration: const Duration(seconds: 3600),
      buffer: const Duration(seconds: 180),
      buffering: false,
      playing: true,
      tracks: Tracks(
        audio: [AudioTrack.auto(), enAudio, taAudio],
        subtitle: [SubtitleTrack.no(), enSub],
      ),
      selected: Track(audio: enAudio, subtitle: SubtitleTrack.no()),
    );
    await tester.pump();
    await tester.pump();

    // Select toggles play
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(engine.playOrPauseCalls, 1);

    // Open Audio & Subtitles side panel via Select on the focused button
    final panelBtn = find.byKey(const Key('player_audio_subs'));
    expect(panelBtn, findsOneWidget);
    final panelFocus = tester
        .widgetList<Focus>(
          find.descendant(of: panelBtn, matching: find.byType(Focus)),
        )
        .map((w) => w.focusNode)
        .whereType<FocusNode>()
        .first;
    panelFocus.requestFocus();
    await tester.pump();
    expect(panelFocus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('track_panel')), findsOneWidget);

    // Pick Tamil audio track -> calls engine and keeps panel open
    await tester.tap(find.text('Tamil'));
    await tester.pump();
    expect(engine.lastAudioTrack, taAudio);
    expect(find.byKey(const Key('track_panel')), findsOneWidget);

    // Back closes panel first (stays on PlayerScreen)
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('track_panel')), findsNothing);
    expect(find.byType(PlayerScreen), findsOneWidget);

    // Back hides overlay first (stays on PlayerScreen)
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(const Key('player_play')), findsNothing);
    expect(find.byType(PlayerScreen), findsOneWidget);

    // Hold Right scrubs while overlay is hidden, commits on key-up
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(engine.seekCalls, isNotEmpty);
    expect(engine.seekCalls.last.inSeconds, greaterThan(120));

    // Wait for overlay to be dismissed or hide overlay, then Back exits and saves progress
    if (find.byKey(const Key('player_play')).evaluate().isNotEmpty) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    expect(find.byType(PlayerScreen), findsNothing);
    expect(savedProgress, isNotEmpty);
    expect(savedProgress.last['position_s'], greaterThan(0));
    // Flush the fire-and-forget Dio timer created by PlayerController.dispose().
    await tester.pump(const Duration(milliseconds: 10));
  });

  test('C5: Updater selects tv-<abi> for TV and never tv-* for phone', () {
    final releaseAssets = <Map<String, dynamic>>[
      {
        'name': 'Homeflix_1.0.6_tv-arm64-v8a.apk',
        'browser_download_url':
            'https://github.com/example/homeflix/releases/download/v1.0.6/Homeflix_1.0.6_tv-arm64-v8a.apk',
      },
      {
        'name': 'Homeflix_1.0.6_tv-armeabi-v7a.apk',
        'browser_download_url':
            'https://github.com/example/homeflix/releases/download/v1.0.6/Homeflix_1.0.6_tv-armeabi-v7a.apk',
      },
      {
        'name': 'Homeflix_1.0.6_arm64-v8a.apk',
        'browser_download_url':
            'https://github.com/example/homeflix/releases/download/v1.0.6/Homeflix_1.0.6_arm64-v8a.apk',
      },
      {
        'name': 'Homeflix_1.0.6_universal.apk',
        'browser_download_url':
            'https://github.com/example/homeflix/releases/download/v1.0.6/Homeflix_1.0.6_universal.apk',
      },
    ];

    expect(
      Updater.selectApkAsset(releaseAssets, ['arm64-v8a'], isTv: true)?['name'],
      'Homeflix_1.0.6_tv-arm64-v8a.apk',
    );
    expect(
      Updater.selectApkAsset(releaseAssets, ['armeabi-v7a'], isTv: true)?['name'],
      'Homeflix_1.0.6_tv-armeabi-v7a.apk',
    );
    expect(
      Updater.selectApkAsset(releaseAssets, ['arm64-v8a'], isTv: false)?['name'],
      'Homeflix_1.0.6_arm64-v8a.apk',
    );
    expect(
      Updater.selectApkAsset(releaseAssets, ['armeabi-v7a'], isTv: false)?['name'],
      'Homeflix_1.0.6_universal.apk',
    );
  });
}
