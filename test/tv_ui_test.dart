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
import 'package:homeflix/tv/tv_details_screen.dart';
import 'package:homeflix/tv/tv_home_screen.dart';
import 'package:homeflix/tv/tv_search_screen.dart';
import 'package:homeflix/tv/tv_widgets.dart';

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
  @override
  bool prefersWorkerStream = false;
  @override
  bool get isPlaying => false;
  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: Colors.black);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isGetter) return const Stream<Never>.empty();
    return Future<void>.value();
  }
}

Map<String, dynamic> _item(
  String id,
  String title, {
  String? series,
  int season = 1,
  int episode = 1,
  int position = 0,
  List<String> genres = const ['Sci-Fi'],
}) =>
    {
      'id': id,
      'kind': series == null ? 'movie' : 'episode',
      'title': title,
      'series_title': ?series,
      if (series != null) 'season': season,
      if (series != null) 'episode': episode,
      'year': 2014,
      'overview': 'A very long overview about $title. ' * 8,
      'genres': genres,
      'duration_s': 6000,
      'position_s': position,
      'status': 'ready',
      'created_at': '2026-12-18',
    };

final _movie = _item('m1', 'Interstellar', position: 600);
final _episodes = [
  _item('e1', 'Pilot', series: 'Cosmos'),
  _item('e2', 'Second', series: 'Cosmos', episode: 2),
  _item('e3', 'Return', series: 'Cosmos', season: 2),
];
final _library = [
  _movie,
  _item('m2', 'Contact'),
  _item('m3', 'Arrival', genres: ['Drama']),
  _item('m4', 'Coherence', genres: ['Drama']),
  ..._episodes,
];

HomeflixApiClient _client(List<String> queries) {
  final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
  dio.httpClientAdapter = _StubAdapter((options) async {
    Map<String, dynamic> body;
    final q = options.queryParameters['q'] as String?;
    switch (options.path) {
      case '/items':
        if (q != null) queries.add(q);
        body = {
          'items': _library
              .where((i) =>
                  q == null ||
                  '${i['series_title'] ?? i['title']}'
                      .toLowerCase()
                      .contains(q.toLowerCase()))
              .toList(),
        };
      case '/continue':
        body = {'items': [_movie]};
      case '/items/e1':
        body = {'item': _episodes.first, 'episodes': _episodes};
      case '/items/m1/play':
        body = {
          'item_id': 'm1',
          'url': 'https://mock-r2.local/m1.mkv',
          'position_s': 600,
        };
      default:
        body = {'ok': true};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  });
  return HomeflixApiClient(
    baseUrl: 'https://mock-worker.local',
    deviceToken: 'tv-token',
    dio: dio,
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<List<String>> _pump(
  WidgetTester tester,
  Size size,
  Widget home,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final queries = <String>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        deviceFormFactorProvider.overrideWithValue(
          const AsyncData(
            DeviceFormFactor(
              isTv: true,
              deviceName: 'TV',
              hasLeanbackFeature: true,
            ),
          ),
        ),
        tvCredentialsProvider.overrideWith(_FakeTvCreds.new),
        tvApiClientProvider.overrideWithValue(_client(queries)),
        playbackEngineFactoryProvider.overrideWithValue(_FakeEngine.new),
      ],
      child: MaterialApp(
        theme: HomeflixTheme.dark(isTv: true),
        builder: Dpad.wrap(),
        home: home,
      ),
    ),
  );
  await _settle(tester);
  return queries;
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, [
  int times = 1,
]) async {
  for (var i = 0; i < times; i++) {
    await tester.sendKeyEvent(key);
    await _settle(tester);
  }
}

FocusNode get _focus => FocusManager.instance.primaryFocus!;

T? _focused<T extends Widget>() =>
    _focus.context!.findAncestorWidgetOfExactType<T>();

String? get _button => _focused<TvActionButton>()?.label;
String? get _card => _focused<TvPosterCard>()?.item.displayTitle;
String? get _searchKey => _focus.debugLabel?.startsWith('search_key_') == true
    ? _focus.debugLabel!.substring('search_key_'.length)
    : null;

void _expectOnScreen(WidgetTester tester, {required Finder viewport}) {
  final area = tester.getRect(viewport);
  final rect = _focus.rect;
  // Includes the 1.06 focus scale.
  final scaled = Rect.fromCenter(
    center: rect.center,
    width: rect.width * 1.06,
    height: rect.height * 1.06,
  );
  expect(scaled.top, greaterThanOrEqualTo(area.top - 0.5));
  expect(scaled.bottom, lessThanOrEqualTo(area.bottom + 0.5));
  expect(scaled.left, greaterThanOrEqualTo(0));
  expect(scaled.right, lessThanOrEqualTo(tester.view.physicalSize.width));
}

void main() {
  const down = LogicalKeyboardKey.arrowDown;
  const up = LogicalKeyboardKey.arrowUp;
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight;
  const ok = LogicalKeyboardKey.select;

  for (final size in const [Size(960, 540), Size(1280, 720)]) {
    group('${size.width.toInt()}x${size.height.toInt()}', () {
      testWidgets('home: one card per series, panel and focus path',
          (tester) async {
        await _pump(tester, size, const TvHomeScreen());
        final panel = find.byKey(const Key('tv_info_panel'));
        Finder inPanel(String text) =>
            find.descendant(of: panel, matching: find.text(text));

        final cosmos = tester
            .widgetList<TvPosterCard>(find.byType(TvPosterCard))
            .where((c) => c.item.displayTitle == 'Cosmos');
        // Once in "Recently added" and once in "Sci-Fi", never per episode.
        expect(cosmos.length, 2);

        expect(_focus.debugLabel, 'tv_tab_home');
        await _press(tester, down);
        expect(_button, 'Resume');
        expect(inPanel('Interstellar'), findsOneWidget);

        await _press(tester, down);
        expect(_card, 'Interstellar');
        final rows = find.byKey(const Key('tv_rows'));
        _expectOnScreen(tester, viewport: rows);

        await _press(tester, down);
        _expectOnScreen(tester, viewport: rows);
        await _press(tester, right, 8);
        _expectOnScreen(tester, viewport: rows);
        final last = _card!;
        expect(inPanel(last), findsOneWidget);
        await _press(tester, right);
        expect(_card, last);

        while (_card != null) {
          await _press(tester, up);
        }
        expect(_button, isNotNull);
        await _press(tester, up);
        expect(_focus.debugLabel, 'tv_tab_home');
        await _press(tester, down);
        expect(_button, isNotNull);

        for (var i = 0; i < 5; i++) {
          await _press(tester, down);
          _expectOnScreen(tester, viewport: rows);
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('home: Select on Continue watching plays', (tester) async {
        await _pump(tester, size, const TvHomeScreen());
        await _press(tester, down, 2);
        await _press(tester, ok);
        expect(find.byType(PlayerScreen), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      });

      testWidgets('details: season selector filters by D-pad', (tester) async {
        await _pump(
          tester,
          size,
          TvDetailsScreen(
            initialItem: MediaItem.fromJson(_episodes.first),
          ),
        );
        expect(find.text('Cosmos'), findsOneWidget);
        expect(find.text('Current episode'), findsOneWidget);
        expect(find.text('Return'), findsNothing);
        await _press(tester, down);
        expect(_button, 'Season 1');
        await _press(tester, right);
        await _press(tester, ok);
        expect(find.text('Return'), findsOneWidget);
        expect(find.text('Second'), findsNothing);
        expect(_button, 'Season 2');
        expect(tester.takeException(), isNull);
      });

      testWidgets('search: keypad types, deletes and keeps focus',
          (tester) async {
        final queries = await _pump(tester, size, const TvSearchScreen());
        expect(_searchKey, 'a');
        expect(find.text('Continue watching'), findsOneWidget);
        expect(find.text('Recently added'), findsOneWidget);
        for (final key in ['a', 'z', '9', 'space', 'keyboard']) {
          final rect = tester.getRect(find.byKey(Key('search_key_$key')));
          expect(rect.bottom, lessThanOrEqualTo(size.height), reason: key);
        }

        await _press(tester, right, 2); // c
        await _press(tester, ok);
        expect(_searchKey, 'c');
        await _press(tester, down, 2); // o
        expect(_searchKey, 'o');
        await _press(tester, ok);
        expect(queries.last, 'co');
        expect(_searchKey, 'o');
        expect(find.text('Results for “co”'), findsOneWidget);

        // Right to the results and back to the same key.
        await _press(tester, right, 4);
        expect(_searchKey, isNull);
        for (var i = 0; i < 8 && _searchKey == null; i++) {
          await _press(tester, left);
        }
        expect(_searchKey, 'r');

        _focus.unfocus();
        final delete = find.byKey(const Key('search_key_delete'));
        await tester.tap(delete);
        await _settle(tester);
        expect(find.text('Results for “c”'), findsOneWidget);
        expect(_searchKey, 'delete');
        await _press(tester, right); // Clear
        await _press(tester, ok);
        expect(_searchKey, 'clear');
        expect(find.text('Continue watching'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('search: hardware keys, no results, genre and Back',
          (tester) async {
        final queries = await _pump(tester, size, const TvSearchScreen());
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, character: 'z');
        await tester.sendKeyEvent(LogicalKeyboardKey.space, character: ' ');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ, character: 'q');
        await _settle(tester);
        expect(queries.last, 'z q');
        expect(find.text('No results for “z q”'), findsOneWidget);
        expect(find.text('Recently added'), findsOneWidget);
        await _press(tester, LogicalKeyboardKey.backspace, 3);
        expect(find.text('Continue watching'), findsOneWidget);

        await _press(tester, right, 6);
        expect(_button, isNotNull);
        await _press(tester, right); // Drama chip
        await _press(tester, ok);
        expect(_button, 'Drama');
        expect(find.byType(TvPosterCard), findsNWidgets(2));

        // Down to "Use keyboard", then Back returns to the keypad.
        for (var i = 0; i < 4 && _searchKey == null; i++) {
          await _press(tester, left);
        }
        await _press(tester, down, 8);
        expect(_searchKey, 'keyboard');
        await _press(tester, ok);
        expect(_focus.debugLabel, 'tv_search_input');
        await tester.binding.handlePopRoute();
        await _settle(tester);
        expect(_searchKey, 'keyboard');
        expect(tester.takeException(), isNull);
      });
    });
  }
}
