import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/admin/subtitles_sheet.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/device.dart';
import 'package:homeflix/core/models.dart';
import 'package:homeflix/core/player_config.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/subtitle_file.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/player/player_controller.dart';
import 'package:homeflix/player/player_screen.dart';
import 'package:media_kit/media_kit.dart';

const _srt = '1\n00:00:01,000 --> 00:00:02,000\nHello\n';
const _movie = MediaItem(
  id: 'm1',
  kind: ItemKind.movie,
  title: 'Movie',
  status: ItemStatus.ready,
  createdAt: '',
);

/// Mirrors mpv: an added file appears in the track list under a new id.
class _Engine implements PlaybackEngine {
  final pos = StreamController<Duration>.broadcast();
  final tracksCtrl = StreamController<Tracks>.broadcast();
  final trackCtrl = StreamController<Track>.broadcast();
  final picks = <SubtitleTrack>[];
  var _subs = <SubtitleTrack>[];
  bool _playing = false;

  void load() {
    _subs = [
      SubtitleTrack.auto(),
      SubtitleTrack.no(),
      const SubtitleTrack('1', 'English', 'eng'),
    ];
    _emit();
  }

  void _emit() => tracksCtrl.add(
        Tracks(
          audio: [
            AudioTrack.auto(),
            AudioTrack.no(),
            const AudioTrack('1', null, 'eng'),
          ],
          subtitle: List.of(_subs),
        ),
      );

  @override
  bool prefersWorkerStream = true;
  @override
  Stream<Duration> get positionStream => pos.stream;
  @override
  Stream<Duration> get durationStream => const Stream.empty();
  @override
  Stream<Duration> get bufferStream => const Stream.empty();
  @override
  Stream<bool> get bufferingStream => const Stream.empty();
  @override
  Stream<bool> get playingStream => const Stream.empty();
  @override
  Stream<Tracks> get tracksStream => tracksCtrl.stream;
  @override
  Stream<Track> get trackStream => trackCtrl.stream;
  @override
  Stream<String> get errorStream => const Stream.empty();
  @override
  bool get isPlaying => _playing;
  @override
  Future<void> open(String url, {Duration? start, bool play = true}) async {
    _playing = play;
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) async {
    picks.add(t);
    if (t.uri || t.data) {
      _subs.add(SubtitleTrack('${_subs.length}', t.title, t.language));
      _emit();
    }
    trackCtrl.add(Track(subtitle: t));
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> playOrPause() async => _playing = !_playing;
  @override
  Future<void> setAudioTrack(AudioTrack t) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
  @override
  Widget buildVideo({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: Colors.black);
}

class _Worker implements HttpClientAdapter {
  _Worker({this.supportsSubtitles = true});
  final bool supportsSubtitles;
  final saved = <Map<String, String?>>[];
  final uploads = <String>[];
  int plays = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    ResponseBody json(Object data, [int status = 200]) =>
        ResponseBody.fromString(jsonEncode(data), status, headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        });
    if (o.path.contains('subtitles') && !supportsSubtitles) {
      return json({'error': 'Route not found', 'code': 'not_found'}, 404);
    }
    if (o.path.endsWith('/play')) {
      plays++;
      return json({
        'item_id': 'm1',
        'url': 'https://w.local/stream?v=$plays',
        'subtitles': [
          for (final s in saved)
            {...s, 'url': 'https://w.local/stream?sub=${s['id']}&v=$plays'},
        ],
      });
    }
    if (o.path.endsWith('/subtitles')) {
      if (o.method == 'POST') {
        final chunks = await body!.expand((c) => c).toList();
        uploads.add(utf8.decode(chunks));
        saved.add({
          'id': 's${saved.length}',
          'label': o.queryParameters['label'] as String?,
          'language': o.queryParameters['language'] as String?,
        });
        return json({'subtitle': saved.last}, 201);
      }
      return json({'subtitles': saved});
    }
    if (o.method == 'DELETE') {
      saved.removeWhere((s) => o.path.endsWith('/${s['id']}'));
      return json({'deleted': true});
    }
    return json({'saved': true});
  }
}

HomeflixApiClient _client(_Worker w) => HomeflixApiClient(
      baseUrl: 'https://w.local',
      dio: Dio(BaseOptions(baseUrl: 'https://w.local'))..httpClientAdapter = w,
      adminToken: 'admin',
      deviceToken: 'device',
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
  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

  group('parseSubtitleFile', () {
    test('names the file by language when the file name has one', () {
      final s = parseSubtitleFile('Movie.2014.1080p.ta.srt', bytes(_srt));
      expect((s.label, s.language), ('Tamil', 'ta'));
      expect(parseSubtitleFile('Movie_English.SRT', bytes(_srt)).label, 'English');
      final plain = parseSubtitleFile('My Movie.srt', bytes(_srt));
      expect((plain.label, plain.language), ('My Movie', null));
    });

    test('reads UTF-8 with BOM, UTF-16 and Latin-1', () {
      final bom = parseSubtitleFile('a.srt', bytes('\uFEFF$_srt'));
      expect(bom.text, _srt);
      final utf16 = Uint8List.fromList([
        0xFF, 0xFE,
        for (final c in _srt.codeUnits) ...[c & 0xFF, c >> 8],
      ]);
      expect(parseSubtitleFile('a.srt', utf16).text, _srt);
      final latin = Uint8List.fromList(latin1.encode('$_srt caf\u00e9'));
      expect(parseSubtitleFile('a.srt', latin).text, endsWith('caf\u00e9'));
    });

    test('rejects files that are not subtitles', () {
      expect(
        () => parseSubtitleFile('photo.jpg', Uint8List.fromList([1, 2, 255])),
        throwsFormatException,
      );
    });
  });

  group('PlayerController', () {
    late _Engine engine;
    late _Worker worker;
    late PlayerController c;

    Future<void> start(List<Map<String, String?>> saved) async {
      engine = _Engine();
      worker = _Worker()..saved.addAll(saved);
      c = PlayerController(engine: engine, api: _client(worker), item: _movie)
        ..start();
      addTearDown(c.dispose);
      await _until(() => engine.isPlaying);
      await _settle();
      engine.load();
      engine.pos.add(const Duration(seconds: 50));
      await _settle();
    }

    List<String?> titles() =>
        c.panelTracks.subtitle.map((t) => t.title).skip(2).toList();

    test('lists saved files once, with unique names, and never loads twice',
        () async {
      await start([
        {'id': 'a', 'label': 'English', 'language': 'en'},
        {'id': 'b', 'label': 'English', 'language': 'en'},
      ]);
      const all = ['English', 'English (added)', 'English (added) 2'];
      expect(titles(), all);

      final second = c.panelTracks.subtitle.last;
      c.pickTrack(second);
      await _settle();
      expect(engine.picks.last.uri, isTrue);
      expect(titles(), all);
      expect(c.panelSelected.subtitle, second);

      c.pickTrack(SubtitleTrack.no());
      await _settle();
      c.pickTrack(c.panelTracks.subtitle.last);
      await _settle();
      expect(engine.picks.last.uri, isFalse);
      expect(c.panelSelected.subtitle, second);
      expect(titles(), all);
    });

    test('a picked file survives switching the stream source', () async {
      await start([
        {'id': 'a', 'label': 'Tamil', 'language': 'ta'},
      ]);
      c.pickTrack(c.panelTracks.subtitle.last);
      await _settle();
      await c.switchStream(worker: false);
      engine.load();
      await _settle();
      expect(engine.picks.last.id, contains('v=2'));
      expect(c.panelSelected.subtitle.title, 'Tamil (added)');
    });

    test('a file picked on this phone shows straight away', () async {
      await start([]);
      c.addLocalSubtitle(const ExternalSubtitle(label: 'Mine', text: _srt));
      await _settle();
      expect(engine.picks.single.data, isTrue);
      expect(titles(), ['English', 'Mine (added)']);
    });
  });

  test('an uploaded file is listed once after the stream reopens', () async {
    final engine = _Engine();
    final worker = _Worker();
    final c = PlayerController(
      engine: engine,
      api: _client(worker),
      item: _movie,
    )..start();
    addTearDown(c.dispose);
    await _until(() => engine.isPlaying);
    engine.load();
    engine.pos.add(const Duration(seconds: 50));
    await _settle();
    const sub = ExternalSubtitle(label: 'Tamil', language: 'ta', text: _srt);
    c.addLocalSubtitle(sub);
    await _client(worker).uploadSubtitle('m1', sub);
    c.markSubtitleUploaded(sub);
    await c.switchStream(worker: false);
    engine.load();
    await _settle();
    expect(
      c.panelTracks.subtitle.where((t) => t.title == 'Tamil (added)'),
      hasLength(1),
    );
    expect(c.panelTracks.subtitle.last.title, 'Tamil (added)');
    expect(c.panelSelected.subtitle.title, 'Tamil (added)');
    expect(engine.picks.last.uri, isTrue);
  });

  Future<(_Engine, _Worker)> pumpPlayer(
    WidgetTester tester, {
    required bool isTv,
    _Worker? worker,
  }) async {
    final engine = _Engine();
    final w = worker ?? _Worker();
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceFormFactorProvider.overrideWithValue(
            AsyncData(DeviceFormFactor(
              isTv: isTv,
              deviceName: 'Test',
              hasLeanbackFeature: isTv,
            )),
          ),
          tvApiClientProvider.overrideWithValue(_client(w)),
          adminApiClientProvider.overrideWithValue(_client(w)),
          playbackEngineFactoryProvider.overrideWithValue(() => engine),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: const PlayerScreen(item: _movie),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    engine.load();
    await tester.pump();
    await tester.pump();
    return (engine, w);
  }

  Future<void> addFromPanel(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.harish.homeflix/files'),
      (call) async => {'name': 'Movie.ta.srt', 'bytes': bytes(_srt)},
    );
    await tester.tap(find.byKey(const Key('player_audio_subs')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('panel_tab_subtitles')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('panel_add_subtitle')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('phone player: add a file, see it, and save it for TVs',
      (tester) async {
    final (engine, worker) = await pumpPlayer(tester, isTv: false);
    await addFromPanel(tester);
    expect(engine.picks.single.title, 'Tamil (added)');
    expect(engine.isPlaying, isTrue);
    expect(worker.uploads, [_srt]);
    expect(find.text('Saved for your other devices'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('phone player: an old Worker still shows the file here',
      (tester) async {
    final (engine, _) = await pumpPlayer(
      tester,
      isTv: false,
      worker: _Worker(supportsSubtitles: false),
    );
    await addFromPanel(tester);
    expect(engine.picks, hasLength(1));
    expect(find.textContaining('Worker needs an update'), findsOneWidget);
    await close(tester);
  });

  testWidgets('library sheet: add, then delete after confirming',
      (tester) async {
    final worker = _Worker();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminApiClientProvider.overrideWithValue(_client(worker))],
        child: MaterialApp(
          theme: HomeflixTheme.dark(),
          home: Scaffold(
            body: SubtitlesSheet(
              item: _movie,
              pickFile: () async =>
                  const ExternalSubtitle(label: 'Tamil', text: _srt),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('No subtitle files yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('subtitle_add')));
    await tester.pumpAndSettle();
    expect(find.text('Tamil'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete Tamil'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(worker.saved, isEmpty);
    expect(find.text('Tamil'), findsNothing);
  });
}
