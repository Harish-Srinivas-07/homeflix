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

/// Stream source last picked in the player (`true` = Worker, `false` = R2
/// direct, `null` = build default). The shells load it at app start so the
/// player can read it synchronously and playback never waits on storage.
class PreferWorkerStreamNotifier extends AsyncNotifier<bool?> {
  @override
  Future<bool?> build() =>
      ref.read(secureStorageProvider).readPreferWorkerStream();

  Future<void> save(bool value) {
    state = AsyncData(value);
    return ref.read(secureStorageProvider).savePreferWorkerStream(value);
  }
}

final preferWorkerStreamProvider =
    AsyncNotifierProvider<PreferWorkerStreamNotifier, bool?>(
  PreferWorkerStreamNotifier.new,
);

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
    final storage = ref.read(secureStorageProvider);
    final current = state.value;
    // A token belongs to one Worker; never send it to another.
    final sameServer = current?.workerUrl == normalized;
    if (!sameServer) await storage.clearTvCredentials();
    await storage.saveTvWorkerUrl(normalized);
    state = AsyncData(
      TvCredentials(
        workerUrl: normalized,
        deviceToken: sameServer ? current?.deviceToken : null,
        deviceId: sameServer ? current?.deviceId : null,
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
