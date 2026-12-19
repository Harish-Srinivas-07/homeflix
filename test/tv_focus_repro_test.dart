import 'dart:async';
import 'dart:convert';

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
import 'package:homeflix/tv/tv_widgets.dart';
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

class _FakeTvCreds extends TvCredentialsNotifier {
  @override
  Future<TvCredentials> build() async => const TvCredentials(
        workerUrl: 'https://mock-worker.local',
        deviceToken: 'tv-token',
        deviceId: 'dev-tv',
      );
}

class _FakeEngine implements PlaybackEngine {
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _buf = StreamController<Duration>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _tracks = StreamController<Tracks>.broadcast();
  final _track = StreamController<Track>.broadcast();
  final _error = StreamController<String>.broadcast();
  AudioTrack? pickedAudio;
  SubtitleTrack? pickedSub;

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
  bool get isPlaying => true;
  @override
  bool get prefersWorkerStream => false;

  void emitTracks(Tracks t, Track sel) {
    _tracks.add(t);
    _track.add(sel);
  }

  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    _playing.add(play);
    _dur.add(const Duration(seconds: 600));
    _pos.add(const Duration(seconds: 10));
    _buf.add(const Duration(seconds: 60));
    _buffering.add(false);
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    pickedAudio = track;
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    pickedSub = track;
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

void main() {
  testWidgets('TvExitGuard navigates Cancel <-> Quit and confirms Cancel', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: HomeflixTheme.dark(isTv: true),
        builder: Dpad.wrap(),
        home: TvExitGuard(
          child: Scaffold(
            body: Center(
              child: TvActionButton(
                label: 'Play',
                autofocus: true,
                onSelect: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Quit HomeFlix?'), findsOneWidget);

    // Simulate a trailing Android TV popRoute immediately after opening:
    // dialog must stay open instead of flashing and disappearing.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Quit HomeFlix?'), findsOneWidget);

    final cancelFocus = FocusManager.instance.primaryFocus;
    expect(cancelFocus?.debugLabel, 'tv_dialog_secondary');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_dialog_primary');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_dialog_secondary');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Quit HomeFlix?'), findsNothing);
  });

  testWidgets('TvDialogButtonPair and TvDialogSingleButton handle TV remote keys', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        theme: HomeflixTheme.dark(isTv: true),
        builder: Dpad.wrap(),
        home: Scaffold(
          body: Builder(builder: (c) {
            ctx = c;
            return const SizedBox.shrink();
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();

    bool? choice;
    unawaited(
      showDialog<bool>(
        context: ctx,
        builder: (dctx) => AlertDialog(
          title: const Text('Update available (v1.0.7)'),
          actions: [
            TvDialogButtonPair(
              secondaryLabel: 'Later',
              primaryLabel: 'Update now',
              primaryBrandAccent: true,
              focusPrimaryFirst: true,
              onSecondary: () => Navigator.of(dctx).pop(false),
              onPrimary: () => Navigator.of(dctx).pop(true),
            ),
          ],
        ),
      ).then((v) => choice = v),
    );
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_dialog_primary');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_dialog_secondary');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(choice, isFalse);

    var cancelled = false;
    unawaited(
      showDialog<void>(
        context: ctx,
        builder: (dctx) => AlertDialog(
          title: const Text('Updating Homeflix'),
          actions: [
            TvDialogSingleButton(
              label: 'Cancel',
              onSelect: () {
                cancelled = true;
                Navigator.of(dctx).pop();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_dialog_single');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
  });

  testWidgets('TrackSidePanel navigates tabs and rows with TV remote and restores focus on Back', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final engine = _FakeEngine();
    final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
    dio.httpClientAdapter = _StubAdapter((options) async {
      return ResponseBody.fromString(
        jsonEncode({
          'url': 'https://mock-r2.local/m1.mkv',
          'position_s': 0,
          'expires_in_s': 3600,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    });
    final api = HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      deviceToken: 'tv-token',
      dio: dio,
    );
    const movie = MediaItem(
      id: 'm1',
      kind: ItemKind.movie,
      title: 'Test Movie',
      status: ItemStatus.ready,
      createdAt: '2026-12-18',
      durationS: 600,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceFormFactorProvider.overrideWithValue(
            const AsyncData(
              DeviceFormFactor(isTv: true, deviceName: 'TV', hasLeanbackFeature: true),
            ),
          ),
          tvCredentialsProvider.overrideWith(_FakeTvCreds.new),
          tvApiClientProvider.overrideWithValue(api),
          playbackEngineFactoryProvider.overrideWithValue(() => engine),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(isTv: true),
          builder: Dpad.wrap(),
          home: const PlayerScreen(item: movie),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final en = AudioTrack('en', 'English', 'eng');
    final ta = AudioTrack('ta', 'Tamil', 'tam');
    final subEn = SubtitleTrack('s1', 'English', 'eng');
    engine.emitTracks(
      Tracks(
        audio: [AudioTrack.auto(), en, ta],
        subtitle: [SubtitleTrack.no(), subEn],
      ),
      Track(audio: en, subtitle: SubtitleTrack.no()),
    );
    await tester.pump();

    final audioBtn = find.byKey(const Key('player_audio_subs'));
    final audioFocus = tester
        .widgetList<Focus>(find.descendant(of: audioBtn, matching: find.byType(Focus)))
        .map((w) => w.focusNode)
        .whereType<FocusNode>()
        .first;
    audioFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('track_panel')), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'panel_tab_audio');

    // Down enters audio track list (lands on selected track index 1 = English)
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'track_row_1');

    // Down moves to Tamil and select picks Tamil
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'track_row_2');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(engine.pickedAudio, ta);

    // Right switches to Subtitles tab; Down enters subtitle rows
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'panel_tab_subtitles');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'track_row_0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(engine.pickedSub, subEn);

    // Up back to Subtitles tab, then Back closes panel and restores player_play
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'panel_tab_subtitles');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('track_panel')), findsNothing);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player_play');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
  });
}
