import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:media_kit/media_kit.dart';

import 'core/device.dart';
import 'core/player_config.dart';
import 'core/providers.dart';
import 'tv/tv_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LucideIcons.forceCompileTimeTreeShaking();
  MediaKit.ensureInitialized();
  // Cap decoded image memory so poster/backdrop caches stay lean on Android TV.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 120;
  runApp(
    ProviderScope(
      overrides: [
        deviceFormFactorProvider.overrideWith(
          (ref) async => const DeviceFormFactor(
            isTv: true,
            deviceName: 'Android TV',
            hasLeanbackFeature: true,
          ),
        ),
        playbackEngineFactoryProvider.overrideWith(
          (ref) {
            final workerHost =
                ref.watch(tvCredentialsProvider).value?.workerUrl;
            return () => MediaKitPlaybackEngine(
                  enableDiskCache: true,
                  useParallelProxy: true,
                  proxyParallel: 8,
                  workerHost: workerHost,
                );
          },
        ),
      ],
      child: const _HomeflixTvApp(),
    ),
  );
}

class _HomeflixTvApp extends ConsumerWidget {
  const _HomeflixTvApp();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep deviceFormFactorProvider resolved so PlayerScreen sees isTv = true.
    ref.watch(deviceFormFactorProvider);
    return const TvShell();
  }
}
