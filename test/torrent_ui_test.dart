import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/device.dart';
import 'package:homeflix/core/player_config.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/share_intent.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/mobile/mobile_shell.dart';
import 'package:homeflix/player/player_screen.dart';
import 'package:homeflix/torrent/mobile_torrents_screen.dart';
import 'package:homeflix/torrent/torrent_engine.dart';
import 'package:homeflix/torrent/torrent_link.dart';
import 'package:homeflix/torrent/torrent_play_screen.dart';
import 'package:homeflix/torrent/torrent_send_server.dart';
import 'package:homeflix/torrent/torrent_store.dart';
import 'package:homeflix/torrent/tv_torrents_screen.dart';
import 'package:homeflix/tv/tv_widgets.dart';

class _Engine implements TorrentEngine {
  List<TorrentVideo> files = const [(index: 0, name: 'Film.mkv', size: 100)];
  final opened = <String>[];
  final streams = <int>[];
  int closes = 0;

  @override
  final ValueNotifier<TorrentStatus> status =
      ValueNotifier(const TorrentStatus());

  void ready() =>
      status.value = const TorrentStatus(peers: 3, hasMetadata: true);

  @override
  Future<void> open(String magnet) async {
    opened.add(magnet);
    status.value = const TorrentStatus();
  }

  @override
  List<TorrentVideo> videos() => files;

  @override
  Future<String> startStream(int fileIndex) async {
    streams.add(fileIndex);
    return 'http://127.0.0.1/$fileIndex';
  }

  @override
  Future<void> close() async => closes++;
}

class _Player implements PlaybackEngine {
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

class _Storage extends SecureStorageService {
  _Storage([Map<String, String>? values]) : values = values ?? {};

  final Map<String, String> values;

  @override
  Future<String?> readSetting(String name) async => values[name];

  @override
  Future<void> saveSetting(String name, String value) async =>
      values[name] = value;
}

class _Creds extends TvCredentialsNotifier {
  @override
  Future<TvCredentials> build() async => const TvCredentials(
        workerUrl: 'https://mock.local',
        deviceToken: 'token',
      );
}

class _Admin extends AdminCredentialsNotifier {
  @override
  Future<AdminCredentials> build() async => const AdminCredentials(
        workerUrl: 'https://mock.local',
        adminToken: 'admin',
      );
}

class _Adapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      ResponseBody.fromString(
        jsonEncode({'ok': true, 'torrents': <Object>[], 'items': <Object>[]}),
        // Torrents stay on this device, as with an older Worker.
        options.path.startsWith('/torrents') ? 404 : 200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
}

class _Share extends ShareIntentService {
  final links = StreamController<String>.broadcast();
  final opened = StreamController<SharedFile>.broadcast();

  @override
  Stream<String> get stream => links.stream;
  @override
  Stream<SharedFile> get files => opened.stream;
  @override
  Future<void> init() async {}
}

class _Harness {
  final engine = _Engine();
  final storage = _Storage({'torrent_notice': 'shown'});
  void Function(TorrentLink)? send;
  int stops = 0;

  Widget app(Widget home, {required bool tv}) {
    final dio = Dio(BaseOptions(baseUrl: 'https://mock.local'))
      ..httpClientAdapter = _Adapter();
    final api = HomeflixApiClient(baseUrl: 'https://mock.local', dio: dio);
    return ProviderScope(
      overrides: [
        deviceFormFactorProvider.overrideWithValue(
          AsyncData(
            DeviceFormFactor(
              isTv: tv,
              deviceName: 'Test',
              hasLeanbackFeature: tv,
            ),
          ),
        ),
        secureStorageProvider.overrideWithValue(storage),
        tvCredentialsProvider.overrideWith(_Creds.new),
        adminCredentialsProvider.overrideWith(_Admin.new),
        tvApiClientProvider.overrideWithValue(api),
        adminApiClientProvider.overrideWithValue(api),
        playbackEngineFactoryProvider.overrideWithValue(_Player.new),
        torrentEngineProvider.overrideWithValue(engine),
        torrentSendProvider.overrideWithValue((onLink) async {
          send = onLink;
          return (
            url: 'http://192.168.1.20:40000/?t=abcdef0123456789abcdef01',
            stop: () async {
              stops++;
            },
          );
        }),
      ],
      child: MaterialApp(
        theme: HomeflixTheme.dark(isTv: tv),
        builder: tv ? Dpad.wrap() : null,
        home: home,
      ),
    );
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 70));
}

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

T? _focused<T extends Widget>() => FocusManager.instance.primaryFocus!.context!
    .findAncestorWidgetOfExactType<T>();

String? get _row => _focused<TorrentTvRow>()?.title;
String? get _button => _focused<TvActionButton>()?.label;

final _first = 'magnet:?xt=urn:btih:${'1' * 40}&dn=First';
final _second = 'magnet:?xt=urn:btih:${'2' * 40}&dn=Second';

String _saved(List<(String, String)> items) => jsonEncode([
      for (final (i, item) in items.indexed)
        {
          'hash': '${i + 1}' * 40,
          'name': item.$1,
          'magnet': item.$2,
          'size_bytes': 1 << 30,
          'added_at': '2026-12-${20 - i}',
        },
    ]);

final _torrent = SavedTorrent(
  hash: '1' * 40,
  name: 'Season pack',
  magnet: _first,
  addedAt: DateTime.utc(2026, 12, 20),
);

void main() {
  const up = LogicalKeyboardKey.arrowUp;
  const down = LogicalKeyboardKey.arrowDown;
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight;
  const ok = LogicalKeyboardKey.select;

  testWidgets('TV list: D-pad, remove with confirm, fits 960x540',
      (tester) async {
    _size(tester, const Size(960, 540));
    final h = _Harness();
    h.storage.values['torrents'] = _saved([
      ('A very long torrent name that goes on and on ' * 3, _first),
      ('Second', _second),
    ]);
    await tester.pumpWidget(h.app(const TvTorrentsScreen(), tv: true));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('http://192.168.1.20'), findsOneWidget);
    expect(find.textContaining('Scan with your phone'), findsOneWidget);
    expect(find.text('1.00 GB  ·  New'), findsNWidgets(2));
    expect(_row, startsWith('A very long'));
    await _press(tester, right);
    expect(_button, 'Remove');
    await _press(tester, left);
    expect(_row, startsWith('A very long'));
    await _press(tester, down);
    expect(_row, 'Second');
    await _press(tester, up);
    await _press(tester, right);
    await _press(tester, ok);
    expect(find.text('Remove this torrent?'), findsOneWidget);
    expect(_button, 'Cancel');
    await _press(tester, right);
    await _press(tester, ok);
    expect(find.textContaining('A very long'), findsNothing);
    expect(_row, 'Second');
    await _finish(tester);
    expect(h.stops, 1);
  });

  testWidgets('a sent magnet is saved and opens at once', (tester) async {
    _size(tester, const Size(960, 540));
    final h = _Harness();
    await tester.pumpWidget(h.app(const TvTorrentsScreen(), tv: true));
    await _settle(tester);
    expect(find.textContaining('No torrents yet'), findsOneWidget);
    expect(_button, 'Back');

    h.send!(parseMagnet(_first)!);
    await _settle(tester);
    expect(find.byType(TorrentPlayScreen), findsOneWidget);
    expect(find.text('Finding people who share this video'), findsOneWidget);
    expect(h.engine.opened, [_first]);
    expect(h.storage.values['torrents'], contains('First'));

    // A second one only joins the list.
    h.send!(parseMagnet(_second)!);
    await _settle(tester);
    expect(h.engine.opened, [_first]);
    expect(h.storage.values['torrents'], contains('Second'));

    await tester.pump(const Duration(seconds: 61));
    expect(find.textContaining('No one is sharing'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byType(TorrentPlayScreen), findsNothing);
    expect(h.engine.closes, 1);
    await _finish(tester);
  });

  testWidgets('one video plays at once and returns after the player',
      (tester) async {
    _size(tester, const Size(960, 540));
    final h = _Harness();
    h.storage.values['torrents'] = _saved([('First', _first)]);
    await tester.pumpWidget(h.app(const TvTorrentsScreen(), tv: true));
    await _settle(tester);
    await _press(tester, ok);
    h.engine.ready();
    await _settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(h.engine.streams, [0]);
    expect(find.text('3 peers, 0 KB/s'), findsOneWidget);

    Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
    await _settle(tester);
    expect(find.byType(TorrentPlayScreen), findsNothing);
    expect(h.engine.closes, 1);
    await _finish(tester);
  });

  testWidgets('season pack: last watched is focused, next plays the next file',
      (tester) async {
    _size(tester, const Size(960, 540));
    final h = _Harness();
    h.engine.files = const [
      (index: 4, name: 'E1.mkv', size: 10),
      (index: 2, name: 'E2.mkv', size: 20),
      (index: 7, name: 'E3.mkv', size: 30),
    ];
    h.storage.values['torrents'] = jsonEncode([
      {
        'hash': _torrent.hash,
        'name': _torrent.name,
        'magnet': _first,
        'file_index': 2,
        'position_s': 40,
      },
    ]);
    await tester.pumpWidget(
      h.app(TorrentPlayScreen(torrent: _torrent), tv: true),
    );
    await _settle(tester);
    h.engine.ready();
    await _settle(tester);
    expect(_row, 'E2.mkv');
    expect(h.engine.streams, isEmpty);

    await _press(tester, ok);
    expect(find.byType(PlayerScreen), findsOneWidget);
    final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.seriesEpisodes.map((e) => e.title), [
      'E1.mkv',
      'E2.mkv',
      'E3.mkv',
    ]);
    await tester.tap(find.byKey(const Key('player_next')));
    await _settle(tester);
    expect(h.engine.streams, [2, 7]);

    Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
    await _settle(tester);
    expect(_row, 'E3.mkv');
    expect(h.engine.closes, 0);
    await _finish(tester);
    expect(h.engine.closes, 1);
  });

  testWidgets('the notice is shown once', (tester) async {
    _size(tester, const Size(960, 540));
    final h = _Harness()..storage.values.clear();
    Widget screen() => h.app(TorrentPlayScreen(torrent: _torrent), tv: true);

    await tester.pumpWidget(screen());
    await _settle(tester);
    expect(find.text(torrentNotice), findsOneWidget);
    expect(h.engine.opened, isEmpty);
    await _press(tester, ok); // Continue has focus.
    expect(find.text(torrentNotice), findsNothing);
    expect(h.engine.opened, hasLength(1));
    await _finish(tester);

    await tester.pumpWidget(screen());
    await _settle(tester);
    expect(find.text(torrentNotice), findsNothing);
    expect(h.engine.opened, hasLength(2));
    await _finish(tester);
  });

  testWidgets('phone: add a magnet, then remove it', (tester) async {
    _size(tester, const Size(400, 800));
    final h = _Harness();
    await tester.pumpWidget(h.app(const MobileTorrentsScreen(), tv: false));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), _first);
    await tester.tap(find.text('Add'));
    await _settle(tester);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Saved on this phone.'), findsOneWidget);

    await tester.tap(find.byTooltip('Options'));
    await _settle(tester);
    await tester.tap(find.text('Remove'));
    await _settle(tester);
    expect(find.text('First'), findsNothing);
    await _finish(tester);
  });

  testWidgets('shared magnets and torrent files open Torrents',
      (tester) async {
    _size(tester, const Size(400, 800));
    final h = _Harness();
    final share = _Share();
    await tester.pumpWidget(
      h.app(MobileShell(shareIntentService: share), tv: false),
    );
    await _settle(tester);

    share.links.add('Watch $_first');
    await _settle(tester);
    expect(find.byType(MobileTorrentsScreen), findsOneWidget);
    expect(find.text('First'), findsOneWidget);

    share.opened.add((
      name: 'a.torrent',
      bytes: Uint8List.fromList(
        utf8.encode(
          'd4:infod6:lengthi1e4:name4:File6:pieces20:${'x' * 20}ee',
        ),
      ),
    ));
    await _settle(tester);
    expect(find.byType(MobileTorrentsScreen), findsOneWidget);
    expect(find.text('File'), findsOneWidget);
    await _finish(tester);
  });
}
