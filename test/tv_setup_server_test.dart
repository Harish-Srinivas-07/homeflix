import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/config.dart';
import 'package:homeflix/tv/tv_setup_server.dart';

void main() {
  test('AppConfig.isConfiguredWorkerUrl rejects empty and placeholder values', () {
    expect(AppConfig.isConfiguredWorkerUrl(''), isFalse);
    expect(
      AppConfig.isConfiguredWorkerUrl(
        'https://homeflix-worker.your-subdomain.workers.dev',
      ),
      isFalse,
    );
    expect(AppConfig.isConfiguredWorkerUrl('REPLACE_WITH_URL'), isFalse);
    expect(AppConfig.isConfiguredWorkerUrl('ftp://example.com'), isFalse);
    expect(
      AppConfig.isConfiguredWorkerUrl('https://homeflix-worker.demo.workers.dev/'),
      isTrue,
    );
  });

  test('TvSetupServer.parseSetupQr only allows private LAN HTTP URLs with token', () {
    final ok = TvSetupServer.parseSetupQr('http://192.168.1.42:8765/?t=abc123');
    expect(ok, isNotNull);
    expect(ok!.endpoint.toString(), 'http://192.168.1.42:8765/setup');
    expect(ok.token, 'abc123');

    expect(
      TvSetupServer.parseSetupQr('http://10.0.0.9:5000/?t=xyz')?.endpoint.toString(),
      'http://10.0.0.9:5000/setup',
    );
    expect(
      TvSetupServer.parseSetupQr('http://172.16.4.5:5000/?t=xyz')?.endpoint.toString(),
      'http://172.16.4.5:5000/setup',
    );
    expect(
      TvSetupServer.parseSetupQr('http://127.0.0.1:8080/?t=xyz')?.endpoint.toString(),
      'http://127.0.0.1:8080/setup',
    );

    // Reject external hosts, HTTPS, non-root paths, and missing token
    expect(TvSetupServer.parseSetupQr('http://evil.example.com:8765/?t=abc'), isNull);
    expect(TvSetupServer.parseSetupQr('https://192.168.1.42:8765/?t=abc'), isNull);
    expect(TvSetupServer.parseSetupQr('http://192.168.1.42:8765/other?t=abc'), isNull);
    expect(TvSetupServer.parseSetupQr('http://192.168.1.42:8765/'), isNull);
    expect(TvSetupServer.parseSetupQr('{"code":"123456"}'), isNull);
  });

  test('TvSetupServer serves form, enforces token & health check, then closes', () async {
    final configured = <String>[];
    final configuredDone = Completer<String>();
    final server = await TvSetupServer.start(
      bindAddress: InternetAddress.loopbackIPv4,
      displayHost: '127.0.0.1',
      onConfigured: (url) {
        configured.add(url);
        if (!configuredDone.isCompleted) configuredDone.complete(url);
      },
      healthChecker: (url) async =>
          url == 'https://my-worker.example.workers.dev',
    );
    addTearDown(server.stop);

    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    // 1. Wrong token on GET -> 403
    final badGet = await (await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/?t=wrong'),
    ))
        .close();
    expect(badGet.statusCode, HttpStatus.forbidden);
    await badGet.drain<void>();

    // 2. Valid token on GET -> 200 HTML form
    final okGet = await (await client.getUrl(Uri.parse(server.setupUrl))).close();
    expect(okGet.statusCode, HttpStatus.ok);
    final html = await okGet.transform(utf8.decoder).join();
    expect(html, contains('Connect this TV'));
    expect(html, contains(server.token));

    // 3. Invalid token on POST -> 403
    Future<HttpClientResponse> postJson(Map<String, dynamic> payload) async {
      final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/setup'),
      );
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(payload));
      return req.close();
    }

    final badPost = await postJson({
      'token': 'nope',
      'worker_url': 'https://my-worker.example.workers.dev',
    });
    expect(badPost.statusCode, HttpStatus.forbidden);
    await badPost.drain<void>();

    // 4. Placeholder URL -> 400
    final placeholderPost = await postJson({
      'token': server.token,
      'worker_url': 'https://homeflix-worker.your-subdomain.workers.dev',
    });
    expect(placeholderPost.statusCode, HttpStatus.badRequest);
    await placeholderPost.drain<void>();

    // 5. Unhealthy Worker URL -> 400
    final unhealthyPost = await postJson({
      'token': server.token,
      'worker_url': 'https://other.example.workers.dev',
    });
    expect(unhealthyPost.statusCode, HttpStatus.badRequest);
    await unhealthyPost.drain<void>();
    expect(configured, isEmpty);

    // 6. Valid healthy Worker URL -> 200, callback fires once, server closes
    final okPost = await postJson({
      'token': server.token,
      'worker_url': 'https://my-worker.example.workers.dev///',
    });
    expect(okPost.statusCode, HttpStatus.ok);
    final body = jsonDecode(await okPost.transform(utf8.decoder).join())
        as Map<String, dynamic>;
    expect(body['ok'], isTrue);
    expect(body['worker_url'], 'https://my-worker.example.workers.dev');
    expect(
      await configuredDone.future.timeout(const Duration(seconds: 2)),
      'https://my-worker.example.workers.dev',
    );
    expect(configured, ['https://my-worker.example.workers.dev']);
  });
}
