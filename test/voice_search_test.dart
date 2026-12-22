import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/api_client.dart';
import 'package:homeflix/core/providers.dart';
import 'package:homeflix/core/theme.dart';
import 'package:homeflix/mobile/mobile_search_screen.dart';
import 'package:homeflix/tv/tv_search_screen.dart';

class _Items implements HttpClientAdapter {
  final queries = <String?>[];
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    if (o.path == '/items') queries.add(o.queryParameters['q'] as String?);
    return ResponseBody.fromString(jsonEncode({'items': <Object>[]}), 200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        });
  }
}

void main() {
  const channel = MethodChannel('com.harish.homeflix/voice');
  late _Items items;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    required bool available,
    Future<String?> Function()? listen,
  }) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'available') return available;
      if (call.method == 'listen') return listen!();
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    items = _Items();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvApiClientProvider.overrideWithValue(
            HomeflixApiClient(
              baseUrl: 'https://w.test',
              dio: Dio(BaseOptions(baseUrl: 'https://w.test'))
                ..httpClientAdapter = items,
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
    await tester.pumpAndSettle();
  }

  testWidgets('TV: Speak is reached with the D-pad and searches',
      (tester) async {
    await pump(
      tester,
      const TvSearchScreen(),
      available: true,
      listen: () async => 'interstellar',
    );
    for (var i = 0; i < 6; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(
      FocusManager.instance.primaryFocus!.debugLabel,
      'search_key_voice',
    );
    await press(tester, LogicalKeyboardKey.select);
    expect(items.queries.last, 'interstellar');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(
      FocusManager.instance.primaryFocus!.debugLabel,
      'search_key_keyboard',
    );
  });

  testWidgets('TV: no Speak key without speech recognition', (tester) async {
    await pump(tester, const TvSearchScreen(), available: false);
    expect(find.byKey(const Key('search_key_voice')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: speech fills the search, a problem is explained',
      (tester) async {
    var fail = true;
    await pump(
      tester,
      const MobileSearchScreen(),
      available: true,
      listen: () async => fail
          ? throw PlatformException(code: 'VOICE', message: 'Try again.')
          : 'dune',
    );
    await tester.tap(find.byKey(const Key('voice_search')));
    await tester.pumpAndSettle();
    expect(find.text('Try again.'), findsOneWidget);
    fail = false;
    await tester.tap(find.byKey(const Key('voice_search')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'dune'), findsOneWidget);
    expect(items.queries.last, 'dune');
  });
}
