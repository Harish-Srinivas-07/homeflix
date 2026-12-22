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
import 'package:homeflix/player/player_controller.dart';
import 'package:homeflix/player/player_screen.dart';
import 'package:media_kit/media_kit.dart';

const _directUrl = 'https://acc.r2.cloudflarestorage.com/media/m1.mp4';
const _workerUrl = 'https://mock-worker.local/stream?key=m1.mp4&exp=1&sig=a';

const _movie = MediaItem(
  id: 'm1',
  kind: ItemKind.movie,
  title: 'A Movie With Quite A Long Title For A Narrow Header Row',
  status: ItemStatus.ready,
  createdAt: '2026-12-18',
);

class _Engine implements PlaybackEngine {
  final pos = StreamController<Duration>.broadcast();
  final dur = StreamController<Duration>.broadcast();
  final buf = StreamController<Duration>.broadcast();
  final bufferingCtrl = StreamController<bool>.broadcast();
  final playingCtrl = StreamController<bool>.broadcast();
  final tracksCtrl = StreamController<Tracks>.broadcast();
  final trackCtrl = StreamController<Track>.broadcast();
  final err = StreamController<String>.broadcast();
  final opens = <({String url, Duration? start, bool play})>[];
  final audioCalls = <String>[];
  final subtitleCalls = <String>[];
  bool _playing = false;

  @override
  bool prefersWorkerStream = true;
  @override
  Stream<Duration> get positionStream => pos.stream;
  @override
  Stream<Duration> get durationStream => dur.stream;
  @override
  Stream<Duration> get bufferStream => buf.stream;
  @override
  Stream<bool> get bufferingStream => bufferingCtrl.stream;
  @override
  Stream<bool> get playingStream => playingCtrl.stream;
  @override
  Stream<Tracks> get tracksStream => tracksCtrl.stream;
  @override
  Stream<Track> get trackStream => trackCtrl.stream;
  @override
  Stream<String> get errorStream => err.stream;
  @override
  bool get isPlaying => _playing;

  /// Mirrors media_kit: opening resets the timeline to zero first.
  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    opens.add((url: url, start: start, play: play));
    pos.add(Duration.zero);
    dur.add(Duration.zero);
    _playing = play;
    playingCtrl.add(play);
  }

  @override
  Future<void> seek(Duration position) async => pos.add(position);
  @override
  Future<void> playOrPause() async => playingCtrl.add(_playing = !_playing);
  @override
  Future<void> setAudioTrack(AudioTrack t) async => audioCalls.add(t.id);
  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) async =>
      subtitleCalls.add(t.id);
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: Colors.black);
}

class _Adapter implements HttpClientAdapter {
  _Adapter({this.hasR2Keys = true});

  final bool hasR2Keys;
  final modes = <String?>[];
  Completer<void>? gate;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Object body = {'saved': true};
    if (o.path.endsWith('/play')) {
      final mode = o.queryParameters['mode'] as String?;
      modes.add(mode);
      final wait = gate;
      if (wait != null) await wait.future;
      body = {
        'item_id': 'm1',
        'url': mode == 'stream' || !hasR2Keys ? _workerUrl : _directUrl,
        'position_s': 45,
      };
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

class _Storage extends SecureStorageService {
  _Storage([this.value]);
  bool? value;

  @override
  Future<bool?> readPreferWorkerStream() async => value;
  @override
  Future<void> savePreferWorkerStream(bool v) async => value = v;
}

HomeflixApiClient _client(_Adapter adapter) => HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      dio: Dio(BaseOptions(baseUrl: 'https://mock-worker.local'))
        ..httpClientAdapter = adapter,
      deviceToken: 'tv-token',
    );

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

/// Waits for [done] instead of a fixed delay, so a busy machine can't fail it.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('PlayerController.switchStream', () {
    late _Engine engine;
    late _Adapter adapter;
    late PlayerController c;

    Future<void> start({bool hasR2Keys = true, int? startS}) async {
      engine = _Engine();
      adapter = _Adapter(hasR2Keys: hasR2Keys);
      c = PlayerController(engine: engine, api: _client(adapter), item: _movie)
        ..start(startS: startS);
      addTearDown(c.dispose);
      await _until(() => engine.opens.isNotEmpty);
      await _settle();
    }

    test('goes Worker -> R2 -> Worker at the same position', () async {
      await start();
      expect(engine.opens.single.url, _workerUrl);
      engine.dur.add(const Duration(seconds: 600));
      engine.pos.add(const Duration(seconds: 200));
      await _settle();

      expect(await c.switchStream(worker: false), isTrue);
      await _settle();
      expect(engine.opens.last.url, _directUrl);
      expect(engine.opens.last.start, const Duration(seconds: 200));
      // The bar does not jump to zero while the new source loads.
      expect(c.position, const Duration(seconds: 200));
      expect(c.duration, const Duration(seconds: 600));

      engine.pos.add(const Duration(seconds: 210));
      await _settle();
      expect(await c.switchStream(worker: true), isTrue);
      expect(engine.opens.last.url, _workerUrl);
      expect(engine.opens.last.start, const Duration(seconds: 210));
      expect(adapter.modes, ['stream', null, 'stream']);
    });

    test('stays paused when switched while paused', () async {
      await start();
      engine.pos.add(const Duration(seconds: 200));
      await _settle();
      await c.togglePlay();
      await c.switchStream(worker: false);
      expect(engine.opens.last.play, isFalse);
    });

    test('before playback begins keeps the requested start point', () async {
      await start(startS: 90);
      await c.switchStream(worker: false);
      expect(engine.opens.last.start, const Duration(seconds: 90));
      expect(engine.opens.last.play, isTrue);
    });

    test('re-applies picked audio and subtitle once tracks load', () async {
      await start();
      engine.pos.add(const Duration(seconds: 200));
      await _settle();
      const audio = AudioTrack('2', null, 'tam');
      const sub = SubtitleTrack('3', null, 'eng');
      c
        ..pickTrack(audio)
        ..pickTrack(sub);
      engine.audioCalls.clear();
      engine.subtitleCalls.clear();

      await c.switchStream(worker: false);
      engine.tracksCtrl.add(const Tracks());
      await _settle();
      expect(engine.audioCalls, isEmpty);
      final loaded = Tracks(
        audio: [AudioTrack.auto(), AudioTrack.no(), audio],
        subtitle: [SubtitleTrack.auto(), SubtitleTrack.no(), sub],
      );
      engine.tracksCtrl
        ..add(loaded)
        ..add(loaded);
      await _settle();
      expect(engine.audioCalls, ['2']);
      expect(engine.subtitleCalls, ['3']);
    });

    test('reports R2 as unavailable when the Worker has no keys', () async {
      await start(hasR2Keys: false);
      expect(await c.switchStream(worker: false), isFalse);
      expect(c.directUnavailable, isTrue);
      expect(c.usesWorkerStream, isTrue);
      expect(c.error, isNull);
    });

    test('ignores presses during a switch and drops a stale open', () async {
      engine = _Engine();
      adapter = _Adapter()..gate = Completer<void>();
      c = PlayerController(engine: engine, api: _client(adapter), item: _movie)
        ..start();
      addTearDown(c.dispose);
      await _settle();
      final first = c.switchStream(worker: false);
      expect(await c.switchStream(worker: true), isFalse);
      adapter.gate!.complete();
      expect(await first, isTrue);
      await _settle();
      expect(engine.opens.map((o) => o.url), [_directUrl]);
    });
  });

  group('player header toggle', () {
    Future<_Engine> pumpPlayer(
      WidgetTester tester, {
      required bool isTv,
      required Size size,
      required _Storage storage,
      bool hasR2Keys = true,
    }) async {
      final engine = _Engine();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceFormFactorProvider.overrideWithValue(
              AsyncData(
                DeviceFormFactor(
                  isTv: isTv,
                  deviceName: 'Test',
                  hasLeanbackFeature: isTv,
                ),
              ),
            ),
            secureStorageProvider.overrideWithValue(storage),
            tvApiClientProvider.overrideWithValue(
              _client(_Adapter(hasR2Keys: hasR2Keys)),
            ),
            playbackEngineFactoryProvider.overrideWithValue(() => engine),
          ],
          child: MaterialApp(
            theme: HomeflixTheme.dark(isTv: isTv),
            builder: isTv ? Dpad.wrap() : null,
            // Like the app shells: load the preference, then open the player.
            home: Consumer(
              builder: (_, ref, _) =>
                  ref.watch(preferWorkerStreamProvider).isLoading
                      ? const SizedBox.shrink()
                      : const PlayerScreen(item: _movie),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      engine.dur.add(const Duration(seconds: 600));
      engine.pos.add(const Duration(seconds: 100));
      engine.bufferingCtrl.add(false);
      await tester.pump();
      await tester.pump();
      return engine;
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    }

    testWidgets('phone: tapping a side switches and is remembered',
        (tester) async {
      final storage = _Storage();
      final engine = await pumpPlayer(
        tester,
        isTv: false,
        size: const Size(640, 360),
        storage: storage,
      );
      expect(find.text('R2 Direct'), findsOneWidget);
      expect(find.text('8× Workers'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('stream_r2'))).height,
        greaterThanOrEqualTo(44),
      );

      // The active side is a no-op, so it never re-buffers for nothing.
      await tester.tap(find.byKey(const Key('stream_worker')));
      await tester.pump(const Duration(milliseconds: 20));
      expect(engine.opens.length, 1);

      await tester.tap(find.byKey(const Key('stream_r2')));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(engine.opens.last.url, _directUrl);
      expect(engine.opens.last.start, const Duration(seconds: 100));
      expect(storage.value, isFalse);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('TV: D-pad Up reaches it, OK flips it, Down returns',
        (tester) async {
      final storage = _Storage();
      final engine = await pumpPlayer(
        tester,
        isTv: true,
        size: const Size(960, 540),
        storage: storage,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(engine.opens.last.url, _directUrl);
      expect(storage.value, isFalse);

      // Focus stays on the toggle, so OK flips straight back.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(engine.opens.last.url, _workerUrl);
      expect(storage.value, isTrue);

      final opens = engine.opens.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 200));
      final wasPlaying = engine.isPlaying;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 20));
      expect(engine.opens.length, opens);
      expect(engine.isPlaying, !wasPlaying);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('starts with the saved source', (tester) async {
      final engine = await pumpPlayer(
        tester,
        isTv: false,
        size: const Size(844, 390),
        storage: _Storage(false),
      );
      expect(engine.opens.single.url, _directUrl);
      await close(tester);
    });

    testWidgets('missing R2 keys: explains it and does not save R2',
        (tester) async {
      final storage = _Storage();
      await pumpPlayer(
        tester,
        isTv: false,
        size: const Size(844, 390),
        storage: storage,
        hasR2Keys: false,
      );
      await tester.tap(find.byKey(const Key('stream_r2')));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.textContaining('R2 keys not set'), findsOneWidget);
      expect(storage.value, isNull);
      await close(tester);
    });
  });
}
