import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// A torrent as a magnet link plus what is known about it.
class TorrentLink {
  const TorrentLink({
    required this.hash,
    required this.name,
    required this.magnet,
    this.sizeBytes,
  });

  /// Lowercase hex: 40 characters (v1) or 64 (v2 only).
  final String hash;
  final String name;
  final String magnet;
  final int? sizeBytes;
}

final _magnetPattern = RegExp(r'magnet:\?[^\s"<>]+', caseSensitive: false);

/// The first magnet link inside [text], or null.
String? findMagnet(String text) => _magnetPattern.firstMatch(text)?.group(0);

/// Reads the magnet link inside [text]; null when there is no usable one.
TorrentLink? parseMagnet(String text) {
  final found = findMagnet(text);
  if (found == null) return null;
  final query = found.substring(found.indexOf('?') + 1);
  String? v1, v2, name;
  for (final part in query.split('&')) {
    final eq = part.indexOf('=');
    if (eq < 0) continue;
    final String value;
    try {
      value = Uri.decodeQueryComponent(part.substring(eq + 1));
    } catch (_) {
      continue;
    }
    final key = part.substring(0, eq).toLowerCase();
    if (key == 'dn') {
      name = value.trim();
    } else if (key == 'xt' || key.startsWith('xt.')) {
      final lower = value.toLowerCase();
      if (lower.startsWith('urn:btih:')) {
        v1 ??= _btih(lower.substring(9));
      } else if (lower.startsWith('urn:btmh:')) {
        v2 ??= RegExp(r'^1220([0-9a-f]{64})$')
            .firstMatch(lower.substring(9))
            ?.group(1);
      }
    }
  }
  final hash = v1 ?? v2;
  if (hash == null) return null;
  return TorrentLink(
    hash: hash,
    name: _name(name, hash),
    magnet: 'magnet:?$query',
  );
}

String _name(String? name, String hash) {
  if (name == null || name.isEmpty) return 'Torrent ${hash.substring(0, 8)}';
  return name.length > 200 ? name.substring(0, 200) : name;
}

String? _btih(String value) {
  if (RegExp(r'^[0-9a-f]{40}$').hasMatch(value)) return value;
  if (!RegExp(r'^[a-z2-7]{32}$').hasMatch(value)) return null;
  const alphabet = 'abcdefghijklmnopqrstuvwxyz234567';
  var buffer = 0, bits = 0;
  final out = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    buffer = ((buffer << 5) | alphabet.indexOf(value[i])) & 0xFFF;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out.write(((buffer >> bits) & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
  }
  return out.toString();
}

const _badFile = FormatException('That is not a torrent file.');

/// Reads a `.torrent` file.
TorrentLink parseTorrentFile(Uint8List bytes) {
  try {
    return _parse(bytes);
  } catch (_) {
    throw _badFile;
  }
}

TorrentLink _parse(Uint8List bytes) {
  final reader = _Bencode(bytes);
  final root = reader.read(0);
  final slice = reader.info;
  if (root is! Map || slice == null) throw _badFile;
  final info = root['info'];
  if (info is! Map) throw _badFile;

  final v2Only = info['meta version'] == 2 && info['pieces'] == null;
  if (!v2Only && info['pieces'] is! Uint8List) throw _badFile;
  final raw = Uint8List.sublistView(bytes, slice.$1, slice.$2);
  final hash = (v2Only ? sha256 : sha1).convert(raw).toString();
  final name = _name(_text(info['name.utf-8'] ?? info['name'])?.trim(), hash);

  final trackers = <String>{
    ?_text(root['announce']),
    if (root['announce-list'] case final List<Object?> tiers)
      for (final tier in tiers)
        if (tier is List)
          for (final url in tier) ?_text(url),
  };
  final seeds = <String>{
    ...switch (root['url-list']) {
      final List<Object?> urls => urls.map(_text).nonNulls,
      final other => [?_text(other)],
    },
  };
  String param(String key, Iterable<String> values) => values
      .where((v) => v.isNotEmpty)
      .map((v) => '&$key=${Uri.encodeComponent(v)}')
      .join();
  final magnet = 'magnet:?xt=urn:${v2Only ? 'btmh:1220' : 'btih:'}$hash'
      '${param('dn', [name])}${param('tr', trackers)}${param('ws', seeds)}';

  int? size;
  if (info['length'] case final int length) {
    size = length;
  } else if (info['files'] case final List<Object?> files) {
    var total = 0;
    for (final file in files) {
      if (file is! Map) throw _badFile;
      // Padding files of hybrid torrents hold no data.
      if (_text(file['attr'])?.contains('p') ?? false) continue;
      total += file['length'] as int;
    }
    size = total;
  } else if (info['file tree'] case final Map<Object?, Object?> tree) {
    size = _treeSize(tree);
  }
  return TorrentLink(hash: hash, name: name, magnet: magnet, sizeBytes: size);
}

int _treeSize(Map<Object?, Object?> node) {
  var total = 0;
  for (final entry in node.entries) {
    final value = entry.value;
    if (value is! Map) continue;
    if (entry.key == '') {
      if (value['length'] case final int length) total += length;
    } else {
      total += _treeSize(value);
    }
  }
  return total;
}

String? _text(Object? value) =>
    value is Uint8List ? utf8.decode(value, allowMalformed: true) : null;

class _Bencode {
  _Bencode(this.bytes);

  final Uint8List bytes;
  var _at = 0;

  /// Where the top-level `info` value starts and ends.
  (int, int)? info;

  int get _peek => _at < bytes.length ? bytes[_at] : throw _badFile;

  Object read(int depth) {
    if (depth > 64) throw _badFile;
    switch (_peek) {
      case 0x69: // i
        _at++;
        return _number(0x65);
      case 0x6c: // l
        _at++;
        final list = <Object>[];
        while (_peek != 0x65) {
          list.add(read(depth + 1));
        }
        _at++;
        return list;
      case 0x64: // d
        _at++;
        final map = <String, Object>{};
        while (_peek != 0x65) {
          final key = utf8.decode(_string(), allowMalformed: true);
          final start = _at;
          map[key] = read(depth + 1);
          if (depth == 0 && key == 'info') info = (start, _at);
        }
        _at++;
        return map;
      default:
        return _string();
    }
  }

  int _number(int end) {
    final start = _at;
    while (_peek != end) {
      if (++_at - start > 18) throw _badFile;
    }
    final value = int.parse(String.fromCharCodes(bytes, start, _at));
    _at++;
    return value;
  }

  Uint8List _string() {
    final length = _number(0x3a);
    if (length < 0 || length > bytes.length - _at) throw _badFile;
    final value = Uint8List.sublistView(bytes, _at, _at + length);
    _at += length;
    return value;
  }
}
