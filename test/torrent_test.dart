import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/torrent/torrent_engine.dart';
import 'package:homeflix/torrent/torrent_link.dart';
import 'package:homeflix/torrent/torrent_send_server.dart';
import 'package:homeflix/torrent/torrent_store.dart';

final _hex = 'ab' * 20;

/// Bencodes ints, strings, lists and maps.
List<int> _ben(Object value) => switch (value) {
      final int n => utf8.encode('i${n}e'),
      final String s => [
          ...utf8.encode('${utf8.encode(s).length}:'),
          ...utf8.encode(s),
        ],
      final List<Object> l => [0x6c, for (final v in l) ..._ben(v), 0x65],
      final Map<String, Object> m => [
          0x64,
          for (final e in m.entries) ...[..._ben(e.key), ..._ben(e.value)],
          0x65,
        ],
      _ => throw ArgumentError(value),
    };

Uint8List _file(Map<String, Object> root) => Uint8List.fromList(_ben(root));

class _Storage extends SecureStorageService {
  final values = <String, String>{};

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

class _Server implements HttpClientAdapter {
  bool offline = false;
  bool old = false;
  final items = <String, Map<String, dynamic>>{};
  final calls = <String>[];
  final puts = <Map<String, dynamic>>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add('${options.method} ${options.path}');
    if (offline) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    Object body = {'ok': true};
    var status = 200;
    final hash = options.path.split('/').last;
    if (old) {
      status = 404;
      body = {'error': 'Route not found'};
    } else if (options.method == 'PUT') {
      final data = options.data as Map<String, dynamic>;
      puts.add(data);
      items[hash] = {...?items[hash], ...data, 'hash': hash};
    } else if (options.method == 'DELETE') {
      if (items.remove(hash) == null) status = 404;
    } else {
      body = {'torrents': items.values.toList()};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

({ProviderContainer container, SavedTorrentsNotifier store}) _store(
  _Server server,
  _Storage storage,
) {
  final dio = Dio(BaseOptions(baseUrl: 'https://mock.local'))
    ..httpClientAdapter = server;
  final container = ProviderContainer(
    overrides: [
      secureStorageProvider.overrideWithValue(storage),
      tvCredentialsProvider.overrideWith(_Creds.new),
      tvApiClientProvider.overrideWithValue(
        HomeflixApiClient(baseUrl: 'https://mock.local', dio: dio),
      ),
    ],
  );
  addTearDown(container.dispose);
  return (
    container: container,
    store: container.read(savedTorrentsProvider.notifier),
  );
}

TorrentLink _link(String digit) =>
    parseMagnet('magnet:?xt=urn:btih:${digit * 40}&dn=Film+$digit')!;

void main() {
  group('magnet links', () {
    test('hex, base32, v2 and names', () {
      final link = parseMagnet(
        'Look: magnet:?xt=urn:btih:${_hex.toUpperCase()}&dn=My+Film%21 ok',
      )!;
      expect(link.hash, _hex);
      expect(link.name, 'My Film!');
      expect(link.magnet, startsWith('magnet:?xt='));
      expect(link.magnet, isNot(contains(' ')));
      // Base32 of 20 bytes of 0xff and of 0x00.
      expect(parseMagnet('magnet:?xt=urn:btih:${'7' * 32}')!.hash, 'f' * 40);
      final zero = parseMagnet('magnet:?xt=urn:btih:${'A' * 32}')!;
      expect(zero.hash, '0' * 40);
      expect(zero.name, 'Torrent 00000000');
      expect(
        parseMagnet('magnet:?xt=urn:btmh:1220${'cd' * 32}')!.hash,
        'cd' * 32,
      );
    });

    test('rejects what is not a usable magnet', () {
      for (final text in [
        'https://example.com/a.mp4',
        'magnet:?dn=x',
        'magnet:?xt=urn:btih:1234',
        'magnet:?xt=urn:btih:%zz',
      ]) {
        expect(parseMagnet(text), isNull, reason: text);
      }
    });
  });

  group('.torrent files', () {
    test('v1 hash, trackers, web seeds and size', () {
      final info = <String, Object>{
        'files': [
          {
            'length': 5,
            'path': ['a.mkv'],
          },
          {
            'length': 7,
            'path': ['b.mkv'],
          },
        ],
        'name': 'Show one',
        'piece length': 16384,
        'pieces': 'x' * 20,
      };
      final link = parseTorrentFile(
        _file({
          'announce': 'udp://a.example:1/announce',
          'announce-list': [
            ['udp://a.example:1/announce'],
            ['http://b.example/announce'],
          ],
          'info': info,
          'url-list': ['http://seed.example/files/'],
        }),
      );
      expect(link.hash, sha1.convert(_ben(info)).toString());
      expect(link.name, 'Show one');
      expect(link.sizeBytes, 12);
      final query = Uri.parse(link.magnet).queryParametersAll;
      expect(query['tr'], [
        'udp://a.example:1/announce',
        'http://b.example/announce',
      ]);
      expect(query['ws'], ['http://seed.example/files/']);
      expect(link.magnet, contains('dn=Show%20one'));
      expect(parseMagnet(link.magnet)!.hash, link.hash);
    });

    test('v2 only', () {
      final info = <String, Object>{
        'file tree': {
          'a.mkv': {
            '': {'length': 9},
          },
        },
        'meta version': 2,
        'name': 'New',
      };
      final link = parseTorrentFile(_file({'info': info}));
      expect(link.hash, sha256.convert(_ben(info)).toString());
      expect(link.magnet, contains('urn:btmh:1220${link.hash}'));
      expect(link.sizeBytes, 9);
    });

    test('malformed input throws a FormatException', () {
      final good = _file({
        'info': {'length': 1, 'name': 'a', 'pieces': 'x' * 20},
      });
      final bad = [
        Uint8List(0),
        Uint8List.fromList(utf8.encode('hello')),
        Uint8List.sublistView(good, 0, good.length - 4),
        Uint8List.fromList(utf8.encode('l' * 100000)),
        Uint8List.fromList(utf8.encode('d4:info999999999999:e')),
        Uint8List.fromList(utf8.encode('d4:infoi1ee')),
        _file({'info': <String, Object>{}}),
      ];
      for (final bytes in bad) {
        expect(
          () => parseTorrentFile(bytes),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              'That is not a torrent file.',
            ),
          ),
        );
      }
    });
  });

  test('files sort naturally and space is checked', () {
    expect(
      ['E10.mkv', 'E2.mkv', 'e1.mkv']..sort(compareNatural),
      ['e1.mkv', 'E2.mkv', 'E10.mkv'],
    );
    expect(isVideoName('a.MKV'), isTrue);
    expect(isVideoName('a.srt'), isFalse);
    const gb = 1024 * 1024 * 1024;
    checkTorrentSpace(gb, 2 * gb);
    expect(
      () => checkTorrentSpace(2 * gb, 2 * gb),
      throwsA(
        isA<TorrentException>().having(
          (e) => e.message,
          'message',
          contains('2.00 GB'),
        ),
      ),
    );
    // Only a window of the file is kept.
    checkTorrentSpace(2 * gb, gb, needed: gb ~/ 4);
    expect(
      () => checkTorrentSpace(2 * gb, gb ~/ 2, needed: gb ~/ 4),
      throwsA(isA<TorrentException>()),
    );
  });

  group('saved torrents', () {
    test('keeps the device list offline, then pushes and merges', () async {
      final server = _Server()..offline = true;
      final storage = _Storage();
      final (:container, :store) = _store(server, storage);

      expect(await store.add(_link('1')), isFalse);
      await store.started('1' * 40, 2, 'a.mkv');
      await store.refresh();
      expect(store.find('1' * 40)!.synced, isFalse);
      expect(storage.values['torrents'], contains('1' * 40));

      server
        ..offline = false
        ..items['2' * 40] = {
          'hash': '2' * 40,
          'name': 'From the TV',
          'magnet': 'magnet:?xt=urn:btih:${'2' * 40}',
          'position_s': 60,
          'duration_s': 600,
          'added_at': '2020-01-01 10:00:00',
        };
      await store.refresh();
      final list = container.read(savedTorrentsProvider).value!;
      expect(list.map((t) => t.hash), ['1' * 40, '2' * 40]);
      expect(list.every((t) => t.synced), isTrue);
      expect(list.last.progressLabel, '9 min left');
      expect(server.puts.last['watched'], isTrue);
      expect(server.puts.last['file_index'], 2);

      await store.progress(
        '1' * 40,
        fileIndex: 2,
        fileName: 'a.mkv',
        positionS: 30,
        durationS: 100,
      );
      expect(server.puts.last['position_s'], 30);
      expect(server.puts.last.containsKey('watched'), isFalse);

      // Removed on another device.
      server.items.remove('2' * 40);
      await store.refresh();
      expect(store.find('2' * 40), isNull);
    });

    test('an old server keeps the device list', () async {
      final (:container, :store) = _store(_Server()..old = true, _Storage());
      expect(await store.add(_link('1')), isFalse);
      await store.refresh();
      expect(container.read(savedTorrentsProvider).value, hasLength(1));
    });

    test('remove rules', () async {
      final server = _Server()..offline = true;
      final (:container, :store) = _store(server, _Storage());

      // Never on the server: removed without asking it.
      await store.add(_link('1'));
      server.calls.clear();
      await store.remove('1' * 40);
      expect(server.calls, isEmpty);

      server.offline = false;
      expect(await store.add(_link('2')), isTrue);
      server.offline = true;
      await expectLater(
        store.remove('2' * 40),
        throwsA(isA<TorrentException>()),
      );
      expect(container.read(savedTorrentsProvider).value, hasLength(1));

      server
        ..offline = false
        ..items.clear(); // A 404 counts as deleted.
      await store.remove('2' * 40);
      expect(container.read(savedTorrentsProvider).value, isEmpty);
    });

    test('keeps the newest 100 and survives a restart', () async {
      final server = _Server()..offline = true;
      final storage = _Storage();
      final (:container, :store) = _store(server, storage);
      for (var i = 0; i < 101; i++) {
        final hash = i.toRadixString(16).padLeft(40, '0');
        await store.add(parseMagnet('magnet:?xt=urn:btih:$hash')!);
      }
      expect(container.read(savedTorrentsProvider).value, hasLength(100));
      final again = _store(server, storage).container;
      expect(await again.read(savedTorrentsProvider.future), hasLength(100));
    });
  });

  test('send page: token, magnet, file and size limit', () async {
    final received = <TorrentLink>[];
    final server = await TorrentSendServer.start(
      onLink: received.add,
      bindAddress: InternetAddress.loopbackIPv4,
      displayHost: '127.0.0.1',
    );
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final url = Uri.parse(server.url);

    Future<(int, String, HttpHeaders)> send(
      Uri uri, {
      List<int>? body,
      String type = 'application/json',
    }) async {
      final request = await client.openUrl(body == null ? 'GET' : 'POST', uri);
      if (body != null) {
        request.headers.set('content-type', type);
        request.add(body);
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return (response.statusCode, text, response.headers);
    }

    final page = await send(url);
    expect(page.$1, 200);
    expect(page.$2, contains('Send to TV'));
    expect(page.$3.value('cache-control'), 'no-store');
    expect((await send(url.replace(query: 't=no'))).$1, 403);

    final post = url.replace(path: '/torrent');
    List<int> magnet(String value) => utf8.encode(jsonEncode({'magnet': value}));
    final good = magnet(_link('3').magnet);
    expect((await send(post.replace(query: 't=no'), body: good)).$1, 403);
    expect((await send(post, body: good)).$1, 200);
    expect((await send(post, body: magnet('nope'))).$1, 400);

    const type = 'application/x-bittorrent';
    final file = _file({
      'info': {'length': 1, 'name': 'Sent file', 'pieces': 'x' * 20},
    });
    expect((await send(post, body: file, type: type)).$1, 200);
    expect((await send(post, body: [1, 2, 3], type: type)).$1, 400);
    final huge = Uint8List(TorrentSendServer.maxBytes + 1);
    expect((await send(post, body: huge, type: type)).$1, 413);
    expect(received.map((l) => l.name), ['Film 3', 'Sent file']);
  });
}
