import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../env.dart';

class AdminCredentials {
  const AdminCredentials({
    required this.workerUrl,
    required this.adminToken,
  });

  final String workerUrl;
  final String adminToken;

  bool get isConfigured =>
      workerUrl.isNotEmpty &&
      !workerUrl.contains('your-subdomain') &&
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

  bool get isPaired =>
      workerUrl.isNotEmpty &&
      deviceToken != null &&
      deviceToken!.isNotEmpty;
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

  Future<AdminCredentials> readAdminCredentials() async {
    final storedUrl = await _storage.read(key: _keyAdminWorkerUrl);
    final storedToken = await _storage.read(key: _keyAdminToken);
    return AdminCredentials(
      workerUrl: (storedUrl != null && storedUrl.isNotEmpty)
          ? storedUrl
          : Env.workerBaseUrl,
      adminToken: (storedToken != null && storedToken.isNotEmpty)
          ? storedToken
          : Env.adminToken,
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
    return TvCredentials(
      workerUrl: (storedUrl != null && storedUrl.isNotEmpty)
          ? storedUrl
          : Env.workerBaseUrl,
      deviceToken: deviceToken,
      deviceId: deviceId,
    );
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
