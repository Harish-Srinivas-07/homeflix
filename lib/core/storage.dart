import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'config.dart';

class AdminCredentials {
  const AdminCredentials({
    required this.workerUrl,
    required this.adminToken,
  });

  final String workerUrl;
  final String adminToken;

  bool get isConfigured =>
      AppConfig.isConfiguredWorkerUrl(workerUrl) &&
      adminToken.isNotEmpty &&
      !adminToken.startsWith('REPLACE_WITH');
}

class TvCredentials {
  const TvCredentials({
    required this.workerUrl,
    this.deviceToken,
    this.deviceId,
  });

  final String workerUrl;
  final String? deviceToken;
  final String? deviceId;

  bool get hasWorkerUrl => AppConfig.isConfiguredWorkerUrl(workerUrl);

  bool get isPaired =>
      hasWorkerUrl && deviceToken != null && deviceToken!.isNotEmpty;
}

class SecureStorageService {
  const SecureStorageService([
    this._storage = const FlutterSecureStorage(),
  ]);

  final FlutterSecureStorage _storage;

  static const _keyAdminWorkerUrl = 'homeflix_admin_worker_url';
  static const _keyAdminToken = 'homeflix_admin_token';
  static const _keyTvWorkerUrl = 'homeflix_tv_worker_url';
  static const _keyTvDeviceToken = 'homeflix_tv_device_token';
  static const _keyTvDeviceId = 'homeflix_tv_device_id';
  static const _keyPreferWorkerStream = 'homeflix_prefer_worker_stream';

  /// Last stream source picked in the player: `true` = Worker `/stream`,
  /// `false` = R2 direct, `null` = never picked (use the build default).
  Future<bool?> readPreferWorkerStream() async {
    try {
      final raw = await _storage.read(key: _keyPreferWorkerStream);
      return raw == null ? null : raw == 'true';
    } catch (_) {
      return null; // A lost preference must never block playback.
    }
  }

  Future<void> savePreferWorkerStream(bool value) async {
    try {
      await _storage.write(key: _keyPreferWorkerStream, value: '$value');
    } catch (_) {}
  }

  /// Small settings and lists; a lost one must never block the app.
  Future<String?> readSetting(String name) async {
    try {
      return await _storage.read(key: 'homeflix_$name');
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSetting(String name, String value) async {
    try {
      await _storage.write(key: 'homeflix_$name', value: value);
    } catch (_) {}
  }

  Future<AdminCredentials> readAdminCredentials() async {
    final storedUrl = await _storage.read(key: _keyAdminWorkerUrl);
    final storedToken = await _storage.read(key: _keyAdminToken);
    final candidateUrl = (storedUrl != null && storedUrl.isNotEmpty)
        ? storedUrl
        : AppConfig.workerBaseUrl;
    return AdminCredentials(
      workerUrl: AppConfig.isConfiguredWorkerUrl(candidateUrl)
          ? AppConfig.normalizeWorkerUrl(candidateUrl)
          : '',
      adminToken: (storedToken != null && storedToken.isNotEmpty)
          ? storedToken
          : AppConfig.adminToken,
    );
  }

  Future<void> saveAdminCredentials({
    required String workerUrl,
    required String adminToken,
  }) async {
    final normalizedUrl = workerUrl.trim().replaceAll(RegExp(r'/+$'), '');
    await Future.wait([
      _storage.write(key: _keyAdminWorkerUrl, value: normalizedUrl),
      _storage.write(key: _keyAdminToken, value: adminToken.trim()),
    ]);
  }

  Future<void> clearAdminCredentials() async {
    await Future.wait([
      _storage.delete(key: _keyAdminWorkerUrl),
      _storage.delete(key: _keyAdminToken),
    ]);
  }

  Future<TvCredentials> readTvCredentials() async {
    final storedUrl = await _storage.read(key: _keyTvWorkerUrl);
    final deviceToken = await _storage.read(key: _keyTvDeviceToken);
    final deviceId = await _storage.read(key: _keyTvDeviceId);
    final candidateUrl = (storedUrl != null && storedUrl.isNotEmpty)
        ? storedUrl
        : AppConfig.workerBaseUrl;
    return TvCredentials(
      workerUrl: AppConfig.isConfiguredWorkerUrl(candidateUrl)
          ? AppConfig.normalizeWorkerUrl(candidateUrl)
          : '',
      deviceToken: deviceToken,
      deviceId: deviceId,
    );
  }

  Future<void> saveTvWorkerUrl(String workerUrl) async {
    final normalizedUrl = AppConfig.normalizeWorkerUrl(workerUrl);
    await _storage.write(key: _keyTvWorkerUrl, value: normalizedUrl);
  }

  Future<void> saveTvCredentials({
    required String workerUrl,
    required String deviceToken,
    String? deviceId,
  }) async {
    final normalizedUrl = workerUrl.trim().replaceAll(RegExp(r'/+$'), '');
    await Future.wait([
      _storage.write(key: _keyTvWorkerUrl, value: normalizedUrl),
      _storage.write(key: _keyTvDeviceToken, value: deviceToken.trim()),
      if (deviceId != null)
        _storage.write(key: _keyTvDeviceId, value: deviceId.trim()),
    ]);
  }

  Future<void> clearTvCredentials() async {
    await Future.wait([
      _storage.delete(key: _keyTvDeviceToken),
      _storage.delete(key: _keyTvDeviceId),
    ]);
  }
}
