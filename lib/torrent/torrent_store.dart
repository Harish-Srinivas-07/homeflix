import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import 'torrent_link.dart';

/// An error whose message is meant for the screen.
class TorrentException implements Exception {
  const TorrentException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SavedTorrent {
  const SavedTorrent({
    required this.hash,
    required this.name,
    required this.magnet,
    required this.addedAt,
    this.sizeBytes,
    this.fileIndex,
    this.fileName,
    this.positionS = 0,
    this.durationS,
    this.watchedAt,
    this.synced = false,
    this.onServer = false,
    this.startedUnsent = false,
  });

  final String hash;
  final String name;
  final String magnet;
  final int? sizeBytes;
  final int? fileIndex;
  final String? fileName;
  final int positionS;
  final int? durationS;
  final DateTime? watchedAt;
  final DateTime addedAt;

  /// The server has this exact entry.
  final bool synced;

  /// The server has some version of it, so removing must delete it there.
  final bool onServer;

  /// Playback started and the server has not been told yet.
  final bool startedUnsent;

  /// "38 min left", "Watched", "New", or null when unknown.
  String? get progressLabel {
    final duration = durationS;
    if (duration != null && duration > 0 && positionS > 0) {
      if (positionS >= duration * 0.92) return 'Watched';
      return '${((duration - positionS) / 60).ceil()} min left';
    }
    return watchedAt == null && positionS == 0 ? 'New' : null;
  }

  SavedTorrent copyWith({
    String? magnet,
    int? sizeBytes,
    int? fileIndex,
    String? fileName,
    int? positionS,
    int? Function()? durationS,
    DateTime? watchedAt,
    DateTime? addedAt,
    bool? synced,
    bool? onServer,
    bool? startedUnsent,
  }) =>
      SavedTorrent(
        hash: hash,
        name: name,
        magnet: magnet ?? this.magnet,
        sizeBytes: sizeBytes ?? this.sizeBytes,
        fileIndex: fileIndex ?? this.fileIndex,
        fileName: fileName ?? this.fileName,
        positionS: positionS ?? this.positionS,
        durationS: durationS == null ? this.durationS : durationS(),
        watchedAt: watchedAt ?? this.watchedAt,
        addedAt: addedAt ?? this.addedAt,
        synced: synced ?? this.synced,
        onServer: onServer ?? this.onServer,
        startedUnsent: startedUnsent ?? this.startedUnsent,
      );

  /// The fields the Worker accepts.
  Map<String, dynamic> toServer() => {
        'name': name,
        'magnet': magnet,
        'size_bytes': ?sizeBytes,
        'file_index': ?fileIndex,
        'file_name': ?fileName,
        'position_s': positionS,
        // Sent even when unknown, so another file's length is not kept.
        'duration_s': durationS,
        'added_at': addedAt.toUtc().toIso8601String(),
        if (startedUnsent) 'watched': true,
      };

  Map<String, dynamic> toJson() => {
        ...toServer()..remove('watched'),
        'hash': hash,
        'watched_at': ?watchedAt?.toUtc().toIso8601String(),
        'synced': synced,
        'on_server': onServer,
        'started_unsent': startedUnsent,
      };

  static SavedTorrent? fromJson(Object? json) {
    if (json is! Map) return null;
    final hash = json['hash'];
    final magnet = json['magnet'];
    if (hash is! String || magnet is! String) return null;
    int? number(String key) => switch (json[key]) {
          final num value => value.toInt(),
          _ => null,
        };
    String? text(String key) => switch (json[key]) {
          final String value => value,
          _ => null,
        };
    return SavedTorrent(
      hash: hash.toLowerCase(),
      magnet: magnet,
      name: text('name') ?? 'Torrent',
      sizeBytes: number('size_bytes'),
      fileIndex: number('file_index'),
      fileName: text('file_name'),
      positionS: number('position_s') ?? 0,
      durationS: number('duration_s'),
      watchedAt: _time(json['watched_at']),
      addedAt: _time(json['added_at']) ?? DateTime.utc(1970),
      synced: json['synced'] == true,
      onServer: json['on_server'] == true,
      startedUnsent: json['started_unsent'] == true,
    );
  }

  /// Accepts epoch seconds or milliseconds, and ISO or SQL text (UTC).
  static DateTime? _time(Object? value) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        (value < 100000000000 ? value * 1000 : value).toInt(),
        isUtc: true,
      );
    }
    if (value is! String) return null;
    final zoned = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(value);
    return DateTime.tryParse(zoned || value.length <= 10 ? value : '${value}Z');
  }
}

/// Saved torrents, newest first. Changes are saved on this device at once;
/// talking to the server happens one operation at a time.
class SavedTorrentsNotifier extends AsyncNotifier<List<SavedTorrent>> {
  static const _key = 'torrents';
  static const _max = 100;

  var _list = <SavedTorrent>[];
  Future<void>? _loaded;
  Future<void> _queue = Future.value();

  @override
  Future<List<SavedTorrent>> build() async {
    await _ready();
    return _list;
  }

  Future<void> _ready() => _loaded ??= _load();

  Future<void> _load() async {
    final raw = await ref.read(secureStorageProvider).readSetting(_key);
    try {
      final decoded = jsonDecode(raw ?? '[]') as List;
      _list = _sorted(decoded.map(SavedTorrent.fromJson).nonNulls);
    } catch (_) {
      _list = [];
    }
  }

  List<SavedTorrent> _sorted(Iterable<SavedTorrent> items) =>
      (items.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt)))
          .take(_max)
          .toList();

  Future<void> _commit(Iterable<SavedTorrent> items) async {
    if (!ref.mounted) return;
    _list = _sorted(items);
    state = AsyncData(_list);
    await ref.read(secureStorageProvider).saveSetting(
          _key,
          jsonEncode([for (final t in _list) t.toJson()]),
        );
  }

  SavedTorrent? find(String hash) =>
      _list.where((t) => t.hash == hash).firstOrNull;

  Future<void> _replace(SavedTorrent entry) =>
      _commit([entry, ..._list.where((t) => t.hash != entry.hash)]);

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<HomeflixApiClient?> _client() async {
    try {
      await ref.read(tvCredentialsProvider.future);
      final HomeflixApiClient? client = ref.read(tvApiClientProvider);
      return client;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _push(String hash) async {
    if (!ref.mounted) return false;
    final entry = find(hash);
    if (entry == null) return false;
    if (entry.synced) return true;
    final client = await _client();
    if (client == null) return false;
    try {
      await client.putTorrent(hash, entry.toServer());
    } catch (_) {
      return false;
    }
    final now = find(hash);
    if (now != null) {
      // A change made while sending still has to go out.
      await _replace(
        identical(now, entry)
            ? now.copyWith(synced: true, onServer: true, startedUnsent: false)
            : now.copyWith(onServer: true),
      );
    }
    return true;
  }

  /// Saves [link] and returns whether the server has it too.
  Future<bool> add(TorrentLink link) async {
    await _ready();
    final old = find(link.hash);
    final now = DateTime.now().toUtc();
    await _replace(
      old?.copyWith(
            magnet: link.magnet,
            sizeBytes: link.sizeBytes,
            addedAt: now,
            synced: false,
          ) ??
          SavedTorrent(
            hash: link.hash,
            name: link.name,
            magnet: link.magnet,
            sizeBytes: link.sizeBytes,
            addedAt: now,
          ),
    );
    return _serial(() => _push(link.hash));
  }

  /// Playback of one file started.
  Future<void> started(String hash, int fileIndex, String fileName) async {
    await _ready();
    final old = find(hash);
    if (old == null) return;
    final changed = old.fileIndex != fileIndex;
    await _replace(
      old.copyWith(
        fileIndex: fileIndex,
        fileName: fileName,
        positionS: changed ? 0 : null,
        durationS: changed ? () => null : null,
        watchedAt: DateTime.now().toUtc(),
        synced: false,
        startedUnsent: true,
      ),
    );
    await _serial(() => _push(hash));
  }

  Future<void> progress(
    String hash, {
    required int fileIndex,
    required String fileName,
    required int positionS,
    int? durationS,
  }) async {
    await _ready();
    final old = find(hash);
    if (old == null) return;
    final changed = old.fileIndex != fileIndex;
    await _replace(
      old.copyWith(
        fileIndex: fileIndex,
        fileName: fileName,
        positionS: positionS,
        durationS: changed || durationS != null ? () => durationS : null,
        synced: false,
      ),
    );
    await _serial(() => _push(hash));
  }

  Future<void> remove(String hash) async {
    await _ready();
    await _serial(() async {
      final entry = find(hash);
      if (entry == null) return;
      if (entry.synced || entry.onServer) {
        const failed = TorrentException(
          'Could not remove it from your server. '
          'Check the connection and try again.',
        );
        final client = await _client();
        if (client == null) throw failed;
        try {
          await client.deleteTorrent(hash);
        } on HomeflixApiException catch (e) {
          if (e.statusCode != 404) throw failed;
        } catch (_) {
          throw failed;
        }
      }
      await _commit(_list.where((t) => t.hash != hash));
    });
  }

  /// Sends what the server is missing, then takes its list.
  Future<void> refresh() async {
    await _ready();
    await _serial(() async {
      final client = await _client();
      if (client == null || !ref.mounted) return;
      for (final entry in _list.where((t) => !t.synced).toList()) {
        await _push(entry.hash);
      }
      final List<SavedTorrent> server;
      try {
        server = (await client.getTorrents())
            .map(SavedTorrent.fromJson)
            .nonNulls
            .map((t) => t.copyWith(synced: true, onServer: true))
            .toList();
      } catch (_) {
        return; // Offline or an older server: keep what is on this device.
      }
      final pending = _list.where((t) => !t.synced).toList();
      final kept = {for (final t in pending) t.hash};
      await _commit(
        [...pending, ...server.where((t) => !kept.contains(t.hash))],
      );
    });
  }
}

final savedTorrentsProvider =
    AsyncNotifierProvider<SavedTorrentsNotifier, List<SavedTorrent>>(
  SavedTorrentsNotifier.new,
);
