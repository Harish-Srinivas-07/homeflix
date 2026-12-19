import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/theme.dart';
import '../env.dart';
import 'tv_home_screen.dart';
import 'tv_pairing_screen.dart';

/// Separate TV UI tree: view-only Netflix-style Android TV interface.
/// Contains no Admin screens, file pickers, or share intent handlers.
class TvShell extends ConsumerWidget {
  const TvShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final credsAsync = ref.watch(tvCredentialsProvider);

    return MaterialApp(
      title: Env.appName,
      debugShowCheckedModeBanner: false,
      theme: HomeflixTheme.dark(isTv: true),
      builder: Dpad.wrap(),
      home: credsAsync.when(
        loading: () => const HomeflixSplashView(),
        error: (_, _) => const TvPairingScreen(),
        data: (creds) =>
            creds.isPaired ? const TvHomeScreen() : const TvPairingScreen(),
      ),
    );
  }
}
