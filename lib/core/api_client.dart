import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'models.dart';
import 'subtitle_file.dart';

class HomeflixApiException implements Exception {
  const HomeflixApiException({
    required this.message,
    this.statusCode,
    this.code,
  });

  final String message;
  final int? statusCode;
  final String? code;

  /// True only when the Worker itself says this device was revoked. Other
  /// 401/403 replies (a firewall, a proxy) must not sign the device out.
  bool get isDeviceRevoked =>
      statusCode == 401 && code == 'device_unauthorized';

  @override
  String toString() =>
      'HomeflixApiException(statusCode: $statusCode, code: $code, message: $message)';
}

class HomeflixApiClient implements PlaybackSource {
  HomeflixApiClient({
    required String baseUrl,
    Dio? dio,
    this.adminToken,
    this.deviceToken,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: baseUrl.replaceAll(RegExp(r'/+$'), ''),
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                headers: const {'Accept': 'application/json'},
              ),
            );

  final Dio _dio;
  final String? adminToken;
  final String? deviceToken;

  Options _adminOptions([String? contentType]) => Options(
        headers: {
          if (adminToken != null && adminToken!.isNotEmpty)
            'Authorization': 'Bearer $adminToken',
        },
        contentType: contentType,
      );

  Options _deviceOptions() => Options(
        headers: {
          if (deviceToken != null && deviceToken!.isNotEmpty)
            'Authorization': 'Bearer $deviceToken',
        },
      );

  Never _rethrow(DioException err) {
    final data = err.response?.data;
    final status = err.response?.statusCode;
    // Dio's own messages are paragraphs of developer text.
    String msg = status != null
        ? 'Your server replied with an error (HTTP $status).'
        : 'Could not reach your server. Check the internet connection.';
    String? code;
    if (data is Map<String, dynamic>) {
      if (data['error'] is String) msg = data['error'] as String;
      if (data['code'] is String) code = data['code'] as String;
    }
    throw HomeflixApiException(
      message: msg,
      statusCode: status,
      code: code,
    );
  }

  Future<Map<String, dynamic>> _requestJson(
    Future<Response<dynamic>> Function() call,
  ) async {
    try {
      final resp = await call();
      if (resp.data is Map<String, dynamic>) {
        return resp.data as Map<String, dynamic>;
      }
      throw const HomeflixApiException(message: 'Unexpected response format');
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  // ---------------------------------------------------------------------------
  // Health & Pairing
  // ---------------------------------------------------------------------------
  Future<bool> checkHealth() async {
    final data = await _requestJson(() => _dio.get<dynamic>('/health'));
    return data['ok'] == true;
  }

  Future<PairingStartResponse> startPairing() async {
    final data = await _requestJson(() => _dio.post<dynamic>('/pair/start'));
    return PairingStartResponse.fromJson(data);
  }

  /// Confirms that the token from [pollPairing] is stored on this TV.
  Future<void> ackPairing(String pollId) => _requestJson(
        () => _dio.post<dynamic>('/pair/ack', data: {'poll_id': pollId}),
      );

  Future<PairingPollResponse> pollPairing(String pollId) async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/pair/poll',
        queryParameters: {'poll_id': pollId},
      ),
    );
    return PairingPollResponse.fromJson(data);
  }

  // ---------------------------------------------------------------------------
  // TV Endpoints
  // ---------------------------------------------------------------------------
  Future<List<MediaItem>> getItems({ItemKind? kind, String? query}) async {
    final params = <String, dynamic>{};
    if (kind != null) params['kind'] = kind.name;
    if (query != null && query.trim().isNotEmpty) params['q'] = query.trim();

    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/items',
        queryParameters: params.isEmpty ? null : params,
        options: _deviceOptions(),
      ),
    );
    final raw = data['items'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(MediaItem.fromJson)
        .toList();
  }

  Future<ItemDetailResponse> getItemDetail(String itemId) async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/items/$itemId',
        options: _deviceOptions(),
      ),
    );
    return ItemDetailResponse.fromJson(data);
  }

  @override
  Future<PlaybackSession> getPlaybackSession(
    String itemId, {
    bool preferWorkerStream = false,
  }) async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/items/$itemId/play',
        queryParameters:
            preferWorkerStream ? const {'mode': 'stream'} : null,
        options: _deviceOptions(),
      ),
    );
    return PlaybackSession.fromJson(data);
  }

  @override
  Future<void> saveProgress(String itemId, int positionS) async {
    await _requestJson(
      () => _dio.put<dynamic>(
        '/items/$itemId/progress',
        data: {'position_s': positionS},
        options: _deviceOptions(),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Saved torrents (shared by every paired TV and phone)
  // ---------------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> getTorrents() async {
    final data = await _requestJson(
      () => _dio.get<dynamic>('/torrents', options: _deviceOptions()),
    );
    final raw = data['torrents'];
    return raw is List ? raw.whereType<Map<String, dynamic>>().toList() : [];
  }

  /// Creates or updates a torrent. Only the keys in [fields] change; `magnet`
  /// and `name` are required the first time.
  Future<void> putTorrent(String hash, Map<String, dynamic> fields) =>
      _requestJson(
        () => _dio.put<dynamic>(
          '/torrents/$hash',
          data: fields,
          options: _deviceOptions(),
        ),
      );

  Future<void> deleteTorrent(String hash) => _requestJson(
        () => _dio.delete<dynamic>(
          '/torrents/$hash',
          options: _deviceOptions(),
        ),
      );

  Future<List<MediaItem>> getContinueWatching() async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/continue',
        options: _deviceOptions(),
      ),
    );
    final raw = data['items'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(MediaItem.fromJson)
        .toList();
  }

  // ---------------------------------------------------------------------------
  // Admin Endpoints
  // ---------------------------------------------------------------------------
  Future<LinkCheckResult> checkLink(String sourceUrl) async {
    final data = await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/check-link',
        data: {'source_url': sourceUrl.trim()},
        options: _adminOptions(),
      ),
    );
    return LinkCheckResult.fromJson(data);
  }

  Future<List<TmdbSearchResult>> searchTmdb(String query) async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/admin/tmdb/search',
        queryParameters: {'q': query.trim()},
        options: _adminOptions(),
      ),
    );
    final raw = data['results'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(TmdbSearchResult.fromJson)
        .toList();
  }

  Future<({String r2Key, String posterUrl, String? previewUrl})> uploadPoster(
    Uint8List bytes, {
    String contentType = 'image/jpeg',
  }) async {
    final data = await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/posters',
        data: Stream.fromIterable([bytes]),
        options: Options(
          headers: {
            if (adminToken != null && adminToken!.isNotEmpty)
              'Authorization': 'Bearer $adminToken',
            'Content-Type': contentType,
            'Content-Length': bytes.length,
          },
        ),
      ),
    );
    return (
      r2Key: data['r2_key'] as String,
      posterUrl: data['poster_url'] as String,
      previewUrl: data['preview_url'] as String?,
    );
  }

  Future<List<MediaItem>> getAdminItems() async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/admin/items',
        options: _adminOptions(),
      ),
    );
    final raw = data['items'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(MediaItem.fromJson)
        .toList();
  }

  Future<MediaItem> updateItem(
    String itemId,
    Map<String, dynamic> fields,
  ) async {
    final data = await _requestJson(
      () => _dio.patch<dynamic>(
        '/admin/items/$itemId',
        data: fields,
        options: _adminOptions(),
      ),
    );
    return MediaItem.fromJson(data['item'] as Map<String, dynamic>);
  }

  Future<void> deleteItem(String itemId) async {
    await _requestJson(
      () => _dio.delete<dynamic>(
        '/admin/items/$itemId',
        options: _adminOptions(),
      ),
    );
  }

  /// Marks the intro for every episode of [itemId]'s season; null clears it.
  Future<void> setIntro(String itemId, IntroTimes? intro) => _requestJson(
        () => _dio.put<dynamic>(
          '/admin/items/$itemId/intro',
          data: {
            'start_s': intro?.start.inSeconds,
            'end_s': intro?.end.inSeconds,
          },
          options: _adminOptions(),
        ),
      );

  Future<List<ExternalSubtitle>> getSubtitles(String itemId) async {
    final data = await _subtitleCall(
      () => _dio.get<dynamic>(
        '/admin/items/$itemId/subtitles',
        options: _adminOptions(),
      ),
    );
    final raw = data['subtitles'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ExternalSubtitle.fromJson)
        .toList();
  }

  Future<void> uploadSubtitle(String itemId, ExternalSubtitle sub) async {
    await _subtitleCall(
      () => _dio.post<dynamic>(
        '/admin/items/$itemId/subtitles',
        queryParameters: {
          'label': sub.label,
          'language': ?sub.language,
        },
        data: sub.text,
        options: _adminOptions('text/plain; charset=utf-8'),
      ),
    );
  }

  Future<void> deleteSubtitle(String subtitleId) async {
    await _subtitleCall(
      () => _dio.delete<dynamic>(
        '/admin/subtitles/$subtitleId',
        options: _adminOptions(),
      ),
    );
  }

  /// A Worker deployed before subtitle support has no such route.
  Future<Map<String, dynamic>> _subtitleCall(
    Future<Response<dynamic>> Function() call,
  ) async {
    try {
      return await _requestJson(call);
    } on HomeflixApiException catch (e) {
      if (e.message != 'Route not found') rethrow;
      throw const FormatException(
        'Your Worker needs an update before it can save subtitles.',
      );
    }
  }

  Future<UploadJob> startUpload({
    required String sourceUrl,
    required ItemKind kind,
    required String title,
    String? seriesTitle,
    int? year,
    String? overview,
    List<String> genres = const [],
    int? tmdbId,
    String? posterUrl,
    String? backdropUrl,
    int? durationS,
    int? season,
    int? episode,
  }) async {
    final data = await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/upload',
        data: {
          'source_url': sourceUrl.trim(),
          'kind': kind.name,
          'title': title.trim(),
          if (seriesTitle != null && seriesTitle.trim().isNotEmpty)
            'series_title': seriesTitle.trim(),
          'year': ?year,
          if (overview != null && overview.trim().isNotEmpty)
            'overview': overview.trim(),
          'genres': genres,
          'tmdb_id': ?tmdbId,
          if (posterUrl != null && posterUrl.trim().isNotEmpty)
            'poster_url': posterUrl.trim(),
          if (backdropUrl != null && backdropUrl.trim().isNotEmpty)
            'backdrop_url': backdropUrl.trim(),
          'duration_s': ?durationS,
          'season': ?season,
          'episode': ?episode,
        },
        options: _adminOptions(),
      ),
    );
    return UploadJob.fromJson(data['job'] as Map<String, dynamic>);
  }

  Future<List<UploadJob>> getJobs() async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/admin/jobs',
        options: _adminOptions(),
      ),
    );
    final raw = data['jobs'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(UploadJob.fromJson)
        .toList();
  }

  Future<UploadJob> getJob(String jobId) async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/admin/jobs/$jobId',
        options: _adminOptions(),
      ),
    );
    return UploadJob.fromJson(data['job'] as Map<String, dynamic>);
  }

  Future<UploadJob> stepJob(String jobId) async {
    final data = await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/jobs/$jobId/step',
        options: Options(
          headers: {
            if (adminToken != null && adminToken!.isNotEmpty)
              'Authorization': 'Bearer $adminToken',
          },
          receiveTimeout: const Duration(seconds: 60),
        ),
      ),
    );
    return UploadJob.fromJson(data['job'] as Map<String, dynamic>);
  }

  Future<UploadJob> cancelJob(String jobId) async {
    final data = await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/jobs/$jobId/cancel',
        options: _adminOptions(),
      ),
    );
    return UploadJob.fromJson(data['job'] as Map<String, dynamic>);
  }

  Future<void> retryJob(String jobId, {String? sourceUrl}) async {
    await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/jobs/$jobId/retry',
        data: {
          if (sourceUrl != null && sourceUrl.trim().isNotEmpty)
            'source_url': sourceUrl.trim(),
        },
        options: _adminOptions(),
      ),
    );
  }

  Future<PairedDevice> claimPairingCode({
    required String code,
    required String deviceName,
  }) async {
    final data = await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/pair/claim',
        data: {'code': code.trim(), 'name': deviceName.trim()},
        options: _adminOptions(),
      ),
    );
    return PairedDevice.fromJson(data['device'] as Map<String, dynamic>);
  }

  Future<({String deviceId, String deviceToken, String name})>
      registerSelfDevice({String name = 'Admin Phone'}) async {
    final data = await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/devices/self',
        data: {'name': name},
        options: _adminOptions(),
      ),
    );
    return (
      deviceId: data['device_id'] as String,
      deviceToken: data['device_token'] as String,
      name: (data['name'] as String?) ?? name,
    );
  }

  Future<List<PairedDevice>> getDevices() async {
    final data = await _requestJson(
      () => _dio.get<dynamic>(
        '/admin/devices',
        options: _adminOptions(),
      ),
    );
    final raw = data['devices'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PairedDevice.fromJson)
        .toList();
  }

  Future<void> revokeDevice(String deviceId) async {
    await _requestJson(
      () => _dio.post<dynamic>(
        '/admin/devices/$deviceId/revoke',
        options: _adminOptions(),
      ),
    );
  }

  Future<void> deleteDevice(String deviceId) async {
    await _requestJson(
      () => _dio.delete<dynamic>(
        '/admin/devices/$deviceId',
        options: _adminOptions(),
      ),
    );
  }
}
