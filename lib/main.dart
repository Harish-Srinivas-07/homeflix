import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:media_kit/media_kit.dart';

import 'core/config.dart';
import 'core/device.dart';
import 'core/theme.dart';
import 'mobile/mobile_shell.dart';
import 'tv/tv_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LucideIcons.forceCompileTimeTreeShaking();
  MediaKit.ensureInitialized();
  // Cap decoded image memory so poster/backdrop caches stay lean on Android TV.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 120;
  runApp(const ProviderScope(child: HomeflixApp()));
}

class HomeflixApp extends ConsumerWidget {
  const HomeflixApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deviceAsync = ref.watch(deviceFormFactorProvider);

    return deviceAsync.when(
      loading: () => MaterialApp(
        title: AppConfig.appName,
        debugShowCheckedModeBanner: false,
        theme: HomeflixTheme.dark(),
        home: const HomeflixSplashView(),
      ),
      error: (_, _) => _MobileApp(),
      data: (device) => device.isTv ? const TvShell() : _MobileApp(),
    );
  }
}

class _MobileApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: HomeflixTheme.dark(),
      home: const MobileShell(),
    );
  }
}
