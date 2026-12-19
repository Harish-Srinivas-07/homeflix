import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api_client.dart';
import 'config.dart';
import 'device.dart';
import 'player_config.dart';
import 'storage.dart';

final secureStorageProvider = Provider<SecureStorageService>(
  (ref) => const SecureStorageService(),
);

final playbackEngineFactoryProvider = Provider<PlaybackEngine Function()>((ref) {
  final isTv = ref.watch(deviceFormFactorProvider).value?.isTv ?? false;
  final workerHost = ref.watch(tvCredentialsProvider).value?.workerUrl;
  return () => MediaKitPlaybackEngine(
        enableDiskCache: isTv,
        useParallelProxy: AppConfig.useParallelProxy,
        proxyParallel: AppConfig.proxyParallel,
        workerHost: workerHost,
      );
});

class AdminCredentialsNotifier extends AsyncNotifier<AdminCredentials> {
  @override
  Future<AdminCredentials> build() {
    return ref.read(secureStorageProvider).readAdminCredentials();
  }

  Future<void> save({
    required String workerUrl,
    required String adminToken,
  }) async {
    await ref.read(secureStorageProvider).saveAdminCredentials(
          workerUrl: workerUrl,
          adminToken: adminToken,
        );
    state = AsyncData(
      AdminCredentials(
        workerUrl: workerUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        adminToken: adminToken.trim(),
      ),
    );
  }
}

final adminCredentialsProvider =
    AsyncNotifierProvider<AdminCredentialsNotifier, AdminCredentials>(
  AdminCredentialsNotifier.new,
);

final adminApiClientProvider = Provider<HomeflixApiClient?>((ref) {
  final creds = ref.watch(adminCredentialsProvider).value;
  if (creds == null || creds.workerUrl.isEmpty) return null;
  return HomeflixApiClient(
    baseUrl: creds.workerUrl,
    adminToken: creds.adminToken,
  );
});

class TvCredentialsNotifier extends AsyncNotifier<TvCredentials> {
  @override
  Future<TvCredentials> build() {
    return ref.read(secureStorageProvider).readTvCredentials();
  }

  Future<void> setWorkerUrl(String workerUrl) async {
    final normalized = workerUrl.trim().replaceAll(RegExp(r'/+$'), '');
    await ref.read(secureStorageProvider).saveTvWorkerUrl(normalized);
    final current = state.value;
    state = AsyncData(
      TvCredentials(
        workerUrl: normalized,
        deviceToken: current?.deviceToken,
        deviceId: current?.deviceId,
      ),
    );
  }

  Future<void> setPaired({
    required String workerUrl,
    required String deviceToken,
    String? deviceId,
  }) async {
    await ref.read(secureStorageProvider).saveTvCredentials(
          workerUrl: workerUrl,
          deviceToken: deviceToken,
          deviceId: deviceId,
        );
    state = AsyncData(
      TvCredentials(
        workerUrl: workerUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        deviceToken: deviceToken,
        deviceId: deviceId,
      ),
    );
  }

  Future<void> clearPairing() async {
    await ref.read(secureStorageProvider).clearTvCredentials();
    final current = state.value;
    state = AsyncData(
      TvCredentials(workerUrl: current?.workerUrl ?? ''),
    );
  }
}

final tvCredentialsProvider =
    AsyncNotifierProvider<TvCredentialsNotifier, TvCredentials>(
  TvCredentialsNotifier.new,
);

final tvApiClientProvider = Provider<HomeflixApiClient?>((ref) {
  final creds = ref.watch(tvCredentialsProvider).value;
  if (creds == null || !creds.hasWorkerUrl) return null;
  return HomeflixApiClient(
    baseUrl: creds.workerUrl,
    deviceToken: creds.deviceToken,
  );
});
