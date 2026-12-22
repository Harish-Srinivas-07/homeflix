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
import 'package:media_kit/media_kit.dart';

MediaItem _episode(int n, {int? durationS = 600}) => MediaItem(
      id: 'e$n',
      kind: ItemKind.episode,
      title: 'Episode $n',
      seriesTitle: 'Show',
      season: 1,
      episode: n,
      durationS: durationS,
      status: ItemStatus.ready,
      createdAt: '2026-12-18',
    );

final _show = [_episode(1), _episode(2)];

class _Engine implements PlaybackEngine, PlaybackTuning {
  final pos = StreamController<Duration>.broadcast();
  final dur = StreamController<Duration>.broadcast();
  final playingCtrl = StreamController<bool>.broadcast();
  final completed = StreamController<bool>.broadcast();
  final opens = <({String url, Duration? start})>[];
  final seeks = <Duration>[];
  final rates = <double>[];
  final delays = <Duration>[];
  List<Chapter> chapters = const [];
  bool _playing = false;
  int toggles = 0;

  @override
  bool prefersWorkerStream = true;
  @override
  Stream<Duration> get positionStream => pos.stream;
  @override
  Stream<Duration> get durationStream => dur.stream;
  @override
  Stream<Duration> get bufferStream => const Stream.empty();
  @override
  Stream<bool> get bufferingStream => const Stream.empty();
  @override
  Stream<bool> get playingStream => playingCtrl.stream;
  @override
  Stream<Tracks> get tracksStream => const Stream.empty();
  @override
  Stream<Track> get trackStream => const Stream.empty();
  @override
  Stream<String> get errorStream => const Stream.empty();
  @override
  Stream<bool> get completedStream => completed.stream;
  @override
  bool get isPlaying => _playing;
  @override
  final subtitleScale = ValueNotifier<double>(1);
  @override
  Future<void> setRate(double rate) async => rates.add(rate);
  @override
  Future<void> setSubtitleDelay(Duration d) async => delays.add(d);
  @override
  Future<List<Chapter>> readChapters() async => chapters;
  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    opens.add((url: url, start: start));
    pos.add(Duration.zero);
    dur.add(Duration.zero);
    playingCtrl.add(_playing = play);
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    pos.add(position);
  }

  @override
  Future<void> playOrPause() async {
    toggles++;
    playingCtrl.add(_playing = !_playing);
  }

  @override
  Future<void> setAudioTrack(AudioTrack t) async {}
  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: Colors.black);
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.intro, this.positions);

  final Map<String, int>? intro;
  final Map<String, int> positions;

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
      final id = RegExp(r'e\d').firstMatch(o.path)!.group(0)!;
      body = {
        'item_id': id,
        'url': 'https://mock-worker.local/stream?key=$id',
        'position_s': positions[id] ?? 0,
        'intro': ?intro,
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
  final values = <String, String>{};

  @override
  Future<String?> readSetting(String name) async => values[name];
  @override
  Future<void> saveSetting(String name, String value) async =>
      values[name] = value;
  @override
  Future<bool?> readPreferWorkerStream() async => null;
}

const _previewChannel = MethodChannel('com.harish.homeflix/preview');
const _playerChannel = MethodChannel('com.harish.homeflix/player');

// A 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

/// A few short frames: enough for requests, focus moves and animations.
Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<_Engine> _start(
  WidgetTester tester, {
  bool isTv = true,
  _Storage? storage,
  Map<String, int>? intro,
  Map<String, int> positions = const {},
  List<Chapter> chapters = const [],
  int at = 100,
}) async {
  final engine = _Engine()..chapters = chapters;
  tester.view.physicalSize = isTv ? const Size(960, 540) : const Size(844, 390);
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
        secureStorageProvider.overrideWithValue(storage ?? _Storage()),
        adminApiClientProvider.overrideWithValue(null),
        tvApiClientProvider.overrideWithValue(
          HomeflixApiClient(
            baseUrl: 'https://mock-worker.local',
            dio: Dio(BaseOptions(baseUrl: 'https://mock-worker.local'))
              ..httpClientAdapter = _Adapter(intro, positions),
            deviceToken: 'tv-token',
          ),
        ),
        playbackEngineFactoryProvider.overrideWithValue(() => engine),
      ],
      child: MaterialApp(
        theme: HomeflixTheme.dark(isTv: isTv),
        builder: isTv ? Dpad.wrap() : null,
        home: PlayerScreen(item: _show.first, seriesEpisodes: _show),
      ),
    ),
  );
  await _pump(tester);
  await _play(tester, engine, at);
  return engine;
}

Future<void> _play(WidgetTester tester, _Engine engine, int at) async {
  engine.dur.add(const Duration(seconds: 600));
  engine.pos.add(Duration(seconds: at));
  await _pump(tester);
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _pump(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
}

/// Lets the 5 s auto-hide run.
Future<void> _hideOverlay(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await _pump(tester);
}

void main() {
  testWidgets('completion plays the next episode once', (tester) async {
    final engine = await _start(tester);
    engine.completed
      ..add(true)
      ..add(true);
    await _pump(tester);
    expect(engine.opens.map((o) => o.url).toList(), hasLength(2));
    expect(engine.opens.last.url, endsWith('key=e2'));
    await _close(tester);
  });

  testWidgets('the card counts down, and Cancel stops autoplay',
      (tester) async {
    final engine = await _start(tester, at: 585);
    expect(find.text('Next episode in 15'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player_play_next');
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.select);
    expect(find.byKey(const Key('up_next_card')), findsNothing);
    engine.completed.add(true);
    await _pump(tester);
    expect(engine.opens, hasLength(1));
    await _close(tester);
  });

  testWidgets('Play now works by OK, and seeking back hides the card',
      (tester) async {
    final engine = await _start(tester, at: 585);
    await _play(tester, engine, 300);
    expect(find.byKey(const Key('up_next_card')), findsNothing);
    await _play(tester, engine, 590);
    await _key(tester, LogicalKeyboardKey.select);
    expect(engine.opens.last.url, endsWith('key=e2'));
    expect(engine.toggles, 0);
    await _close(tester);
  });

  testWidgets('a finished next episode starts from the beginning',
      (tester) async {
    final engine = await _start(tester, positions: {'e2': 570});
    engine.completed.add(true);
    await _pump(tester);
    expect(engine.opens.last.url, endsWith('key=e2'));
    expect(engine.opens.last.start, isNull);
    await _close(tester);
  });

  testWidgets('TV: OK skips the session intro with the overlay hidden',
      (tester) async {
    final engine = await _start(
      tester,
      intro: {'start_s': 90, 'end_s': 150},
    );
    await _hideOverlay(tester);
    expect(find.byKey(const Key('skip_intro')), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.select);
    expect(engine.seeks, [const Duration(seconds: 150)]);
    expect(engine.toggles, 0);
    expect(find.byKey(const Key('skip_intro')), findsNothing);
    await _close(tester);
  });

  testWidgets('skip intro comes from a chapter', (tester) async {
    final engine = await _start(
      tester,
      isTv: false,
      chapters: [
        (title: 'Opening', start: const Duration(seconds: 80)),
        (title: 'Part A', start: const Duration(seconds: 170)),
      ],
    );
    await tester.tap(find.byKey(const Key('skip_intro')));
    await _pump(tester);
    expect(engine.seeks, [const Duration(seconds: 170)]);
    await _close(tester);
  });

  testWidgets('TV: the settings panel changes and keeps playback settings',
      (tester) async {
    final storage = _Storage();
    final engine = await _start(tester, storage: storage);
    for (final k in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.select,
    ]) {
      await _key(tester, k);
    }
    expect(find.byKey(const Key('settings_panel')), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'setting_rate_1.0');

    Future<void> moveTo(String key) async {
      for (var i = 0; i < 20; i++) {
        if (FocusManager.instance.primaryFocus?.debugLabel == 'setting_$key') {
          break;
        }
        await _key(tester, LogicalKeyboardKey.arrowDown);
      }
      await _key(tester, LogicalKeyboardKey.select);
    }

    await moveTo('rate_1.5');
    await moveTo('size_1.3');
    await moveTo('delay_plus');
    expect(engine.rates.last, 1.5);
    expect(engine.subtitleScale.value, 1.3);
    expect(engine.delays.last, const Duration(milliseconds: 500));
    expect(find.text('Subtitle timing: +0.5 s later'), findsOneWidget);
    await moveTo('autoplay');
    expect(storage.values, {
      'player_rate': '1.5',
      'player_subtitle_scale': '1.3',
      'player_autoplay': 'false',
    });

    await _key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('settings_panel')), findsNothing);

    // Another video: timing starts again, speed stays.
    await tester.tap(find.byKey(const Key('player_next')));
    await _pump(tester);
    expect(engine.opens, hasLength(2));
    expect(engine.delays.last, Duration.zero);
    expect(engine.rates.last, 1.5);
    await _close(tester);
  });

  group('seek preview', () {
    Future<void> drag(WidgetTester tester) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PlayerProgressBar)),
      );
      await gesture.moveBy(const Offset(40, 0));
      await gesture.moveBy(const Offset(40, 0));
      await _pump(tester);
    }

    void mock(Future<Object?> Function(MethodCall) handler) {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_previewChannel, handler);
      addTearDown(
        () => messenger.setMockMethodCallHandler(_previewChannel, null),
      );
    }

    testWidgets('shows a picture while dragging', (tester) async {
      final calls = <String>[];
      mock((call) async {
        calls.add(call.method);
        return call.method == 'frame' ? _png : null;
      });
      await _start(tester, isTv: false);
      await drag(tester);
      expect(find.byKey(const Key('seek_preview_image')), findsOneWidget);
      expect(calls.first, 'open');
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('a failure is harmless', (tester) async {
      mock((call) async => throw PlatformException(code: 'no'));
      await _start(tester, isTv: false);
      await drag(tester);
      expect(find.byKey(const Key('seek_preview_image')), findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  });

  testWidgets('phone: picture-in-picture shows the video alone',
      (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final wanted = <Object?>[];
    messenger.setMockMethodCallHandler(_playerChannel, (call) async {
      if (call.method == 'setPipWanted') wanted.add(call.arguments);
      return call.method == 'pipSupported' ? true : null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(_playerChannel, null),
    );
    await _start(tester, isTv: false);
    expect(wanted, [true]);
    expect(find.byKey(const Key('player_pip')), findsOneWidget);

    Future<void> pip(bool on) async {
      await messenger.handlePlatformMessage(
        _playerChannel.name,
        _playerChannel.codec.encodeMethodCall(MethodCall('onPipChanged', on)),
        (_) {},
      );
      await _pump(tester);
    }

    await pip(true);
    expect(find.byType(PlayerProgressBar), findsNothing);
    expect(find.byKey(const Key('player_play')), findsNothing);
    await pip(false);
    expect(find.byType(PlayerProgressBar), findsOneWidget);
    await _close(tester);
    expect(wanted, [true, false]);
  });
}
