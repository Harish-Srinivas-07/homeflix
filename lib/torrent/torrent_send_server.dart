import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../tv/tv_setup_server.dart';
import 'torrent_link.dart';

/// A local page on the TV that a phone sends magnet links and .torrent files to.
class TorrentSendServer {
  TorrentSendServer._(this._server, this.token, this.url, this._onLink) {
    _server.listen(_handle);
  }

  static const maxBytes = 2 * 1024 * 1024;

  final HttpServer _server;
  final String token;
  final String url;
  final void Function(TorrentLink link) _onLink;

  static Future<TorrentSendServer> start({
    required void Function(TorrentLink link) onLink,
    InternetAddress? bindAddress,
    String? displayHost,
  }) async {
    final host = displayHost ?? await TvSetupServer.findPreferredLanIp();
    if (host == null || host.isEmpty) {
      throw StateError('No Wi-Fi address found.');
    }
    final random = Random.secure();
    final token = List.generate(
      12,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      0,
    );
    return TorrentSendServer._(
      server,
      token,
      'http://$host:${server.port}/?t=$token',
      onLink,
    );
  }

  Future<void> stop() => _server.close(force: true);

  bool _allowed(String? given) {
    final a = utf8.encode(given ?? '');
    final b = utf8.encode(token);
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Future<void> _reply(
    HttpRequest request,
    int status,
    String body, [
    ContentType? type,
  ]) async {
    request.response
      ..statusCode = status
      ..headers.contentType = type ?? ContentType.json
      ..write(body);
    await request.response.close();
  }

  Future<void> _error(HttpRequest request, int status, String message) =>
      _reply(request, status, jsonEncode({'ok': false, 'error': message}));

  Future<void> _handle(HttpRequest request) async {
    try {
      request.response.headers
        ..set('Cache-Control', 'no-store')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Referrer-Policy', 'no-referrer');
      final path = request.uri.path;
      final get = request.method == 'GET' && path == '/';
      final post = request.method == 'POST' && path == '/torrent';
      if (!get && !post) {
        return await _error(request, HttpStatus.notFound, 'Not found.');
      }
      if (!_allowed(request.uri.queryParameters['t'])) {
        return await _error(
          request,
          HttpStatus.forbidden,
          'This link has expired. Scan the QR code on your TV again.',
        );
      }
      if (get) {
        return await _reply(request, HttpStatus.ok, _page, ContentType.html);
      }

      final body = BytesBuilder(copy: false);
      var received = 0;
      // Keeps reading a little past the cap so the phone gets the answer.
      await for (final chunk in request) {
        received += chunk.length;
        if (received <= maxBytes) body.add(chunk);
        if (received > maxBytes * 4) break;
      }
      if (received > maxBytes) {
        return await _error(
          request,
          HttpStatus.requestEntityTooLarge,
          'That file is too large.',
        );
      }

      final isMagnet =
          request.headers.contentType?.mimeType == 'application/json';
      final TorrentLink link;
      try {
        if (isMagnet) {
          final decoded = jsonDecode(utf8.decode(body.takeBytes()));
          final magnet = decoded is Map ? decoded['magnet'] : null;
          final parsed = magnet is String ? parseMagnet(magnet) : null;
          if (parsed == null) throw const FormatException();
          link = parsed;
        } else {
          link = parseTorrentFile(body.takeBytes());
        }
      } on FormatException {
        return await _error(
          request,
          HttpStatus.badRequest,
          isMagnet
              ? 'That is not a magnet link.'
              : 'That is not a torrent file.',
        );
      }
      _onLink(link);
      await _reply(
        request,
        HttpStatus.ok,
        jsonEncode({'ok': true, 'name': link.name}),
      );
    } catch (_) {
      try {
        await _error(request, HttpStatus.internalServerError, 'Try again.');
      } catch (_) {}
    }
  }
}

/// Server text is only ever shown through `textContent`.
const _page = '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Send to your TV</title>
<style>
  *{box-sizing:border-box}
  body{margin:0;padding:20px;background:#141414;color:#fff;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
  main{max-width:420px;margin:0 auto}
  h1{font-size:20px}
  label{display:block;font-size:14px;color:#bcbcbc;margin:18px 0 6px}
  textarea,input{width:100%;padding:12px;border-radius:8px;border:1px solid #444;background:#1f1f1f;color:#fff;font-size:15px}
  button{width:100%;margin-top:12px;padding:13px;border:0;border-radius:8px;background:#E50914;color:#fff;font-size:15px;font-weight:700}
  #result{font-size:15px;line-height:1.5;overflow-wrap:anywhere}
</style>
</head>
<body>
<main>
  <h1>Send to your TV</h1>
  <label for="magnet">Magnet link</label>
  <textarea id="magnet" rows="4" placeholder="magnet:?xt=..."></textarea>
  <button id="send">Send to TV</button>
  <label for="file">Or choose a .torrent file</label>
  <input id="file" type="file" accept=".torrent,application/x-bittorrent">
  <p id="result" role="status"></p>
</main>
<script>
const result = document.getElementById('result');
function show(text, ok) {
  result.textContent = text;
  result.style.color = ok ? '#46d369' : '#ff6b6b';
}
async function send(body, type) {
  show('Sending...', true);
  try {
    const reply = await fetch('/torrent' + location.search,
        {method: 'POST', headers: {'Content-Type': type}, body: body});
    const data = await reply.json();
    show(data.ok ? 'Sent to your TV: ' + data.name : data.error, data.ok);
    return data.ok;
  } catch (e) {
    show('Could not reach the TV. Keep its Torrents screen open and try again.', false);
  }
}
document.getElementById('send').onclick = async () => {
  const box = document.getElementById('magnet');
  if (await send(JSON.stringify({magnet: box.value}), 'application/json')) box.value = '';
};
document.getElementById('file').onchange = async (event) => {
  const file = event.target.files[0];
  if (!file) return;
  if (file.size > 2097152) show('That file is too large.', false);
  else await send(file, 'application/x-bittorrent');
  event.target.value = '';
};
</script>
</body>
</html>''';

typedef RunningTorrentSend = ({String url, Future<void> Function() stop});

/// Starts the send page; tests replace it.
final torrentSendProvider = Provider<
    Future<RunningTorrentSend> Function(void Function(TorrentLink link))>(
  (ref) => (onLink) async {
    final server = await TorrentSendServer.start(onLink: onLink);
    return (url: server.url, stop: server.stop);
  },
);
