import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/admin/admin_add_video_screen.dart';
import 'package:homeflix/admin/admin_library_screen.dart';
import 'package:homeflix/admin/admin_tvs_screen.dart';
import 'package:homeflix/admin/admin_uploads_screen.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/device.dart';
import 'package:homeflix/core/models.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/share_intent.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/core/config.dart';
import 'package:homeflix/main.dart';
import 'package:homeflix/mobile/mobile_details_screen.dart';
import 'package:homeflix/mobile/mobile_search_screen.dart';
import 'package:homeflix/mobile/mobile_shell.dart';
import 'package:homeflix/mobile/mobile_watch_screen.dart';
import 'package:homeflix/tv/tv_details_screen.dart';
import 'package:homeflix/tv/tv_home_screen.dart';
import 'package:homeflix/tv/tv_pairing_screen.dart';
import 'package:homeflix/tv/tv_search_screen.dart';
import 'package:homeflix/tv/tv_shell.dart';
import 'package:homeflix/tv/tv_widgets.dart';

class _StubDioAdapter implements HttpClientAdapter {
  _StubDioAdapter(this.handler);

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

class _FakeAdminCredentialsNotifier extends AdminCredentialsNotifier {
  @override
  Future<AdminCredentials> build() async => const AdminCredentials(
        workerUrl: 'https://mock-worker.local',
        adminToken: 'mock-admin-token',
      );
}

class _FakeTvCredentialsNotifier extends TvCredentialsNotifier {
  _FakeTvCredentialsNotifier({this.paired = true});

  final bool paired;

  @override
  Future<TvCredentials> build() async => TvCredentials(
        workerUrl: 'https://mock-worker.local',
        deviceToken: paired ? 'mock-device-token' : null,
        deviceId: paired ? 'dev-1' : null,
      );
}

class _FakeShareIntentService extends ShareIntentService {
  final _ctrl = StreamController<String>.broadcast();

  @override
  Stream<String> get stream => _ctrl.stream;

  @override
  Future<void> init() async {}

  void emitLink(String link) => _ctrl.add(link);

  @override
  void dispose() {
    _ctrl.close();
  }
}

HomeflixApiClient _buildMockClient() {
  final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
  dio.httpClientAdapter = _StubDioAdapter((options) async {
    switch (options.path) {
      case '/health':
        return _jsonBody({'ok': true});
      case '/pair/start':
        return _jsonBody({
          'code': '482910',
          'poll_id': 'poll-123',
          'expires_in_s': 600,
        });
      case '/pair/poll':
        return _jsonBody({'status': 'pending'});
      case '/items':
        return _jsonBody({
          'items': [
            {
              'id': 'm1',
              'kind': 'movie',
              'title': 'Big Buck Bunny',
              'year': 2008,
              'overview': 'A giant rabbit meets three rodents.',
              'genres': ['Animation', 'Comedy'],
              'duration_s': 596,
              'size_bytes': 2147483648,
              'status': 'ready',
              'created_at': '2026-12-18',
            },
            {
              'id': 'e1',
              'kind': 'episode',
              'title': 'Standing Up in the Milky Way',
              'series_title': 'Cosmos',
              'season': 1,
              'episode': 1,
              'genres': ['Documentary'],
              'duration_s': 2640,
              'status': 'ready',
              'created_at': '2026-12-18',
            },
          ],
        });
      case '/continue':
        return _jsonBody({
          'items': [
            {
              'id': 'm1',
              'kind': 'movie',
              'title': 'Big Buck Bunny',
              'genres': ['Animation'],
              'duration_s': 596,
              'position_s': 180,
              'status': 'ready',
              'created_at': '2026-12-18',
            },
          ],
        });
      case '/items/e1':
        return _jsonBody({
          'item': {
            'id': 'e1',
            'kind': 'episode',
            'title': 'Standing Up in the Milky Way',
            'series_title': 'Cosmos',
            'season': 1,
            'episode': 1,
            'overview': 'Voyage through space and time.',
            'genres': ['Documentary'],
            'duration_s': 2640,
            'position_s': 300,
            'status': 'ready',
            'created_at': '2026-12-18',
          },
          'episodes': [
            {
              'id': 'e1',
              'kind': 'episode',
              'title': 'Standing Up in the Milky Way',
              'series_title': 'Cosmos',
              'season': 1,
              'episode': 1,
              'status': 'ready',
              'created_at': '2026-12-18',
            },
          ],
        });
      case '/items/m1/play':
        return _jsonBody({
          'item_id': 'm1',
          'url':
              'https://acc.r2.cloudflarestorage.com/homeflix-media/movies/m1.mp4?X-Amz-Signature=abc',
          'expires_at': '2026-12-18T12:00:00Z',
          'ttl_s': 21600,
          'position_s': 120,
        });
      case '/admin/items':
        return _jsonBody({
          'items': [
            {
              'id': 'm1',
              'kind': 'movie',
              'title': 'Big Buck Bunny',
              'genres': ['Animation'],
              'size_bytes': 104857600,
              'status': 'ready',
              'created_at': '2026-12-18',
            },
          ],
        });
      case '/admin/jobs':
        return _jsonBody({
          'jobs': [
            {
              'id': 'job-1',
              'source_url': 'https://cdn.example.com/movie.mp4',
              'item_id': 'm1',
              'item_title': 'Big Buck Bunny',
              'bytes_done': 500,
              'bytes_total': 1000,
              'status': 'failed',
              'error': 'Timeout on part 2',
              'created_at': '2026-12-18',
              'updated_at': '2026-12-18',
            },
          ],
        });
      case '/admin/devices':
        return _jsonBody({
          'devices': [
            {
              'id': 'dev-1',
              'name': 'Living Room TV',
              'created_at': '2026-12-18',
              'revoked': 0,
            },
          ],
        });
      case '/admin/devices/self':
        return _jsonBody({
          'device_id': 'dev-self',
          'device_token': 'self-token',
          'name': 'Admin Phone',
        }, 201);
      case '/admin/check-link':
        return _jsonBody({
          'url': 'https://cdn.example.com/m1.mp4',
          'reachable': true,
          'status': 206,
          'size_bytes': 2147483648,
          'content_type': 'video/mp4',
          'accept_ranges': true,
          'faststart_hint': 'ok',
        });
      default:
        return _jsonBody({}, 404);
    }
  });

  return HomeflixApiClient(
    baseUrl: 'https://mock-worker.local',
    dio: dio,
    adminToken: 'mock-admin-token',
    deviceToken: 'mock-device-token',
  );
}

void main() {
  test('AppConfig holds centralized config and applicationId com.harish.homeflix',
      () {
    expect(AppConfig.appName, 'HomeFlix');
    expect(AppConfig.applicationId, 'com.harish.homeflix');
    expect(AppConfig.playerBufferSizeBytes, 64 * 1024 * 1024);
    expect(AppConfig.playerBackBufferSizeBytes, 8 * 1024 * 1024);
    expect(AppConfig.playerReadaheadSeconds, 180);
    expect(AppConfig.useParallelProxy, isFalse);
    expect(AppConfig.proxyParallel, 8);
    expect(AppConfig.progressSaveInterval.inSeconds, 15);
    expect(AppConfig.pairingPollInterval.inSeconds, 2);
    expect(HomeflixTheme.dark().textTheme.bodyLarge?.fontFamily, 'Manrope');
    expect(HomeflixColors.accent, const Color(0xFFE50914));
  });

  test('Models parse Worker JSON payloads and format helpers', () {
    final item = MediaItem.fromJson({
      'id': 'item-1',
      'kind': 'episode',
      'title': 'Pilot',
      'series_title': 'Cosmos',
      'year': 2014,
      'genres': ['Documentary', 'Sci-Fi'],
      'season': 1,
      'episode': 2,
      'duration_s': 2700,
      'size_bytes': 2 * 1024 * 1024 * 1024,
      'status': 'ready',
      'created_at': '2026-12-18T00:00:00Z',
      'position_s': 65,
    });

    expect(item.displayTitle, 'Cosmos');
    expect(item.episodeLabel, 'S01E02 · Pilot');
    expect(formatBytes(item.sizeBytes), '2.00 GB');
    expect(formatDuration(const Duration(seconds: 3665)), '1:01:05');
  });

  test('HomeflixApiClient parses TV, Mobile Watch, and Admin endpoints',
      () async {
    final client = _buildMockClient();
    expect(await client.checkHealth(), true);
    expect((await client.getItems()).length, 2);
    expect((await client.getPlaybackSession('m1')).ttlS, 21600);
    expect((await client.checkLink('https://cdn.example.com/m1.mp4')).acceptRanges, true);

    final selfReg = await client.registerSelfDevice(name: 'Test Phone');
    expect(selfReg.deviceToken, 'self-token');
  });

  testWidgets('HomeflixApp renders TvShell on Leanback TV without Admin UI',
      (tester) async {
    final mockClient = _buildMockClient();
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
                deviceName: 'Google TV',
                hasLeanbackFeature: true,
              ),
            ),
          ),
          tvCredentialsProvider.overrideWith(_FakeTvCredentialsNotifier.new),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: const HomeflixApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TvShell), findsOneWidget);
    expect(find.byType(TvHomeScreen), findsOneWidget);
    expect(find.byType(MobileShell), findsNothing);
    expect(find.text('Setup'), findsNothing);
    expect(find.text('Uploads'), findsNothing);

    // Verify D-pad arrow navigation works across TV Home focus regions
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNotNull);

    // Verify Back on root TV Home opens Quit/Cancel dialog and Cancel dismisses it
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Quit HomeFlix?'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Quit'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Quit HomeFlix?'), findsNothing);
  });

  testWidgets('HomeflixApp renders MobileShell on Phone with Watch + Admin',
      (tester) async {
    final mockClient = _buildMockClient();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceFormFactorProvider.overrideWithValue(
            const AsyncData(
              DeviceFormFactor(
                isTv: false,
                deviceName: 'Pixel Phone',
                hasLeanbackFeature: false,
              ),
            ),
          ),
          adminCredentialsProvider
              .overrideWith(_FakeAdminCredentialsNotifier.new),
          tvCredentialsProvider.overrideWith(_FakeTvCredentialsNotifier.new),
          adminApiClientProvider.overrideWithValue(mockClient),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: const HomeflixApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MobileShell), findsOneWidget);
    expect(find.byType(TvShell), findsNothing);
    expect(find.byType(MobileWatchScreen), findsOneWidget);
    expect(find.text('Watch'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('Uploads'), findsOneWidget);
    expect(find.text('TVs'), findsOneWidget);
    expect(find.text('Setup'), findsOneWidget);
  });

  testWidgets('MobileShell handles share intent and navigates through tabs',
      (tester) async {
    final mockClient = _buildMockClient();
    final fakeShare = _FakeShareIntentService();
    addTearDown(fakeShare.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminCredentialsProvider
              .overrideWith(_FakeAdminCredentialsNotifier.new),
          tvCredentialsProvider.overrideWith(_FakeTvCredentialsNotifier.new),
          adminApiClientProvider.overrideWithValue(mockClient),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: MobileShell(shareIntentService: fakeShare),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Emit shared video URL from Android ACTION_SEND
    fakeShare.emitLink('https://cdn.example.com/shared-video.mp4');
    await tester.pumpAndSettle();

    expect(find.byType(AdminAddVideoScreen), findsOneWidget);
    expect(
      find.text('https://cdn.example.com/shared-video.mp4'),
      findsOneWidget,
    );

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminLibraryScreen), findsOneWidget);

    await tester.tap(find.text('Uploads'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminUploadsScreen), findsOneWidget);
    expect(find.text('Retry Upload'), findsOneWidget);

    await tester.tap(find.text('TVs'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminTvsScreen), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Living Room TV'), findsOneWidget);
  });

  testWidgets('TV Pairing, Details, Search and Mobile Details/Search render',
      (tester) async {
    final mockClient = _buildMockClient();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvCredentialsProvider
              .overrideWith(() => _FakeTvCredentialsNotifier(paired: false)),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(isTv: true),
          builder: Dpad.wrap(),
          home: const TvPairingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('482 910'), findsOneWidget);

    const ep = MediaItem(
      id: 'e1',
      kind: ItemKind.episode,
      title: 'Standing Up in the Milky Way',
      seriesTitle: 'Cosmos',
      season: 1,
      episode: 1,
      status: ItemStatus.ready,
      createdAt: '',
      positionS: 300,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvCredentialsProvider.overrideWith(_FakeTvCredentialsNotifier.new),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(isTv: true),
          builder: Dpad.wrap(),
          home: const TvDetailsScreen(initialItem: ep),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cosmos'), findsOneWidget);
    expect(find.text('Start over'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvCredentialsProvider.overrideWith(_FakeTvCredentialsNotifier.new),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(isTv: true),
          builder: Dpad.wrap(),
          home: const TvSearchScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TvPosterCard), findsNWidgets(2));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvCredentialsProvider.overrideWith(_FakeTvCredentialsNotifier.new),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const MobileDetailsScreen(initialItem: ep),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cosmos'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvCredentialsProvider.overrideWith(_FakeTvCredentialsNotifier.new),
          tvApiClientProvider.overrideWithValue(mockClient),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const MobileSearchScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Big Buck Bunny'), findsOneWidget);
  });

  testWidgets('AdminUploadsScreen steps active jobs and stops on Stop Process',
      (tester) async {
    var stepped = false;
    var cancelled = false;
    final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
    dio.httpClientAdapter = _StubDioAdapter((options) async {
      if (options.path == '/admin/jobs') {
        return _jsonBody({
          'jobs': [
            {
              'id': 'job-run',
              'source_url': 'https://cdn.example.com/big.mkv',
              'item_id': 'm-run',
              'item_title': '3GB Movie',
              'bytes_done': cancelled ? 16777216 : (stepped ? 33554432 : 0),
              'bytes_total': 3323097078,
              'status': cancelled ? 'failed' : 'running',
              'error': cancelled ? 'Stopped by user' : null,
              'created_at': '2026-12-18',
              'updated_at': '2026-12-18',
            },
          ],
        });
      }
      if (options.path == '/admin/jobs/job-run/step') {
        stepped = true;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return _jsonBody({
          'job': {
            'id': 'job-run',
            'source_url': 'https://cdn.example.com/big.mkv',
            'item_id': 'm-run',
            'item_title': '3GB Movie',
            'bytes_done': 33554432,
            'bytes_total': 3323097078,
            'status': cancelled ? 'failed' : 'running',
            'error': cancelled ? 'Stopped by user' : null,
            'created_at': '2026-12-18',
            'updated_at': '2026-12-18',
          },
        });
      }
      if (options.path == '/admin/jobs/job-run/cancel') {
        cancelled = true;
        return _jsonBody({
          'job': {
            'id': 'job-run',
            'source_url': 'https://cdn.example.com/big.mkv',
            'item_id': 'm-run',
            'item_title': '3GB Movie',
            'bytes_done': 33554432,
            'bytes_total': 3323097078,
            'status': 'failed',
            'error': 'Stopped by user',
            'created_at': '2026-12-18',
            'updated_at': '2026-12-18',
          },
        });
      }
      return _jsonBody({}, 404);
    });

    final client = HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      dio: dio,
      adminToken: 'mock-admin-token',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminApiClientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const Scaffold(body: AdminUploadsScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('3GB Movie'), findsOneWidget);
    expect(find.text('Stop Process'), findsOneWidget);

    await tester.tap(find.text('Stop Process'));
    await tester.pumpAndSettle();

    expect(cancelled, true);
    expect(stepped, true);
    expect(find.text('Stopped by user'), findsOneWidget);
    expect(find.text('Retry Upload'), findsOneWidget);
  });

  testWidgets('AdminAddVideoScreen shows TMDB empty and error states',
      (tester) async {
    final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
    dio.httpClientAdapter = _StubDioAdapter((options) async {
      if (options.path == '/admin/tmdb/search') {
        final q = options.queryParameters['q'] as String? ?? '';
        if (q == 'failme') {
          return _jsonBody(
            {'error': 'TMDB search failed with status 502'},
            502,
          );
        }
        return _jsonBody({'results': []});
      }
      return _jsonBody({}, 404);
    });

    final client = HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      dio: dio,
      adminToken: 'mock-admin-token',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminApiClientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const Scaffold(body: AdminAddVideoScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final searchField = find.widgetWithText(TextField, 'Search TMDB');
    await tester.enterText(searchField, 'nonexistentmovie999');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Search'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No TMDB matches found for "nonexistentmovie999"'),
      findsOneWidget,
    );

    await tester.enterText(searchField, 'failme');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      find.text('TMDB search failed with status 502'),
      findsOneWidget,
    );
  });

  testWidgets(
      'AdminLibraryScreen Edit Metadata bottom sheet searches IMDb/TMDB, applies match, and PATCHes item',
      (tester) async {
    Map<String, dynamic>? lastPatch;
    String? lastSearchQuery;
    final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
    dio.httpClientAdapter = _StubDioAdapter((options) async {
      if (options.path == '/admin/items' && options.method == 'GET') {
        return _jsonBody({
          'items': [
            {
              'id': 'm1',
              'kind': 'movie',
              'title': 'Old Title',
              'status': 'ready',
              'created_at': '2026-12-18',
              'poster_url': 'https://r2.local/presigned-poster.jpg',
            },
          ],
        });
      }
      if (options.path == '/admin/tmdb/search') {
        lastSearchQuery = options.queryParameters['q'] as String?;
        return _jsonBody({
          'results': [
            {
              'tmdb_id': 157336,
              'kind': 'movie',
              'title': 'Interstellar',
              'year': 2014,
              'overview': 'Explorers travel through a wormhole.',
              'genres': ['Adventure', 'Drama', 'Sci-Fi'],
              'poster_url': null,
              'backdrop_url': null,
            },
          ],
        });
      }
      if (options.path == '/admin/items/m1' && options.method == 'PATCH') {
        lastPatch = Map<String, dynamic>.from(options.data as Map);
        return _jsonBody({
          'item': {
            'id': 'm1',
            'kind': lastPatch!['kind'],
            'title': lastPatch!['title'],
            'year': lastPatch!['year'],
            'overview': lastPatch!['overview'],
            'genres': lastPatch!['genres'],
            'tmdb_id': lastPatch!['tmdb_id'],
            'status': 'ready',
            'created_at': '2026-12-18',
          },
        });
      }
      return _jsonBody({}, 404);
    });

    final client = HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      dio: dio,
      adminToken: 'mock-admin-token',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminApiClientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const Scaffold(body: AdminLibraryScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('Old Title'), findsOneWidget);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    expect(find.text('Edit Metadata'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('edit_tmdb_query')),
      'tt0816692',
    );
    await tester.tap(find.byKey(const Key('edit_tmdb_search')));
    await tester.pumpAndSettle();
    expect(lastSearchQuery, 'tt0816692');
    expect(find.text('Interstellar'), findsOneWidget);

    await tester.tap(find.text('Interstellar'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit_metadata_save')));
    await tester.pumpAndSettle();

    expect(lastPatch, isNotNull);
    expect(lastPatch!['title'], 'Interstellar');
    expect(lastPatch!['year'], 2014);
    expect(lastPatch!['tmdb_id'], 157336);
    expect(lastPatch!['genres'], ['Adventure', 'Drama', 'Sci-Fi']);
    expect(lastPatch!['overview'], 'Explorers travel through a wormhole.');
  });

  testWidgets('AdminTvsScreen long-press deletes revoked devices only',
      (tester) async {
    final deletedIds = <String>[];
    final devices = <Map<String, dynamic>>[
      {
        'id': 'd-active',
        'name': 'Hall TV',
        'created_at': '2026-12-18',
        'revoked': 0,
      },
      {
        'id': 'd-revoked',
        'name': 'Old Phone',
        'created_at': '2026-12-17',
        'revoked': 1,
      },
    ];

    final dio = Dio(BaseOptions(baseUrl: 'https://mock-worker.local'));
    dio.httpClientAdapter = _StubDioAdapter((options) async {
      if (options.path == '/admin/devices' && options.method == 'GET') {
        return _jsonBody({'devices': devices});
      }
      if (options.path.startsWith('/admin/devices/') &&
          options.method == 'DELETE') {
        final id = options.path.split('/').last;
        deletedIds.add(id);
        devices.removeWhere((d) => d['id'] == id);
        return _jsonBody({'deleted': true, 'id': id});
      }
      return _jsonBody({}, 404);
    });

    final client = HomeflixApiClient(
      baseUrl: 'https://mock-worker.local',
      dio: dio,
      adminToken: 'mock-admin-token',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminApiClientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const Scaffold(body: AdminTvsScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Hall TV'), findsOneWidget);
    expect(find.text('Old Phone'), findsOneWidget);
    expect(find.text('Revoked · Hold to delete'), findsOneWidget);

    // Long-pressing an active device does nothing
    await tester.longPress(find.text('Hall TV'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Revoked Device?'), findsNothing);

    // Long-pressing a revoked device prompts and deletes
    await tester.longPress(find.text('Old Phone'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Revoked Device?'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(deletedIds, ['d-revoked']);
    expect(find.text('Old Phone'), findsNothing);
    expect(find.text('Hall TV'), findsOneWidget);
  });
}
