import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/updater.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channel = MethodChannel('com.harish.homeflix/updater');
const _apk = {
  'name': 'app.apk',
  'size': 4,
  'browser_download_url': 'https://github.com/x/y/app.apk',
};

void main() {
  late Directory dir;
  late List<String> calls;
  late bool needsPermission;
  late int badChecksums;
  late int downloads;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('updater_test');
    calls = [];
    needsPermission = false;
    badChecksums = 0;
    downloads = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'getUpdateDir':
          return dir.path;
        case 'needsInstallPermission':
          return needsPermission;
        case 'installApk':
          final file = File((call.arguments as Map)['path'] as String);
          if (badChecksums > 0) {
            badChecksums--;
            file.deleteSync();
            throw PlatformException(code: 'CHECKSUM_ERROR', message: 'Damaged');
          }
          calls.add('install ${file.readAsBytesSync().length}');
          return true;
      }
      return null;
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> settle(WidgetTester tester, {bool Function()? done}) async {
    // Real file work can be slow on a busy computer, so wait on for the end.
    for (var i = 0; i < 25 || (i < 200 && done?.call() == false); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
      await tester.pump(i < 25 ? const Duration(milliseconds: 60) : null);
    }
  }

  Future<void> update(WidgetTester tester, {String tag = 'v2.0.0'}) async {
    late BuildContext context;
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      http.runWithClient(
        () => unawaited(
          Updater.install(context, tag, _apk, isTv: true)
              .whenComplete(() => done = true),
        ),
        () => MockClient((_) async {
          downloads++;
          return http.Response.bytes([1, 2, 3, 4], 200);
        }),
      );
    });
    await settle(tester, done: () => done);
  }

  testWidgets('a finished download is reused instead of fetched again',
      (tester) async {
    await update(tester);
    await update(tester);
    expect(downloads, 1);
    expect(calls, ['install 4', 'install 4']);
    expect(find.text('Updating HomeFlix'), findsNothing);
  });

  testWidgets('explains the permission once, then hands over to Android',
      (tester) async {
    needsPermission = true;
    await update(tester);
    expect(calls, isEmpty);
    expect(find.textContaining('turn on HomeFlix'), findsOneWidget);
    // The primary button has D-pad focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(calls, ['install 4']);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('choosing Later keeps the download for next time',
      (tester) async {
    needsPermission = true;
    await update(tester);
    await tester.tap(find.text('Later'));
    await settle(tester);
    expect(calls, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);

    needsPermission = false;
    await update(tester);
    expect(downloads, 1);
    expect(calls, ['install 4']);
  });

  testWidgets('a damaged saved file is downloaded again', (tester) async {
    await update(tester);
    badChecksums = 1;
    await update(tester);
    expect(downloads, 2);
    expect(calls, ['install 4', 'install 4']);
  });

  testWidgets('a newer version replaces the old download', (tester) async {
    await update(tester);
    await update(tester, tag: 'v2.1.0');
    expect(downloads, 2);
    expect(
      dir.listSync().map((f) => f.uri.pathSegments.last),
      ['homeflix-v2.1.0.apk'],
    );
  });
}
