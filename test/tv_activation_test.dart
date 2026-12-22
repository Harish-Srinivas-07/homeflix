import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/storage.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/tv/tv_home_screen.dart';
import 'package:homeflix/tv/tv_pairing_screen.dart';

class _Storage extends SecureStorageService {
  _Storage(this.url, this.token);
  String url;
  String? token;

  @override
  Future<TvCredentials> readTvCredentials() async =>
      TvCredentials(workerUrl: url, deviceToken: token);
  @override
  Future<void> saveTvWorkerUrl(String workerUrl) async => url = workerUrl;
  @override
  Future<void> saveTvCredentials({
    required String workerUrl,
    required String deviceToken,
    String? deviceId,
  }) async =>
      token = deviceToken;
  @override
  Future<void> clearTvCredentials() async => token = null;
}

/// Each code lives 10 minutes on the test clock, like the real Worker's.
class _Worker implements HttpClientAdapter {
  _Worker(this.now);
  final DateTime Function() now;
  final calls = <String>[];
  var _codes = 0;
  late DateTime _issued;
  bool approved = false;
  bool dropNextApproval = false;
  (int, Object)? itemsReply;

  int count(String path) => calls.where((c) => c == path).length;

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
    calls.add(o.path);
    switch (o.path) {
      case '/pair/start':
        _issued = now();
        return json({'code': '10000${++_codes}', 'poll_id': 'p$_codes'});
      case '/pair/poll':
        if (now().difference(_issued) > const Duration(minutes: 10)) {
          return json({'error': 'Expired', 'code': 'pair_expired'}, 404);
        }
        if (!approved) return json({'status': 'pending'});
        if (dropNextApproval) {
          dropNextApproval = false;
          throw DioException.connectionError(
            requestOptions: o,
            reason: 'Wi-Fi dropped',
          );
        }
        return json({
          'status': 'approved',
          'device_token': 'tok',
          'device_id': 'd1',
        });
      case '/items':
        final reply = itemsReply!;
        return json(reply.$2, reply.$1);
    }
    return json({'items': <Object>[], 'ok': true});
  }
}

void main() {
  late _Storage storage;
  late _Worker worker;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    String? token,
    (int, Object)? items,
  }) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    storage = _Storage('https://old.test', token);
    worker = _Worker(() => tester.binding.clock.now())..itemsReply = items;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageProvider.overrideWithValue(storage),
          tvApiClientProvider.overrideWithValue(
            HomeflixApiClient(
              baseUrl: 'https://old.test',
              dio: Dio(BaseOptions(baseUrl: 'https://old.test'))
                ..httpClientAdapter = worker,
              deviceToken: token,
            ),
          ),
        ],
        child: MaterialApp(
          theme: HomeflixTheme.dark(isTv: true),
          builder: Dpad.wrap(),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('an approval lost on the way is delivered by the next poll',
      (tester) async {
    await pump(tester, const TvPairingScreen());
    expect(find.text('100 001'), findsOneWidget);
    worker
      ..approved = true
      ..dropNextApproval = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(storage.token, isNull);
    expect(worker.count('/pair/ack'), 0);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(storage.token, 'tok');
    expect(worker.count('/pair/start'), 1);
    expect(worker.count('/pair/ack'), 1);
    // Nothing polls once paired.
    final polls = worker.count('/pair/poll');
    await tester.pump(const Duration(minutes: 1));
    expect(worker.count('/pair/poll'), polls);
  });

  testWidgets('a TV left on the pairing screen stops polling, then resumes',
      (tester) async {
    await pump(tester, const TvPairingScreen());
    for (var s = 0; s < 40 * 60; s += 2) {
      await tester.pump(const Duration(seconds: 2));
    }
    expect(worker.count('/pair/start'), 3);
    final polls = worker.count('/pair/poll');
    expect(polls, lessThan(520));
    expect(find.textContaining('This code expired'), findsOneWidget);
    await tester.pump(const Duration(hours: 5));
    expect(worker.count('/pair/poll'), polls);

    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('100 004'), findsOneWidget);
  });

  testWidgets('Change server and back again with the D-pad', (tester) async {
    await pump(tester, const TvPairingScreen());
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('Connect your server'), findsOneWidget);
    expect(find.text('Back to pairing'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('Pair this TV'), findsOneWidget);
    expect(find.text('100 002'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a firewall 403 or 401 keeps the TV paired', (tester) async {
    for (final status in [403, 401]) {
      await pump(
        tester,
        const TvHomeScreen(),
        token: 'tok',
        items: (status, {'message': 'Blocked'}),
      );
      expect(storage.token, 'tok');
      expect(find.text('Retry'), findsOneWidget);
      expect(
        find.text('Your server replied with an error (HTTP $status).'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a revoked TV is signed out', (tester) async {
    await pump(
      tester,
      const TvHomeScreen(),
      token: 'tok',
      items: (401, {'error': 'Revoked', 'code': 'device_unauthorized'}),
    );
    expect(storage.token, isNull);
  });

  testWidgets('a paired TV can leave a dead server, after confirming',
      (tester) async {
    await pump(
      tester,
      const TvHomeScreen(),
      token: 'tok',
      items: (530, {'error': 'Origin gone'}),
    );
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('Disconnect this TV?'), findsOneWidget);
    // Cancel has focus first.
    await press(tester, LogicalKeyboardKey.select);
    expect(storage.token, 'tok');

    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Change server'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    expect(storage.token, isNull);
  });

  test('a new server never receives the old token', () async {
    final storage = _Storage('https://old.test', 'tok');
    final container = ProviderContainer(
      overrides: [secureStorageProvider.overrideWithValue(storage)],
    );
    addTearDown(container.dispose);
    await container.read(tvCredentialsProvider.future);
    final notifier = container.read(tvCredentialsProvider.notifier);
    await notifier.setWorkerUrl('https://old.test/');
    expect(container.read(tvCredentialsProvider).value!.deviceToken, 'tok');
    await notifier.setWorkerUrl('https://new.test');
    expect(container.read(tvCredentialsProvider).value!.deviceToken, isNull);
    expect(storage.token, isNull);
  });
}
