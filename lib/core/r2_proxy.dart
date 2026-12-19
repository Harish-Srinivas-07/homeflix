import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Parses an HTTP `Range: bytes=start-end` header into inclusive byte bounds.
({int start, int end})? parseR2ByteRange(String? header, int totalSize) {
  if (header == null || header.trim().isEmpty || totalSize <= 0) return null;
  final match = RegExp(r'^bytes=(\d*)-(\d*)$', caseSensitive: false)
      .firstMatch(header.trim());
  if (match == null) return null;
  final rawStart = match.group(1) ?? '';
  final rawEnd = match.group(2) ?? '';
  if (rawStart.isEmpty && rawEnd.isEmpty) return null;

  if (rawStart.isEmpty) {
    final suffix = int.tryParse(rawEnd);
    if (suffix == null || suffix <= 0) return null;
    final start = max(0, totalSize - suffix);
    return (start: start, end: totalSize - 1);
  }

  final start = int.tryParse(rawStart);
  final end = rawEnd.isEmpty ? totalSize - 1 : int.tryParse(rawEnd);
  if (start == null || end == null) return null;
  if (start < 0 || start >= totalSize || end < start) return null;
  return (start: start, end: min(end, totalSize - 1));
}

/// Extracts total object size from `Content-Range: bytes x-y/TOTAL`.
int? parseR2ContentRangeTotal(String? header) {
  if (header == null) return null;
  final match = RegExp(r'/(\d+)\s*$').firstMatch(header.trim());
  if (match == null) return null;
  final total = int.tryParse(match.group(1)!);
  return (total != null && total > 0) ? total : null;
}

class _CancelToken {
  bool _cancelled = false;
  final _callbacks = <void Function()>[];

  bool get isCancelled => _cancelled;

  void onCancel(void Function() cb) {
    if (_cancelled) {
      cb();
    } else {
      _callbacks.add(cb);
    }
  }

  void remove(void Function() cb) {
    _callbacks.remove(cb);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final cbs = List<void Function()>.of(_callbacks);
    _callbacks.clear();
    for (final cb in cbs) {
      try {
        cb();
      } catch (_) {}
    }
  }
}

class _SourceEntry {
  _SourceEntry(this.uri);

  final Uri uri;
  int? totalSize;
  String? contentType;
  String? eTag;
  String? lastModified;
}

class _ChunkResult {
  const _ChunkResult({
    required this.statusCode,
    this.bytes,
  });

  final int statusCode;
  final Uint8List? bytes;
}

typedef ProxyServerBinder = Future<HttpServer> Function();

/// Local `127.0.0.1` parallel-range proxy for R2 and Worker `/stream` URLs.
///
/// - Lazily binds to `127.0.0.1`, port `0`, closed on [dispose].
/// - Only proxies allowlisted hosts (`*.r2.cloudflarestorage.com` and the
///   configured Worker `/stream` host). All other URLs are returned unchanged.
/// - Unknown tokens return `404` (never an open proxy).
/// - Uses standard TLS with full hostname verification (no IP pinning, no
///   certificate bypass).
/// - Splits large reads into fixed chunks (default `4 MiB`), keeping at most
///   [parallel] chunks in flight (clamped to `<= 16` chunks and `<= 64 MiB`).
/// - Delivers bytes strictly in order with backpressure (`flush()`), no disk.
/// - A new `GET` request (seek) cancels the old in-flight window immediately;
///   client disconnect cancels upstream requests.
/// - Retries `429`/`5xx`/timeouts up to 3 times; passes `403` and `200`
///   responses straight through unchanged.
class R2ParallelProxy {
  R2ParallelProxy({
    this.parallel = 8,
    this.chunkSizeBytes = defaultChunkSizeBytes,
    this.maxInFlightChunks = defaultMaxInFlightChunks,
    this.maxInFlightBytes = defaultMaxInFlightBytes,
    this.maxRetries = 3,
    this.chunkTimeout = const Duration(seconds: 20),
    this.workerHost,
    this.onForbidden,
    HttpClient? httpClient,
    this._serverBinder,
  }) : _injectedClient = httpClient;

  static const int defaultChunkSizeBytes = 4 * 1024 * 1024; // 4 MiB
  static const int defaultMaxInFlightChunks = 16;
  static const int defaultMaxInFlightBytes = 64 * 1024 * 1024; // 64 MiB

  final int parallel;
  final int chunkSizeBytes;
  final int maxInFlightChunks;
  final int maxInFlightBytes;
  final int maxRetries;
  final Duration chunkTimeout;
  final String? workerHost;
  final VoidCallback? onForbidden;
  final HttpClient? _injectedClient;
  final ProxyServerBinder? _serverBinder;

  HttpServer? _server;
  HttpClient? _sharedClient;
  bool _bindFailedLogged = false;
  bool _disposed = false;
  final _sources = <String, _SourceEntry>{};
  _CancelToken? _activeGetCancel;

  /// Effective parallel window size, always `>= 1`, `<= maxInFlightChunks`,
  /// and with `effectiveParallel * chunkSizeBytes <= maxInFlightBytes`.
  int get effectiveParallel {
    final byteCap = max(1, maxInFlightBytes ~/ max(1, chunkSizeBytes));
    final cap = min(max(1, maxInFlightChunks), byteCap);
    return parallel.clamp(1, cap);
  }

  String? _normalizeHost(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim().toLowerCase();
    final parsed = Uri.tryParse(trimmed.contains('://') ? trimmed : 'https://$trimmed');
    if (parsed == null || parsed.host.isEmpty) return null;
    return parsed.host.toLowerCase();
  }

  /// Returns true only for `*.r2.cloudflarestorage.com` or the configured
  /// [workerHost] `/stream` endpoint (or exact [extraAllowedHosts] for tests).
  bool isAllowlisted(Uri uri, {Iterable<String> extraAllowedHosts = const []}) {
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (host.endsWith('.r2.cloudflarestorage.com')) return true;

    final normalizedWorker = _normalizeHost(workerHost);
    if (normalizedWorker != null &&
        host == normalizedWorker &&
        uri.path.replaceAll(RegExp(r'/+$'), '') == '/stream') {
      return true;
    }

    for (final extra in extraAllowedHosts) {
      final norm = _normalizeHost(extra);
      if (norm != null && host == norm) return true;
    }
    return false;
  }

  HttpClient _client() {
    if (_injectedClient != null) return _injectedClient;
    return _sharedClient ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = max(8, effectiveParallel + 2)
      ..autoUncompress = false;
  }

  static String _randomToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Registers [signedUrl] in memory and returns a loopback URL, or returns
  /// [signedUrl] unchanged if it is not allowlisted or the server cannot bind.
  Future<String> registerSource(
    String signedUrl, {
    Iterable<String> extraAllowedHosts = const [],
  }) async {
    if (_disposed) return signedUrl;
    final uri = Uri.tryParse(signedUrl);
    if (uri == null || !isAllowlisted(uri, extraAllowedHosts: extraAllowedHosts)) {
      return signedUrl;
    }

    if (_server == null) {
      try {
        final binder = _serverBinder ??
            () => HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        _server = await binder();
        unawaited(_serve(_server!));
      } catch (e) {
        if (!_bindFailedLogged) {
          _bindFailedLogged = true;
          debugPrint('[R2Proxy] failed to bind loopback server, using direct URL: $e');
        }
        return signedUrl;
      }
    }

    final token = _randomToken();
    _sources[token] = _SourceEntry(uri);
    // Keep map bounded to recent sources.
    while (_sources.length > 8) {
      _sources.remove(_sources.keys.first);
    }

    final hostLabel = uri.host.endsWith('.r2.cloudflarestorage.com')
        ? 'r2'
        : 'worker-stream';
    debugPrint(
      '[R2Proxy] registered source=$hostLabel parallel=$effectiveParallel '
      'chunkMiB=${(chunkSizeBytes / (1024 * 1024)).toStringAsFixed(1)}',
    );
    return 'http://127.0.0.1:${_server!.port}/$token';
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      if (_disposed) {
        req.response.statusCode = HttpStatus.serviceUnavailable;
        unawaited(_safeClose(req.response));
        break;
      }
      unawaited(_handleRequest(req));
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    res.bufferOutput = false;

    final token = req.uri.path.startsWith('/')
        ? req.uri.path.substring(1)
        : req.uri.path;
    final entry = _sources[token];
    if (entry == null) {
      res.statusCode = HttpStatus.notFound;
      await _safeClose(res);
      return;
    }

    final method = req.method.toUpperCase();
    if (method != 'GET' && method != 'HEAD') {
      res.statusCode = HttpStatus.methodNotAllowed;
      await _safeClose(res);
      return;
    }

    final ifRange = req.headers.value(HttpHeaders.ifRangeHeader);
    final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);

    // HEAD does not cancel an active GET window.
    if (method == 'HEAD') {
      await _handleHead(res, entry, rangeHeader, ifRange);
      return;
    }

    // Cancel any previous active GET window (seek behavior).
    _activeGetCancel?.cancel();
    final cancel = _CancelToken();
    _activeGetCancel = cancel;
    res.done.whenComplete(cancel.cancel).ignore();

    try {
      await _handleGet(res, entry, rangeHeader, ifRange, cancel);
    } finally {
      if (identical(_activeGetCancel, cancel)) {
        _activeGetCancel = null;
      }
      await _safeClose(res);
    }
  }

  void _copyMetaHeaders(
    HttpHeaders target, {
    String? contentType,
    String? eTag,
    String? lastModified,
    String? acceptRanges = 'bytes',
  }) {
    if (acceptRanges != null) {
      target.set(HttpHeaders.acceptRangesHeader, acceptRanges);
    }
    if (contentType != null && contentType.isNotEmpty) {
      target.set(HttpHeaders.contentTypeHeader, contentType);
    }
    if (eTag != null && eTag.isNotEmpty) {
      target.set(HttpHeaders.etagHeader, eTag);
    }
    if (lastModified != null && lastModified.isNotEmpty) {
      target.set(HttpHeaders.lastModifiedHeader, lastModified);
    }
  }

  Future<int?> _ensureMetadata(
    _SourceEntry entry,
    _CancelToken cancel, {
    String? ifRange,
  }) async {
    if (entry.totalSize != null) return entry.totalSize;

    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      if (cancel.isCancelled) return null;
      HttpClientRequest? upReq;
      try {
        upReq = await _client().getUrl(entry.uri).timeout(chunkTimeout);
        final activeReq = upReq;
        cancel.onCancel(() => activeReq.abort());
        upReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
        if (ifRange != null && ifRange.isNotEmpty) {
          upReq.headers.set(HttpHeaders.ifRangeHeader, ifRange);
        }
        final upRes = await upReq.close().timeout(chunkTimeout);
        await upRes.drain<void>();

        if (upRes.statusCode == HttpStatus.partialContent) {
          final total = parseR2ContentRangeTotal(
            upRes.headers.value(HttpHeaders.contentRangeHeader),
          );
          if (total != null) {
            entry.totalSize = total;
            entry.contentType = upRes.headers.value(HttpHeaders.contentTypeHeader);
            entry.eTag = upRes.headers.value(HttpHeaders.etagHeader);
            entry.lastModified =
                upRes.headers.value(HttpHeaders.lastModifiedHeader);
            return total;
          }
        }
        if (upRes.statusCode == HttpStatus.forbidden) {
          onForbidden?.call();
          return -HttpStatus.forbidden;
        }
        if (upRes.statusCode == HttpStatus.ok) {
          return -HttpStatus.ok;
        }
        if (upRes.statusCode == HttpStatus.notFound) {
          return -HttpStatus.notFound;
        }
        if (_isRetryableStatus(upRes.statusCode) && attempt < maxRetries) {
          await _backoff(attempt, cancel);
          continue;
        }
        return -upRes.statusCode;
      } catch (_) {
        upReq?.abort();
        if (cancel.isCancelled || attempt >= maxRetries) return null;
        await _backoff(attempt, cancel);
      }
    }
    return null;
  }

  Future<void> _handleHead(
    HttpResponse res,
    _SourceEntry entry,
    String? rangeHeader,
    String? ifRange,
  ) async {
    final cancel = _CancelToken();
    res.done.whenComplete(cancel.cancel).ignore();

    final meta = await _ensureMetadata(entry, cancel, ifRange: ifRange);
    if (meta == null) {
      res.statusCode = HttpStatus.badGateway;
      await _safeClose(res);
      return;
    }
    if (meta < 0) {
      res.statusCode = -meta;
      await _safeClose(res);
      return;
    }

    final totalSize = meta;
    _copyMetaHeaders(
      res.headers,
      contentType: entry.contentType,
      eTag: entry.eTag,
      lastModified: entry.lastModified,
    );

    if (rangeHeader != null && rangeHeader.trim().isNotEmpty) {
      final parsed = parseR2ByteRange(rangeHeader, totalSize);
      if (parsed == null) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalSize');
        await _safeClose(res);
        return;
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes ${parsed.start}-${parsed.end}/$totalSize',
      );
      res.headers.set(
        HttpHeaders.contentLengthHeader,
        '${parsed.end - parsed.start + 1}',
      );
    } else {
      res.statusCode = HttpStatus.ok;
      res.headers.set(HttpHeaders.contentLengthHeader, '$totalSize');
    }
    await _safeClose(res);
  }

  Future<void> _handleGet(
    HttpResponse res,
    _SourceEntry entry,
    String? rangeHeader,
    String? ifRange,
    _CancelToken cancel,
  ) async {
    final meta = await _ensureMetadata(entry, cancel, ifRange: ifRange);
    if (cancel.isCancelled) return;
    if (meta == null) {
      res.statusCode = HttpStatus.badGateway;
      return;
    }
    if (meta == -HttpStatus.ok) {
      // Upstream ignores Range: stream the 200 response directly.
      await _passThroughDirect(res, entry, rangeHeader, ifRange, cancel);
      return;
    }
    if (meta < 0) {
      res.statusCode = -meta;
      return;
    }

    final totalSize = meta;
    var start = 0;
    var end = totalSize - 1;
    var isPartial = false;

    if (rangeHeader != null && rangeHeader.trim().isNotEmpty) {
      final parsed = parseR2ByteRange(rangeHeader, totalSize);
      if (parsed == null) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalSize');
        return;
      }
      start = parsed.start;
      end = parsed.end;
      isPartial = true;
    }

    final totalLength = end - start + 1;
    final windowSize = effectiveParallel;
    final firstChunkEnd = min(end, start + chunkSizeBytes - 1);
    var nextOffset = firstChunkEnd + 1;
    final queue = <Future<_ChunkResult?>>[];

    void fillWindow() {
      // Reserve 1 slot while chunk 0 is actively streaming so total
      // in-flight requests never exceed windowSize.
      final maxQueued = max(0, windowSize - 1);
      while (!cancel.isCancelled &&
          queue.length < maxQueued &&
          nextOffset <= end) {
        final chunkStart = nextOffset;
        final chunkEnd = min(end, chunkStart + chunkSizeBytes - 1);
        nextOffset = chunkEnd + 1;
        queue.add(
          _fetchChunk(
            entry,
            chunkStart,
            chunkEnd,
            ifRange,
            cancel,
          ),
        );
      }
    }

    // Start prefetching chunks 1..N-1 in parallel immediately.
    fillWindow();

    // Stream chunk 0 byte-by-byte as packets arrive so libmpv never waits
    // for a full 4 MiB chunk before receiving the first byte (prevents
    // timeouts on slow per-connection links and makes MKV header seeks fast).
    final firstOk = await _streamFirstChunk(
      res,
      entry,
      start: start,
      chunkEnd: firstChunkEnd,
      totalEnd: end,
      totalSize: totalSize,
      totalLength: totalLength,
      isPartial: isPartial,
      ifRange: ifRange,
      cancel: cancel,
    );
    if (!firstOk || cancel.isCancelled) {
      cancel.cancel();
      return;
    }

    // Chunk 0 is done; allow full windowSize for remaining queued chunks.
    void fillFullWindow() {
      while (!cancel.isCancelled &&
          queue.length < windowSize &&
          nextOffset <= end) {
        final chunkStart = nextOffset;
        final chunkEnd = min(end, chunkStart + chunkSizeBytes - 1);
        nextOffset = chunkEnd + 1;
        queue.add(
          _fetchChunk(
            entry,
            chunkStart,
            chunkEnd,
            ifRange,
            cancel,
          ),
        );
      }
    }

    fillFullWindow();

    try {
      while (queue.isNotEmpty && !cancel.isCancelled) {
        final next = await queue.removeAt(0);
        if (cancel.isCancelled) break;
        if (next == null ||
            next.statusCode != HttpStatus.partialContent ||
            next.bytes == null) {
          if (next?.statusCode == HttpStatus.forbidden) {
            onForbidden?.call();
          }
          cancel.cancel();
          break;
        }
        res.add(next.bytes!);
        await res.flush();
        fillFullWindow();
      }
    } catch (_) {
      cancel.cancel();
    }
  }

  /// Streams the initial chunk `[start, chunkEnd]` immediately as bytes arrive.
  /// Returns `true` if all bytes of chunk 0 were flushed and streaming should
  /// continue with subsequent prefetched chunks.
  Future<bool> _streamFirstChunk(
    HttpResponse res,
    _SourceEntry entry, {
    required int start,
    required int chunkEnd,
    required int totalEnd,
    required int totalSize,
    required int totalLength,
    required bool isPartial,
    required String? ifRange,
    required _CancelToken cancel,
  }) async {
    var curOffset = start;
    var headersSent = false;

    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      if (cancel.isCancelled) return false;
      HttpClientRequest? upReq;
      StreamSubscription<List<int>>? sub;
      void Function()? abortReq;
      void Function()? abortSub;
      try {
        upReq = await _client().getUrl(entry.uri).timeout(chunkTimeout);
        final activeReq = upReq;
        abortReq = () => activeReq.abort();
        cancel.onCancel(abortReq);
        upReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$curOffset-$chunkEnd');
        if (ifRange != null && ifRange.isNotEmpty) {
          upReq.headers.set(HttpHeaders.ifRangeHeader, ifRange);
        }

        final upRes = await upReq.close().timeout(chunkTimeout);

        if (!headersSent) {
          if (upRes.statusCode == HttpStatus.forbidden ||
              upRes.statusCode == HttpStatus.notFound ||
              upRes.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
            await upRes.drain<void>();
            if (upRes.statusCode == HttpStatus.forbidden) {
              onForbidden?.call();
            }
            res.statusCode = upRes.statusCode;
            if (upRes.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
              res.headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes */$totalSize',
              );
            }
            return false;
          }
          if (upRes.statusCode == HttpStatus.ok) {
            cancel.cancel();
            await _pipeUpstreamResponse(
              res,
              upRes,
              upRes.headers,
              HttpStatus.ok,
            );
            return false;
          }
          if (_isRetryableStatus(upRes.statusCode)) {
            await upRes.drain<void>();
            if (attempt < maxRetries && !cancel.isCancelled) {
              await _backoff(attempt, cancel);
              continue;
            }
            res.statusCode = upRes.statusCode;
            return false;
          }
          if (upRes.statusCode != HttpStatus.partialContent) {
            await upRes.drain<void>();
            res.statusCode = upRes.statusCode;
            return false;
          }

          res.statusCode = isPartial ? HttpStatus.partialContent : HttpStatus.ok;
          _copyMetaHeaders(
            res.headers,
            contentType: entry.contentType,
            eTag: entry.eTag,
            lastModified: entry.lastModified,
          );
          if (isPartial) {
            res.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$totalEnd/$totalSize',
            );
          }
          res.headers.set(HttpHeaders.contentLengthHeader, '$totalLength');
          headersSent = true;
        } else if (upRes.statusCode != HttpStatus.partialContent) {
          await upRes.drain<void>();
          if (_isRetryableStatus(upRes.statusCode) &&
              attempt < maxRetries &&
              !cancel.isCancelled) {
            await _backoff(attempt, cancel);
            continue;
          }
          return false;
        }

        final done = Completer<void>();
        sub = upRes.timeout(chunkTimeout).listen(
          (data) {
            if (cancel.isCancelled) {
              sub?.cancel();
              if (!done.isCompleted) done.complete();
              return;
            }
            sub?.pause();
            try {
              res.add(data);
              curOffset += data.length;
              res.flush().then((_) {
                if (!cancel.isCancelled && !done.isCompleted) {
                  sub?.resume();
                }
              }, onError: (Object e) {
                sub?.cancel();
                if (!done.isCompleted) done.completeError(e);
              });
            } catch (e) {
              sub?.cancel();
              if (!done.isCompleted) done.completeError(e);
            }
          },
          onError: (Object e) {
            if (!done.isCompleted) done.completeError(e);
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
        abortSub = () {
          sub?.cancel();
          if (!done.isCompleted) done.complete();
        };
        cancel.onCancel(abortSub);
        await done.future;

        if (cancel.isCancelled) return false;
        if (curOffset > chunkEnd) return true;
        // Short read before chunkEnd: retry from curOffset.
        if (attempt < maxRetries) {
          await _backoff(attempt, cancel);
          continue;
        }
        return false;
      } catch (_) {
        sub?.cancel();
        upReq?.abort();
        if (cancel.isCancelled) return false;
        if (attempt < maxRetries) {
          await _backoff(attempt, cancel);
          continue;
        }
        if (!headersSent) {
          try {
            res.statusCode = HttpStatus.badGateway;
          } catch (_) {}
        }
        return false;
      } finally {
        if (abortReq != null) cancel.remove(abortReq);
        if (abortSub != null) cancel.remove(abortSub);
      }
    }
    return false;
  }

  Future<void> _passThroughDirect(
    HttpResponse res,
    _SourceEntry entry,
    String? rangeHeader,
    String? ifRange,
    _CancelToken cancel,
  ) async {
    HttpClientRequest? upReq;
    try {
      upReq = await _client().getUrl(entry.uri).timeout(chunkTimeout);
      final activeReq = upReq;
      cancel.onCancel(() => activeReq.abort());
      if (rangeHeader != null && rangeHeader.isNotEmpty) {
        upReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
      }
      if (ifRange != null && ifRange.isNotEmpty) {
        upReq.headers.set(HttpHeaders.ifRangeHeader, ifRange);
      }
      final upRes = await upReq.close().timeout(chunkTimeout);
      await _pipeUpstreamResponse(res, upRes, upRes.headers, upRes.statusCode);
    } catch (_) {
      upReq?.abort();
      if (!cancel.isCancelled) {
        try {
          res.statusCode = HttpStatus.badGateway;
        } catch (_) {}
      }
    }
  }

  Future<void> _pipeUpstreamResponse(
    HttpResponse res,
    HttpClientResponse upRes,
    HttpHeaders? upHeaders,
    int statusCode,
  ) async {
    res.statusCode = statusCode;
    if (upHeaders != null) {
      _copyMetaHeaders(
        res.headers,
        contentType: upHeaders.value(HttpHeaders.contentTypeHeader),
        eTag: upHeaders.value(HttpHeaders.etagHeader),
        lastModified: upHeaders.value(HttpHeaders.lastModifiedHeader),
        acceptRanges: upHeaders.value(HttpHeaders.acceptRangesHeader),
      );
      final len = upHeaders.value(HttpHeaders.contentLengthHeader);
      if (len != null && len.isNotEmpty) {
        res.headers.set(HttpHeaders.contentLengthHeader, len);
      }
      final cr = upHeaders.value(HttpHeaders.contentRangeHeader);
      if (cr != null && cr.isNotEmpty) {
        res.headers.set(HttpHeaders.contentRangeHeader, cr);
      }
    }
    final completer = Completer<void>();
    StreamSubscription<List<int>>? sub;
    sub = upRes.listen(
      (chunk) {
        sub?.pause();
        try {
          res.add(chunk);
          res.flush().then((_) {
            if (!completer.isCompleted) sub?.resume();
          }, onError: (_) {
            sub?.cancel();
            if (!completer.isCompleted) completer.complete();
          });
        } catch (_) {
          sub?.cancel();
          if (!completer.isCompleted) completer.complete();
        }
      },
      onError: (_) {
        if (!completer.isCompleted) completer.complete();
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete();
      },
      cancelOnError: true,
    );
    res.done.whenComplete(() {
      sub?.cancel();
      if (!completer.isCompleted) completer.complete();
    }).ignore();
    await completer.future;
  }

  bool _isRetryableStatus(int status) =>
      status == HttpStatus.tooManyRequests || (status >= 500 && status <= 599);

  Future<void> _backoff(int attempt, _CancelToken cancel) async {
    final delayMs = 150 * (1 << attempt);
    final c = Completer<void>();
    final timer = Timer(Duration(milliseconds: delayMs), () {
      if (!c.isCompleted) c.complete();
    });
    cancel.onCancel(() {
      timer.cancel();
      if (!c.isCompleted) c.complete();
    });
    await c.future;
  }

  Future<_ChunkResult?> _fetchChunk(
    _SourceEntry entry,
    int start,
    int end,
    String? ifRange,
    _CancelToken cancel,
  ) async {
    final expectedLen = end - start + 1;

    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      if (cancel.isCancelled) return null;
      HttpClientRequest? upReq;
      StreamSubscription<List<int>>? sub;
      void Function()? abortReq;
      void Function()? abortSub;
      try {
        upReq = await _client().getUrl(entry.uri).timeout(chunkTimeout);
        final activeReq = upReq;
        abortReq = () => activeReq.abort();
        cancel.onCancel(abortReq);
        upReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
        if (ifRange != null && ifRange.isNotEmpty) {
          upReq.headers.set(HttpHeaders.ifRangeHeader, ifRange);
        }

        final upRes = await upReq.close().timeout(chunkTimeout);

        if (upRes.statusCode == HttpStatus.ok) {
          await upRes.drain<void>();
          return const _ChunkResult(statusCode: HttpStatus.ok);
        }

        if (upRes.statusCode == HttpStatus.forbidden ||
            upRes.statusCode == HttpStatus.notFound ||
            upRes.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
          await upRes.drain<void>();
          if (upRes.statusCode == HttpStatus.forbidden) {
            onForbidden?.call();
          }
          return _ChunkResult(statusCode: upRes.statusCode);
        }

        if (_isRetryableStatus(upRes.statusCode)) {
          await upRes.drain<void>();
          if (attempt < maxRetries && !cancel.isCancelled) {
            await _backoff(attempt, cancel);
            continue;
          }
          return _ChunkResult(statusCode: upRes.statusCode);
        }

        if (upRes.statusCode != HttpStatus.partialContent) {
          await upRes.drain<void>();
          return _ChunkResult(statusCode: upRes.statusCode);
        }

        final builder = BytesBuilder(copy: false);
        final done = Completer<void>();
        sub = upRes.timeout(chunkTimeout).listen(
          (data) {
            if (cancel.isCancelled) {
              sub?.cancel();
              if (!done.isCompleted) done.complete();
              return;
            }
            builder.add(data);
          },
          onError: (Object e) {
            if (!done.isCompleted) done.completeError(e);
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
        abortSub = () {
          sub?.cancel();
          if (!done.isCompleted) done.complete();
        };
        cancel.onCancel(abortSub);
        await done.future;
        if (cancel.isCancelled) return null;

        final bytes = builder.takeBytes();
        if (bytes.length != expectedLen) {
          throw HttpException(
            'Short range read: got ${bytes.length}, expected $expectedLen',
          );
        }
        return _ChunkResult(
          statusCode: HttpStatus.partialContent,
          bytes: bytes,
        );
      } catch (_) {
        sub?.cancel();
        upReq?.abort();
        if (cancel.isCancelled) return null;
        if (attempt < maxRetries) {
          await _backoff(attempt, cancel);
          continue;
        }
        return null;
      } finally {
        if (abortReq != null) cancel.remove(abortReq);
        if (abortSub != null) cancel.remove(abortSub);
      }
    }
    return null;
  }

  Future<void> _safeClose(HttpResponse res) async {
    try {
      await res.close();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _disposed = true;
    _activeGetCancel?.cancel();
    _activeGetCancel = null;
    _sources.clear();
    _sharedClient?.close(force: true);
    _sharedClient = null;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }
}
