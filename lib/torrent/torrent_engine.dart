import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import 'torrent_store.dart';

typedef TorrentVideo = ({int index, String name, int size});

class TorrentStatus {
  const TorrentStatus({
    this.peers = 0,
    this.bytesPerSecond = 0,
    this.hasMetadata = false,
    this.error,
  });

  final int peers;
  final int bytesPerSecond;
  final bool hasMetadata;
  final String? error;

  /// "12 peers, 3.4 MB/s"
  String get line {
    final speed = bytesPerSecond >= 1024 * 1024
        ? '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s'
        : '${bytesPerSecond ~/ 1024} KB/s';
    return '$peers ${peers == 1 ? 'peer' : 'peers'}, $speed';
  }
}

/// Plays one torrent at a time.
abstract interface class TorrentEngine {
  ValueListenable<TorrentStatus> get status;

  /// Closes any open torrent and starts looking for this one.
  Future<void> open(String magnet);

  /// The video files, in natural order. Empty until there is metadata.
  List<TorrentVideo> videos();

  /// Stops the running stream and returns a local URL for [fileIndex].
  Future<String> startStream(int fileIndex);

  /// Stops streaming and removes the torrent and its files.
  Future<void> close();
}

const _videoExtensions = {
  'mp4', 'm4v', 'mkv', 'webm', 'mov', 'avi', 'ts', 'm2ts', 'wmv', 'flv', //
  'mpg', 'mpeg',
};

bool isVideoName(String name) =>
    _videoExtensions.contains(name.split('.').last.toLowerCase());

/// "Episode 2" before "Episode 10".
int compareNatural(String a, String b) {
  final parts = RegExp(r'\d+|\D+');
  final x = [for (final m in parts.allMatches(a.toLowerCase())) m[0]!];
  final y = [for (final m in parts.allMatches(b.toLowerCase())) m[0]!];
  for (var i = 0; i < x.length && i < y.length; i++) {
    final m = BigInt.tryParse(x[i]), n = BigInt.tryParse(y[i]);
    final order =
        m != null && n != null ? m.compareTo(n) : x[i].compareTo(y[i]);
    if (order != 0) return order;
  }
  return x.length.compareTo(y.length);
}

/// Throws when playing does not leave 500 MB free. [needed] is the space it
/// takes when only part of the [size] is kept on the device.
void checkTorrentSpace(int size, int usableBytes, {int? needed}) {
  const reserve = 500 * 1024 * 1024;
  final space = needed ?? size;
  if (space <= usableBytes - reserve) return;
  final what = space < size
      ? 'Playing this video takes ${formatBytes(space)}'
      : 'This video is ${formatBytes(size)}';
  throw TorrentException(
    '$what, but this device has only '
    '${formatBytes(usableBytes)} free and needs 500 MB to spare.',
  );
}

/// The torrent engine on the Android side.
class NativeTorrentEngine implements TorrentEngine {
  static const _channel = MethodChannel('com.harish.homeflix/torrent');

  final _status = ValueNotifier(const TorrentStatus());
  var _files = const <TorrentVideo>[];
  var _usableBytes = 0;
  var _needed = const <int, int>{};
  Timer? _poll;
  var _polling = false;
  var _open = false;
  var _generation = 0;

  @override
  ValueListenable<TorrentStatus> get status => _status;

  Future<T?> _invoke<T>(String method, [Map<String, Object>? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const TorrentException(
        'Torrents are not supported on this device.',
      );
    } on PlatformException catch (e) {
      throw TorrentException(e.message ?? 'Could not open this torrent.');
    }
  }

  void _reset() {
    _generation++;
    _poll?.cancel();
    _poll = null;
    _polling = false;
    _files = const [];
    _usableBytes = 0;
    _needed = const {};
    _status.value = const TorrentStatus();
  }

  @override
  Future<void> open(String magnet) async {
    _reset();
    final generation = _generation;
    _open = true;
    await _invoke<void>('open', {'magnet': magnet});
    if (generation != _generation) return;
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _read());
    await _read();
  }

  Future<void> _read() async {
    if (_polling) return;
    _polling = true;
    final generation = _generation;
    try {
      final raw = await _invoke<Map<Object?, Object?>>('status');
      if (generation != _generation || raw == null) return;
      _usableBytes = (raw['usableBytes'] as num?)?.toInt() ?? 0;
      _files = [
        if (raw['files'] case final List<Object?> files)
          for (final file in files)
            if (file
                case {
                  'index': final int index,
                  'name': final String name,
                  'size': final int size,
                })
              (index: index, name: name, size: size),
      ];
      _needed = {
        if (raw['files'] case final List<Object?> files)
          for (final file in files)
            if (file
                case {
                  'index': final int index,
                  'needed': final int needed,
                })
              index: needed,
      };
      _status.value = TorrentStatus(
        peers: (raw['peers'] as num?)?.toInt() ?? 0,
        bytesPerSecond: (raw['rate'] as num?)?.toInt() ?? 0,
        hasMetadata: raw['hasMetadata'] == true,
        error: raw['error'] as String?,
      );
    } on TorrentException catch (e) {
      if (generation == _generation) {
        _status.value = TorrentStatus(error: e.message);
      }
    } finally {
      if (generation == _generation) _polling = false;
    }
  }

  @override
  List<TorrentVideo> videos() {
    final videos = _files.where((f) => isVideoName(f.name)).toList()
      ..sort((a, b) => compareNatural(a.name, b.name));
    return [
      for (final f in videos)
        (index: f.index, name: f.name.split('/').last, size: f.size),
    ];
  }

  @override
  Future<String> startStream(int fileIndex) async {
    final file = _files.where((f) => f.index == fileIndex).firstOrNull;
    if (file == null) throw const TorrentException('The torrent was closed.');
    checkTorrentSpace(file.size, _usableBytes, needed: _needed[fileIndex]);
    final url = await _invoke<String>('stream', {'index': fileIndex});
    if (url == null) {
      throw const TorrentException('Could not open this torrent.');
    }
    return url;
  }

  @override
  Future<void> close() async {
    _reset();
    if (!_open) return;
    _open = false;
    try {
      await _invoke<void>('close');
    } on TorrentException {
      // Nothing more to do while leaving.
    }
  }
}

final torrentEngineProvider = Provider<TorrentEngine>(
  (ref) => NativeTorrentEngine(),
);
