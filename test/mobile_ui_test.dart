import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/device.dart';
import 'package:homeflix/core/models.dart';
import 'package:homeflix/core/player_config.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/mobile/mobile_details_screen.dart';
import 'package:homeflix/mobile/mobile_search_screen.dart';
import 'package:homeflix/mobile/mobile_watch_screen.dart';
import 'package:homeflix/mobile/mobile_widgets.dart';
import 'package:homeflix/player/player_screen.dart';
import 'package:media_kit/media_kit.dart';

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
  bool prefersWorkerStream = false;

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


class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      handler(options);
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

Map<String, dynamic> _movie(String id, String title, {int position = 0}) => {
      'id': id,
      'kind': 'movie',
      'title': title,
      'year': 2008,
      'genres': ['Animation', 'Comedy'],
      'duration_s': 5960,
      'size_bytes': 2147483648,
      'position_s': position,
      'status': 'ready',
      'created_at': '2026-12-18',
    };

Map<String, dynamic> _episode(int season, int episode) => {
      'id': 's${season}e$episode',
      'kind': 'episode',
      'title': 'Chapter $season-$episode with a fairly long episode title',
      'series_title': 'Cosmos',
      'season': season,
      'episode': episode,
      'overview': 'A long voyage through space and time. ' * 12,
      'genres': ['Documentary'],
      'duration_s': 2640,
      'position_s': season == 2 ? 300 : 0,
      'status': 'ready',
      'created_at': '2026-12-18',
    };

HomeflixApiClient _client({bool Function()? failItems}) {
  final episodes = [_episode(1, 1), _episode(1, 2), _episode(2, 1)];
  final movie = _movie('m1', 'Big Buck Bunny');
  final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
  dio.httpClientAdapter = _Adapter((options) {
    switch (options.path) {
      case '/items':
        if (failItems?.call() ?? false) return _json({'error': 'down'}, 500);
        return _json({
          'items': [movie, ...episodes],
        });
      case '/continue':
        return _json({
          'items': [_movie('m1', 'Big Buck Bunny', position: 1800)],
        });
      case '/items/m1':
        return _json({'item': movie, 'episodes': []});
      case '/items/s2e1':
        return _json({'item': episodes[2], 'episodes': episodes});
      case '/items/m1/play':
        return _json({
          'item_id': 'm1',
          'url': 'https://mock-r2.local/m1.mp4',
          'position_s': 1800,
        });
      default:
        return _json({'ok': true});
    }
  });
  return HomeflixApiClient(
    baseUrl: 'https://mock-worker.local',
    deviceToken: 'token',
    dio: dio,
  );
}

class _Creds extends TvCredentialsNotifier {
  @override
  Future<TvCredentials> build() async => const TvCredentials(
        workerUrl: 'https://mock-worker.local',
        deviceToken: 'token',
        deviceId: 'dev-1',
      );
}

Widget _app(Widget home, HomeflixApiClient api) => ProviderScope(
      overrides: [
        deviceFormFactorProvider.overrideWithValue(
          const AsyncData(
            DeviceFormFactor(
              isTv: false,
              deviceName: 'Phone',
              hasLeanbackFeature: false,
            ),
          ),
        ),
        tvCredentialsProvider.overrideWith(_Creds.new),
        tvApiClientProvider.overrideWithValue(api),
        playbackEngineFactoryProvider
            .overrideWithValue(_FakePlaybackEngine.new),
      ],
      child: MaterialApp(
        theme: HomeflixTheme.dark(),
        home: Scaffold(body: home),
      ),
    );

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

const _ep = MediaItem(
  id: 's2e1',
  kind: ItemKind.episode,
  title: 'Chapter 2-1',
  seriesTitle: 'Cosmos',
  season: 2,
  episode: 1,
  status: ItemStatus.ready,
  createdAt: '',
);

void main() {
  test('NEW badge only for recent, parsable dates', () {
    MediaItem at(String date) => MediaItem(
          id: 'x',
          kind: ItemKind.movie,
          title: 'x',
          status: ItemStatus.ready,
          createdAt: date,
        );
    final now = DateTime(2026, 12, 22);
    expect(isNewItem(at('2026-12-18'), now: now), isTrue);
    expect(isNewItem(at('2026-11-01'), now: now), isFalse);
    expect(isNewItem(at(''), now: now), isFalse);
    expect(isNewItem(at('soon'), now: now), isFalse);
  });

  testWidgets('home shows one card per series', (tester) async {
    _size(tester, const Size(390, 844));
    await tester.pumpWidget(_app(const MobileWatchScreen(), _client()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    // One card in "Recently added" and one in the single genre row.
    expect(find.byType(MobilePosterCard), findsNWidgets(2));
  });

  testWidgets('continue card plays, info opens details', (tester) async {
    // Landscape: the player forces it on a phone.
    _size(tester, const Size(844, 390));
    await tester.pumpWidget(_app(const MobileWatchScreen(), _client()));
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('continue-m1'));
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(tester.element(card), alignment: 0.6);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More info about Big Buck Bunny'));
    await tester.pumpAndSettle();
    expect(find.byType(MobileDetailsScreen), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(of: card, matching: find.byType(AspectRatio)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byType(MobileDetailsScreen), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('season selector filters episodes', (tester) async {
    _size(tester, const Size(390, 1600));
    await tester.pumpWidget(
      _app(const MobileDetailsScreen(initialItem: _ep), _client()),
    );
    await tester.pumpAndSettle();
    final first = find.text('Chapter 1-1 with a fairly long episode title');
    final third = find.text('Chapter 2-1 with a fairly long episode title');
    expect(third, findsOneWidget);
    expect(first, findsNothing);
    await tester.tap(find.text('Season 1'));
    await tester.pumpAndSettle();
    expect(first, findsOneWidget);
    expect(third, findsNothing);
  });

  testWidgets('search error shows Retry and recovers', (tester) async {
    var fail = true;
    await tester.pumpWidget(
      _app(const MobileSearchScreen(), _client(failItems: () => fail)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('All titles'), findsOneWidget);
    expect(find.byType(MobilePosterCard), findsNWidgets(2));
  });

  for (final size in const [Size(360, 640), Size(390, 844), Size(844, 390)]) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets('no overflow at $size, text scale $scale', (tester) async {
        _size(tester, size);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        for (final screen in const <Widget>[
          MobileWatchScreen(),
          MobileDetailsScreen(initialItem: _ep),
          MobileSearchScreen(),
        ]) {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(_app(screen, _client()));
          await tester.pumpAndSettle();
          for (var i = 0; i < 5; i++) {
            await tester.drag(
              find.byType(Scrollable).hitTestable().first,
              const Offset(0, -300),
            );
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull, reason: '$screen');
        }
      });
    }
  }
}
