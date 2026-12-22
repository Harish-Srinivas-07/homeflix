import 'subtitle_file.dart';

enum ItemKind {
  movie,
  episode;

  static ItemKind fromString(String? value) {
    return value == 'episode' ? ItemKind.episode : ItemKind.movie;
  }
}

enum ItemStatus {
  processing,
  ready,
  failed;

  static ItemStatus fromString(String? value) {
    switch (value) {
      case 'ready':
        return ItemStatus.ready;
      case 'failed':
        return ItemStatus.failed;
      default:
        return ItemStatus.processing;
    }
  }
}

enum JobStatus {
  pending,
  running,
  completed,
  failed;

  static JobStatus fromString(String? value) {
    switch (value) {
      case 'running':
        return JobStatus.running;
      case 'completed':
        return JobStatus.completed;
      case 'failed':
        return JobStatus.failed;
      default:
        return JobStatus.pending;
    }
  }
}

class MediaItem {
  const MediaItem({
    required this.id,
    required this.kind,
    required this.title,
    this.seriesTitle,
    this.year,
    this.overview,
    this.genres = const [],
    this.tmdbId,
    this.posterUrl,
    this.backdropUrl,
    this.r2Key,
    this.sizeBytes,
    this.durationS,
    this.season,
    this.episode,
    required this.status,
    required this.createdAt,
    this.positionS = 0,
  });

  final String id;
  final ItemKind kind;
  final String title;
  final String? seriesTitle;
  final int? year;
  final String? overview;
  final List<String> genres;
  final int? tmdbId;
  final String? posterUrl;
  final String? backdropUrl;
  final String? r2Key;
  final int? sizeBytes;
  final int? durationS;
  final int? season;
  final int? episode;
  final ItemStatus status;
  final String createdAt;
  final int positionS;

  String get displayTitle {
    if (kind == ItemKind.episode &&
        seriesTitle != null &&
        seriesTitle!.isNotEmpty) {
      return seriesTitle!;
    }
    return title;
  }

  String? get episodeLabel {
    if (kind != ItemKind.episode) return null;
    final parts = <String>[];
    if (season != null && episode != null) {
      parts.add(
        'S${season!.toString().padLeft(2, '0')}E${episode!.toString().padLeft(2, '0')}',
      );
    }
    final cleanTitle = title.trim();
    if (cleanTitle.isNotEmpty && cleanTitle != seriesTitle?.trim()) {
      parts.add(cleanTitle);
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  factory MediaItem.fromJson(Map<String, dynamic> json) {
    final rawGenres = json['genres'];
    final genres = rawGenres is List
        ? rawGenres.whereType<String>().toList()
        : const <String>[];

    return MediaItem(
      id: json['id'] as String,
      kind: ItemKind.fromString(json['kind'] as String?),
      title: (json['title'] as String?) ?? 'Untitled',
      seriesTitle: json['series_title'] as String?,
      year: (json['year'] as num?)?.toInt(),
      overview: json['overview'] as String?,
      genres: genres,
      tmdbId: (json['tmdb_id'] as num?)?.toInt(),
      posterUrl: json['poster_url'] as String?,
      backdropUrl: json['backdrop_url'] as String?,
      r2Key: json['r2_key'] as String?,
      sizeBytes: (json['size_bytes'] as num?)?.toInt(),
      durationS: (json['duration_s'] as num?)?.toInt(),
      season: (json['season'] as num?)?.toInt(),
      episode: (json['episode'] as num?)?.toInt(),
      status: ItemStatus.fromString(json['status'] as String?),
      createdAt: (json['created_at'] as String?) ?? '',
      positionS: (json['position_s'] as num?)?.toInt() ?? 0,
    );
  }
}

class ItemDetailResponse {
  const ItemDetailResponse({
    required this.item,
    this.episodes = const [],
  });

  final MediaItem item;
  final List<MediaItem> episodes;

  factory ItemDetailResponse.fromJson(Map<String, dynamic> json) {
    final rawEpisodes = json['episodes'];
    return ItemDetailResponse(
      item: MediaItem.fromJson(json['item'] as Map<String, dynamic>),
      episodes: rawEpisodes is List
          ? rawEpisodes
              .whereType<Map<String, dynamic>>()
              .map(MediaItem.fromJson)
              .toList()
          : const [],
    );
  }
}

class UploadJob {
  const UploadJob({
    required this.id,
    required this.sourceUrl,
    required this.itemId,
    this.itemTitle,
    required this.bytesDone,
    this.bytesTotal,
    required this.status,
    this.error,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String sourceUrl;
  final String itemId;
  final String? itemTitle;
  final int bytesDone;
  final int? bytesTotal;
  final JobStatus status;
  final String? error;
  final String createdAt;
  final String updatedAt;

  double? get progress {
    if (status == JobStatus.completed) return 1.0;
    if (bytesTotal == null || bytesTotal! <= 0) return null;
    return (bytesDone / bytesTotal!).clamp(0.0, 1.0);
  }

  factory UploadJob.fromJson(Map<String, dynamic> json) {
    return UploadJob(
      id: json['id'] as String,
      sourceUrl: (json['source_url'] as String?) ?? '',
      itemId: (json['item_id'] as String?) ?? '',
      itemTitle: json['item_title'] as String?,
      bytesDone: (json['bytes_done'] as num?)?.toInt() ?? 0,
      bytesTotal: (json['bytes_total'] as num?)?.toInt(),
      status: JobStatus.fromString(json['status'] as String?),
      error: json['error'] as String?,
      createdAt: (json['created_at'] as String?) ?? '',
      updatedAt: (json['updated_at'] as String?) ?? '',
    );
  }
}

class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.revoked,
  });

  final String id;
  final String name;
  final String createdAt;
  final bool revoked;

  factory PairedDevice.fromJson(Map<String, dynamic> json) {
    final revokedRaw = json['revoked'];
    return PairedDevice(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'TV Device',
      createdAt: (json['created_at'] as String?) ?? '',
      revoked: revokedRaw == true || revokedRaw == 1,
    );
  }
}

class LinkCheckResult {
  const LinkCheckResult({
    required this.url,
    required this.reachable,
    required this.status,
    this.sizeBytes,
    this.contentType,
    required this.acceptRanges,
    required this.faststartHint,
  });

  final String url;
  final bool reachable;
  final int status;
  final int? sizeBytes;
  final String? contentType;
  final bool acceptRanges;
  final String faststartHint;

  factory LinkCheckResult.fromJson(Map<String, dynamic> json) {
    return LinkCheckResult(
      url: (json['url'] as String?) ?? '',
      reachable: json['reachable'] == true,
      status: (json['status'] as num?)?.toInt() ?? 0,
      sizeBytes: (json['size_bytes'] as num?)?.toInt(),
      contentType: json['content_type'] as String?,
      acceptRanges: json['accept_ranges'] == true,
      faststartHint: (json['faststart_hint'] as String?) ?? 'unknown',
    );
  }
}

class TmdbSearchResult {
  const TmdbSearchResult({
    required this.tmdbId,
    required this.kind,
    required this.title,
    this.year,
    required this.overview,
    this.genres = const [],
    this.posterUrl,
    this.backdropUrl,
  });

  final int tmdbId;
  final ItemKind kind;
  final String title;
  final int? year;
  final String overview;
  final List<String> genres;
  final String? posterUrl;
  final String? backdropUrl;

  factory TmdbSearchResult.fromJson(Map<String, dynamic> json) {
    final rawGenres = json['genres'];
    return TmdbSearchResult(
      tmdbId: (json['tmdb_id'] as num).toInt(),
      kind: ItemKind.fromString(json['kind'] as String?),
      title: (json['title'] as String?) ?? 'Untitled',
      year: (json['year'] as num?)?.toInt(),
      overview: (json['overview'] as String?) ?? '',
      genres: rawGenres is List
          ? rawGenres.whereType<String>().toList()
          : const [],
      posterUrl: json['poster_url'] as String?,
      backdropUrl: json['backdrop_url'] as String?,
    );
  }
}

class PairingStartResponse {
  const PairingStartResponse({
    required this.code,
    required this.pollId,
    required this.expiresInS,
  });

  final String code;
  final String pollId;
  final int expiresInS;

  factory PairingStartResponse.fromJson(Map<String, dynamic> json) {
    return PairingStartResponse(
      code: json['code'] as String,
      pollId: json['poll_id'] as String,
      expiresInS: (json['expires_in_s'] as num?)?.toInt() ?? 600,
    );
  }
}

class PairingPollResponse {
  const PairingPollResponse({
    required this.status,
    this.deviceId,
    this.deviceToken,
  });

  final String status;
  final String? deviceId;
  final String? deviceToken;

  bool get isApproved => status == 'approved' && deviceToken != null;

  factory PairingPollResponse.fromJson(Map<String, dynamic> json) {
    return PairingPollResponse(
      status: (json['status'] as String?) ?? 'pending',
      deviceId: json['device_id'] as String?,
      deviceToken: json['device_token'] as String?,
    );
  }
}

typedef IntroTimes = ({Duration start, Duration end});

/// Where the player gets its video and saves the position: the Worker, or a
/// torrent on this device.
abstract interface class PlaybackSource {
  Future<PlaybackSession> getPlaybackSession(
    String itemId, {
    bool preferWorkerStream = false,
  });

  Future<void> saveProgress(String itemId, int positionS);
}

class PlaybackSession {
  const PlaybackSession({
    required this.itemId,
    required this.url,
    required this.expiresAt,
    required this.ttlS,
    required this.positionS,
    this.subtitles = const [],
    this.intro,
  });

  final String itemId;
  final String url;
  final String expiresAt;
  final int ttlS;
  final int positionS;

  /// Subtitle files saved for this video (empty on older Workers).
  final List<ExternalSubtitle> subtitles;

  /// Where this season's intro starts and ends, when someone marked it.
  final IntroTimes? intro;

  /// True when [url] is the Worker's signed `/stream` route. The Worker also
  /// returns this for a direct request when it has no R2 signing keys.
  bool get isWorkerStream => Uri.tryParse(url)?.path == '/stream';

  factory PlaybackSession.fromJson(Map<String, dynamic> json) {
    return PlaybackSession(
      itemId: json['item_id'] as String,
      url: json['url'] as String,
      expiresAt: (json['expires_at'] as String?) ?? '',
      ttlS: (json['ttl_s'] as num?)?.toInt() ?? 21600,
      positionS: (json['position_s'] as num?)?.toInt() ?? 0,
      subtitles: [
        if (json['subtitles'] case final List<dynamic> raw)
          for (final s in raw.whereType<Map<String, dynamic>>())
            if (s['url'] is String) ExternalSubtitle.fromJson(s),
      ],
      intro: switch (json['intro']) {
        {'start_s': final num start, 'end_s': final num end} => (
            start: Duration(seconds: start.toInt()),
            end: Duration(seconds: end.toInt()),
          ),
        _ => null,
      },
    );
  }
}

String formatBytes(int? bytes) {
  if (bytes == null || bytes < 0) return 'Unknown size';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var idx = 0;
  while (value >= 1024 && idx < units.length - 1) {
    value /= 1024;
    idx++;
  }
  return '${value.toStringAsFixed(idx >= 2 ? 2 : 0)} ${units[idx]}';
}

String formatDuration(Duration d) {
  final totalSeconds = d.inSeconds.clamp(0, 86400 * 10);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}
