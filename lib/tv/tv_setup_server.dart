import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../core/config.dart';

/// Temporary local HTTP server used for Reverse QR TV setup when no Worker URL
/// has been configured yet.
///
/// Security:
/// - Protected by a random one-time token embedded in the QR URL.
/// - Never accepts or stores `ADMIN_TOKEN` — only the public Worker URL.
/// - Verifies `GET <worker_url>/health` returns `homeflix-worker` before saving.
/// - Shuts down immediately after the first successful setup.
class TvSetupServer {
  TvSetupServer._({
    required this._server,
    required this.token,
    required this.setupUrl,
    required this.onConfigured,
    Future<bool> Function(String workerUrl)? healthChecker,
  }) : _healthChecker = healthChecker ?? defaultHealthCheck {
    _sub = _server.listen(_handleRequest);
  }

  final HttpServer _server;
  final String token;
  final String setupUrl;
  final void Function(String workerUrl) onConfigured;
  final Future<bool> Function(String workerUrl) _healthChecker;

  StreamSubscription<HttpRequest>? _sub;
  bool _closed = false;
  bool _configured = false;

  int get port => _server.port;

  static String _generateToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(12, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static bool _constantTimeEquals(String a, String b) {
    final ab = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ab.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ab.length; i++) {
      diff |= ab[i] ^ bb[i];
    }
    return diff == 0;
  }

  static int _lanRank(String ip) {
    if (ip.startsWith('192.168.')) return 0;
    if (ip.startsWith('10.')) return 1;
    final parts = ip.split('.');
    if (parts.length == 4 && parts[0] == '172') {
      final second = int.tryParse(parts[1]) ?? -1;
      if (second >= 16 && second <= 31) return 2;
    }
    if (ip.startsWith('169.254.')) return 9;
    return 5;
  }

  /// Picks the TV's preferred private IPv4 address for the setup QR URL.
  static Future<String?> findPreferredLanIp() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final candidates = <String>[];
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        final ip = addr.address;
        if (!addr.isLoopback && !ip.startsWith('169.254.')) {
          candidates.add(ip);
        }
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => _lanRank(a).compareTo(_lanRank(b)));
    return candidates.first;
  }

  /// Starts the temporary setup server on an ephemeral port.
  ///
  /// Throws [StateError] if no LAN IPv4 address is available.
  static Future<TvSetupServer> start({
    required void Function(String workerUrl) onConfigured,
    InternetAddress? bindAddress,
    String? displayHost,
    int port = 0,
    Future<bool> Function(String workerUrl)? healthChecker,
  }) async {
    final host = displayHost ?? await findPreferredLanIp();
    if (host == null || host.isEmpty) {
      throw StateError(
        'No Wi-Fi/LAN IP address found. Connect this TV to Wi-Fi and retry.',
      );
    }
    final token = _generateToken();
    final server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      port,
    );
    final setupUrl = 'http://$host:${server.port}/?t=$token';
    return TvSetupServer._(
      server: server,
      token: token,
      setupUrl: setupUrl,
      onConfigured: onConfigured,
      healthChecker: healthChecker,
    );
  }

  /// Parses a Reverse QR URL scanned by the Admin app.
  ///
  /// Only accepts private LAN / loopback HTTP URLs with a non-empty `t` token
  /// so scanning an arbitrary QR code can never leak the user's Worker URL to
  /// an external host.
  static ({Uri endpoint, String token})? parseSetupQr(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'http' || uri.host.isEmpty) return null;
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    if (!AppConfig.isPrivateLanHost(uri.host)) return null;
    final token = uri.queryParameters['t']?.trim() ?? '';
    if (token.isEmpty) return null;
    final endpoint = Uri(
      scheme: 'http',
      host: uri.host,
      port: uri.hasPort ? uri.port : 80,
      path: '/setup',
    );
    return (endpoint: endpoint, token: token);
  }

  /// Verifies that [workerUrl] points to a live `homeflix-worker` instance.
  static Future<bool> defaultHealthCheck(String workerUrl) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse('$workerUrl/health');
      final req = await client.getUrl(uri);
      req.headers.set('Accept', 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return false;
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> &&
          decoded['ok'] == true &&
          decoded['service'] == 'homeflix-worker';
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _readBodyCapped(HttpRequest request, {int maxBytes = 8192}) async {
    final bytes = <int>[];
    await for (final chunk in request) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) {
        throw const FormatException('Request body too large.');
      }
    }
    return utf8.decode(bytes);
  }

  Future<void> _sendJson(
    HttpResponse res,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }

  Future<void> _sendHtml(
    HttpResponse res,
    int statusCode,
    String html,
  ) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.html;
    res.write(html);
    await res.close();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;
    res.headers.set('Cache-Control', 'no-store');
    res.headers.set('X-Content-Type-Options', 'nosniff');

    try {
      final path = request.uri.path;
      if (request.method == 'GET' && (path == '/' || path == '/index.html')) {
        final qToken = request.uri.queryParameters['t'] ?? '';
        if (!_constantTimeEquals(qToken, token)) {
          await _sendHtml(res, HttpStatus.forbidden, _errorHtml('Invalid or expired setup link.'));
          return;
        }
        await _sendHtml(res, HttpStatus.ok, _buildSetupHtml(token));
        return;
      }

      if (request.method == 'POST' && path == '/setup') {
        if (_configured || _closed) {
          await _sendJson(res, HttpStatus.gone, {
            'ok': false,
            'error': 'Setup already completed.',
          });
          return;
        }

        final rawBody = await _readBodyCapped(request);
        final contentType = request.headers.contentType?.mimeType ?? '';
        String submittedToken = request.uri.queryParameters['t'] ?? '';
        String rawWorkerUrl = '';
        final isForm = contentType == 'application/x-www-form-urlencoded';

        if (isForm) {
          final params = Uri.splitQueryString(rawBody);
          submittedToken = params['token'] ?? submittedToken;
          rawWorkerUrl = params['worker_url'] ?? '';
        } else {
          final decoded = jsonDecode(rawBody);
          if (decoded is Map<String, dynamic>) {
            if (decoded['token'] is String) {
              submittedToken = decoded['token'] as String;
            }
            if (decoded['worker_url'] is String) {
              rawWorkerUrl = decoded['worker_url'] as String;
            }
          }
        }

        if (!_constantTimeEquals(submittedToken.trim(), token)) {
          if (isForm) {
            await _sendHtml(res, HttpStatus.forbidden, _errorHtml('Invalid setup token.'));
          } else {
            await _sendJson(res, HttpStatus.forbidden, {
              'ok': false,
              'error': 'Invalid setup token.',
            });
          }
          return;
        }

        final workerUrl = AppConfig.normalizeWorkerUrl(rawWorkerUrl);
        if (!AppConfig.isConfiguredWorkerUrl(workerUrl)) {
          const msg = 'Enter a valid Cloudflare Worker URL (https://...).';
          if (isForm) {
            await _sendHtml(res, HttpStatus.badRequest, _buildSetupHtml(token, error: msg));
          } else {
            await _sendJson(res, HttpStatus.badRequest, {'ok': false, 'error': msg});
          }
          return;
        }

        final healthy = await _healthChecker(workerUrl);
        if (!healthy) {
          const msg = 'Could not verify /health on that Worker URL. Check the URL and try again.';
          if (isForm) {
            await _sendHtml(res, HttpStatus.badRequest, _buildSetupHtml(token, error: msg));
          } else {
            await _sendJson(res, HttpStatus.badRequest, {'ok': false, 'error': msg});
          }
          return;
        }

        _configured = true;
        if (isForm) {
          await _sendHtml(res, HttpStatus.ok, _successHtml(workerUrl));
        } else {
          await _sendJson(res, HttpStatus.ok, {
            'ok': true,
            'worker_url': workerUrl,
          });
        }
        onConfigured(workerUrl);
        unawaited(stop());
        return;
      }

      await _sendJson(res, HttpStatus.notFound, {
        'ok': false,
        'error': 'Not found.',
      });
    } on FormatException {
      await _sendJson(res, HttpStatus.badRequest, {
        'ok': false,
        'error': 'Malformed request body.',
      });
    } catch (_) {
      await _sendJson(res, HttpStatus.internalServerError, {
        'ok': false,
        'error': 'Setup server error.',
      });
    }
  }

  Future<void> stop() async {
    if (_closed) return;
    _closed = true;
    await _sub?.cancel();
    await _server.close(force: true);
  }
}

String _escapeHtml(String input) => input
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _buildSetupHtml(String token, {String? error}) {
  final safeToken = _escapeHtml(token);
  final errorBlock = error != null
      ? '<p class="err">${_escapeHtml(error)}</p>'
      : '';
  return '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Homeflix TV Setup</title>
<style>
  *{box-sizing:border-box}
  body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:20px;background:#141414;color:#fff;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
  main{width:100%;max-width:420px;background:#1f1f1f;border:1px solid #333;border-radius:14px;padding:24px}
  .brand{color:#E50914;font-weight:900;font-size:22px;letter-spacing:.08em;margin:0 0 12px}
  h1{font-size:20px;margin:0 0 8px}
  p{color:#b3b3b3;font-size:14px;line-height:1.5;margin:0 0 18px}
  label{display:block;font-size:13px;color:#d4d4d4;margin-bottom:6px}
  input{width:100%;padding:12px 14px;border-radius:8px;border:1px solid #444;background:#141414;color:#fff;font-size:15px;margin-bottom:14px}
  input:focus{outline:2px solid #E50914;border-color:#E50914}
  button{width:100%;padding:12px 16px;border:0;border-radius:8px;background:#E50914;color:#fff;font-size:15px;font-weight:700;cursor:pointer}
  .err{color:#ff6b6b;background:#2f1717;border:1px solid #6b2424;padding:10px 12px;border-radius:8px}
</style>
</head>
<body>
<main>
  <div class="brand">HomeFlix</div>
  <h1>Connect this TV</h1>
  <p>Enter your Cloudflare Worker URL. Your Admin token stays on your phone and is never sent to the TV.</p>
  $errorBlock
  <form method="post" action="/setup">
    <input type="hidden" name="token" value="$safeToken" />
    <label for="worker_url">Cloudflare Worker URL</label>
    <input id="worker_url" name="worker_url" type="url" required placeholder="https://homeflix-worker.your-subdomain.workers.dev" autocomplete="url" />
    <button type="submit">Connect TV</button>
  </form>
</main>
</body>
</html>''';
}

String _successHtml(String workerUrl) => '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Homeflix TV Connected</title>
<style>
  body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:20px;background:#141414;color:#fff;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
  main{width:100%;max-width:420px;background:#1f1f1f;border:1px solid #2e6b3e;border-radius:14px;padding:24px;text-align:center}
  .brand{color:#E50914;font-weight:900;font-size:22px;letter-spacing:.08em;margin:0 0 12px}
  h1{font-size:20px;color:#46d369;margin:0 0 8px}
  p{color:#b3b3b3;font-size:14px;line-height:1.5;margin:0}
  code{display:block;margin-top:12px;color:#e5e5e5;font-size:12px;word-break:break-all}
</style>
</head>
<body>
<main>
  <div class="brand">HomeFlix</div>
  <h1>Worker connected</h1>
  <p>Look at your TV to approve the 6-digit pairing code in the Homeflix Admin app.</p>
  <code>${_escapeHtml(workerUrl)}</code>
</main>
</body>
</html>''';

String _errorHtml(String message) => '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Homeflix TV Setup</title>
<style>
  body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:20px;background:#141414;color:#fff;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
  main{width:100%;max-width:420px;background:#1f1f1f;border:1px solid #6b2424;border-radius:14px;padding:24px;text-align:center}
  h1{font-size:18px;color:#ff6b6b;margin:0 0 8px}
  p{color:#b3b3b3;font-size:14px;margin:0}
</style>
</head>
<body>
<main>
  <h1>Setup link unavailable</h1>
  <p>${_escapeHtml(message)}</p>
</main>
</body>
</html>''';
