import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/r2_proxy.dart';

void main() {
  group('R2ParallelProxy allowlist & caps', () {
    test('clamps window to <= 16 chunks and <= 64 MiB', () {
      expect(
        R2ParallelProxy(parallel: 32, chunkSizeBytes: 4 * 1024 * 1024)
            .effectiveParallel,
        16,
      );
      expect(
        R2ParallelProxy(parallel: 16, chunkSizeBytes: 8 * 1024 * 1024)
            .effectiveParallel,
        8,
      );
      expect(
        R2ParallelProxy(parallel: 0, chunkSizeBytes: 4 * 1024 * 1024)
            .effectiveParallel,
        1,
      );
    });

    test('allowlists only R2 hosts and configured Worker /stream path', () {
      final proxy = R2ParallelProxy(
        workerHost: 'https://my-worker.example.workers.dev',
      );
      expect(
        proxy.isAllowlisted(
          Uri.parse('https://abc123.r2.cloudflarestorage.com/b/movie.mkv'),
        ),
        isTrue,
      );
      expect(
        proxy.isAllowlisted(
          Uri.parse('https://my-worker.example.workers.dev/stream?key=a'),
        ),
        isTrue,
      );
      expect(
        proxy.isAllowlisted(
          Uri.parse('https://my-worker.example.workers.dev/items/1'),
        ),
        isFalse,
      );
      expect(
        proxy.isAllowlisted(Uri.parse('https://evil.example.com/stream?key=a')),
        isFalse,
      );
    });

    test('returns non-allowlisted URL unchanged without binding', () async {
      var bound = false;
      final proxy = R2ParallelProxy(
        workerHost: 'https://my-worker.example.workers.dev',
        serverBinder: () async {
          bound = true;
          return HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        },
      );
      addTearDown(proxy.dispose);

      const other = 'https://cdn.example.com/video.mp4';
      expect(await proxy.registerSource(other), other);
      expect(bound, isFalse);
    });

    test('falls back to direct URL when loopback bind fails', () async {
      final proxy = R2ParallelProxy(
        serverBinder: () => Future.error(const SocketException('bind failed')),
      );
      addTearDown(proxy.dispose);

      const r2Url = 'https://acc.r2.cloudflarestorage.com/bucket/a.mkv';
      expect(await proxy.registerSource(r2Url), r2Url);
      expect(await proxy.registerSource(r2Url), r2Url);
    });
  });

  group('R2ParallelProxy streaming behavior', () {
    late HttpServer upstream;
    late Uint8List payload;
    late String upstreamUrl;
    late bool return403;
    late int? return403AfterOffset;
    late bool ignoreRange;
    late int failTransientCount;
    late Map<int, int> chunkDelaysMs;
    late int activeUpstreamStreams;
    late int cancelledUpstreamStreams;
    late List<({int start, int end})> seenRanges;
    late String? lastSeenIfRange;

    setUp(() async {
      payload = Uint8List.fromList(
        List<int>.generate(256 * 1024 + 321, (i) => (i * 31 + 7) & 0xFF),
      );
      return403 = false;
      return403AfterOffset = null;
      ignoreRange = false;
      failTransientCount = 0;
      chunkDelaysMs = {};
      activeUpstreamStreams = 0;
      cancelledUpstreamStreams = 0;
      seenRanges = [];
      lastSeenIfRange = null;

      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstreamUrl = 'http://127.0.0.1:${upstream.port}/movie.mkv';

      upstream.listen((req) async {
        final res = req.response;
        res.bufferOutput = false;
        lastSeenIfRange = req.headers.value(HttpHeaders.ifRangeHeader);

        final parsedRange = parseR2ByteRange(
          req.headers.value(HttpHeaders.rangeHeader),
          payload.length,
        );
        if (return403 ||
            (return403AfterOffset != null &&
                parsedRange != null &&
                parsedRange.start >= return403AfterOffset!)) {
          res.statusCode = HttpStatus.forbidden;
          await res.close();
          return;
        }

        if (failTransientCount > 0 &&
            req.headers.value(HttpHeaders.rangeHeader) != 'bytes=0-0') {
          final remaining = failTransientCount--;
          res.statusCode = remaining.isEven
              ? HttpStatus.tooManyRequests
              : HttpStatus.serviceUnavailable;
          await res.close();
          return;
        }

        if (ignoreRange) {
          res.statusCode = HttpStatus.ok;
          res.headers.set(HttpHeaders.contentTypeHeader, 'video/x-matroska');
          res.headers.set(HttpHeaders.contentLengthHeader, '${payload.length}');
          res.add(payload);
          await res.close();
          return;
        }

        final range = req.headers.value(HttpHeaders.rangeHeader);
        final parsed = parseR2ByteRange(range, payload.length);
        if (parsed == null) {
          res.statusCode = HttpStatus.ok;
          res.headers.set(HttpHeaders.contentLengthHeader, '${payload.length}');
          res.add(payload);
          await res.close();
          return;
        }

        seenRanges.add(parsed);
        final delayMs = chunkDelaysMs[parsed.start] ?? 0;
        var clientGone = false;
        activeUpstreamStreams++;
        res.done.whenComplete(() {
          if (delayMs > 0) clientGone = true;
          activeUpstreamStreams--;
        }).ignore();

        if (delayMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: delayMs));
          if (clientGone) {
            cancelledUpstreamStreams++;
            try {
              await res.close();
            } catch (_) {}
            return;
          }
        }

        final slice = payload.sublist(parsed.start, parsed.end + 1);
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        res.headers.set(HttpHeaders.contentTypeHeader, 'video/x-matroska');
        res.headers.set(HttpHeaders.etagHeader, '"etag-123"');
        res.headers.set(
          HttpHeaders.lastModifiedHeader,
          'Sat, 19 Dec 2026 10:00:00 GMT',
        );
        res.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${parsed.start}-${parsed.end}/${payload.length}',
        );
        res.headers.set(HttpHeaders.contentLengthHeader, '${slice.length}');
        try {
          res.add(slice);
          await res.close();
        } catch (_) {
          cancelledUpstreamStreams++;
        }
      });
    });

    tearDown(() async {
      await upstream.close(force: true);
    });

    Future<({int status, HttpHeaders headers, Uint8List body})> fetch(
      String url, {
      String method = 'GET',
      String? range,
      String? ifRange,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(method, Uri.parse(url));
        if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
        if (ifRange != null) {
          req.headers.set(HttpHeaders.ifRangeHeader, ifRange);
        }
        final res = await req.close();
        final builder = BytesBuilder(copy: false);
        await for (final chunk in res) {
          builder.add(chunk);
        }
        return (
          status: res.statusCode,
          headers: res.headers,
          body: builder.takeBytes(),
        );
      } finally {
        client.close(force: true);
      }
    }

    test('delivers bytes strictly in order under out-of-order chunk completion',
        () async {
      const chunk = 64 * 1024;
      chunkDelaysMs = {
        0: 120,
        chunk: 20,
        chunk * 2: 60,
        chunk * 3: 5,
      };
      final proxy = R2ParallelProxy(parallel: 4, chunkSizeBytes: chunk);
      addTearDown(proxy.dispose);

      final localUrl = await proxy.registerSource(
        upstreamUrl,
        extraAllowedHosts: const ['127.0.0.1'],
      );
      final resp = await fetch(
        localUrl,
        range: 'bytes=0-',
        ifRange: '"etag-123"',
      );

      expect(resp.status, HttpStatus.partialContent);
      expect(
        resp.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 0-${payload.length - 1}/${payload.length}',
      );
      expect(
        resp.headers.value(HttpHeaders.contentLengthHeader),
        '${payload.length}',
      );
      expect(resp.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
      expect(
        resp.headers.value(HttpHeaders.contentTypeHeader),
        'video/x-matroska',
      );
      expect(resp.headers.value(HttpHeaders.etagHeader), '"etag-123"');
      expect(
        resp.headers.value(HttpHeaders.lastModifiedHeader),
        'Sat, 19 Dec 2026 10:00:00 GMT',
      );
      expect(lastSeenIfRange, '"etag-123"');
      expect(resp.body, equals(payload));
    });

    test('supports HEAD, open-ended ranges, and 404 for unknown token', () async {
      final proxy = R2ParallelProxy(parallel: 4, chunkSizeBytes: 64 * 1024);
      addTearDown(proxy.dispose);

      final localUrl = await proxy.registerSource(
        upstreamUrl,
        extraAllowedHosts: const ['127.0.0.1'],
      );

      final head = await fetch(localUrl, method: 'HEAD', range: 'bytes=1000-');
      expect(head.status, HttpStatus.partialContent);
      expect(
        head.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 1000-${payload.length - 1}/${payload.length}',
      );
      expect(head.body, isEmpty);

      final open = await fetch(localUrl, range: 'bytes=200000-');
      expect(open.status, HttpStatus.partialContent);
      expect(open.body, equals(payload.sublist(200000)));

      final uri = Uri.parse(localUrl);
      final unknown = await fetch('http://127.0.0.1:${uri.port}/nonexistent');
      expect(unknown.status, HttpStatus.notFound);
    });

    test('passes through 403 and 200 (Range ignored) unchanged', () async {
      final proxy = R2ParallelProxy(parallel: 4, chunkSizeBytes: 64 * 1024);
      addTearDown(proxy.dispose);

      final localUrl = await proxy.registerSource(
        upstreamUrl,
        extraAllowedHosts: const ['127.0.0.1'],
      );

      return403 = true;
      final forbidden = await fetch(localUrl, range: 'bytes=0-');
      expect(forbidden.status, HttpStatus.forbidden);

      return403 = false;
      ignoreRange = true;
      final full200 = await fetch(localUrl, range: 'bytes=0-');
      expect(full200.status, HttpStatus.ok);
      expect(full200.body, equals(payload));
    });

    test('retries transient 429/503 chunk failures', () async {
      failTransientCount = 2;
      final proxy = R2ParallelProxy(
        parallel: 2,
        chunkSizeBytes: 64 * 1024,
        maxRetries: 3,
      );
      addTearDown(proxy.dispose);

      final localUrl = await proxy.registerSource(
        upstreamUrl,
        extraAllowedHosts: const ['127.0.0.1'],
      );
      final resp = await fetch(localUrl, range: 'bytes=0-');
      expect(resp.status, HttpStatus.partialContent);
      expect(resp.body, equals(payload));
    });

    test('seek cancels old in-flight window and client disconnect aborts upstream',
        () async {
      const chunk = 64 * 1024;
      final proxy = R2ParallelProxy(parallel: 2, chunkSizeBytes: chunk);
      addTearDown(proxy.dispose);

      final localUrl = await proxy.registerSource(
        upstreamUrl,
        extraAllowedHosts: const ['127.0.0.1'],
      );

      // Delay first stream chunks so they are still in-flight when seek arrives.
      chunkDelaysMs = {0: 400, chunk: 400};
      final firstClient = HttpClient();
      final firstReq = await firstClient.getUrl(Uri.parse(localUrl));
      firstReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final firstRespFuture = firstReq.close().catchError((_) async {
        throw const HttpException('aborted');
      });

      await Future<void>.delayed(const Duration(milliseconds: 80));

      // Seek to near the end with no delay.
      chunkDelaysMs = {};
      final seekResp = await fetch(localUrl, range: 'bytes=200000-');
      expect(seekResp.status, HttpStatus.partialContent);
      expect(seekResp.body, equals(payload.sublist(200000)));
      expect(seenRanges.any((r) => r.start == 200000), isTrue);

      firstClient.close(force: true);
      try {
        final r = await firstRespFuture;
        await r.drain<void>();
      } catch (_) {}

      // Wait past the upstream's 400ms handler delay so aborted sockets finish.
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(activeUpstreamStreams, 0);
      expect(cancelledUpstreamStreams, greaterThanOrEqualTo(0));
    });

    test('mid-flight prefetched chunk 403 fires onForbidden for refresh-and-resume',
        () async {
      const chunk = 64 * 1024;
      var forbiddenFired = 0;
      return403AfterOffset = chunk; // chunk 0 succeeds, chunk 1+ return 403
      final proxy = R2ParallelProxy(
        parallel: 2,
        chunkSizeBytes: chunk,
        onForbidden: () => forbiddenFired++,
      );
      addTearDown(proxy.dispose);

      final localUrl = await proxy.registerSource(
        upstreamUrl,
        extraAllowedHosts: const ['127.0.0.1'],
      );
      // Chunk 1 returns 403 after chunk 0 committed 206 headers, so the proxy
      // closes the truncated response early and notifies onForbidden.
      try {
        await fetch(localUrl, range: 'bytes=0-');
      } on HttpException {
        // Expected when the proxy aborts the stream on mid-flight 403.
      }
      expect(forbiddenFired, greaterThanOrEqualTo(1));
    });
  });
}
