import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/theme.dart';
import '../core/updater.dart';
import '../core/config.dart';
import 'tv_home_screen.dart';
import 'tv_pairing_screen.dart';

/// Separate TV UI tree: view-only Netflix-style Android TV interface.
/// Contains no Admin screens, file pickers, or share intent handlers.
class TvShell extends ConsumerWidget {
  const TvShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final credsAsync = ref.watch(tvCredentialsProvider);
    // Warm the saved stream source before any player opens.
    ref.listen(preferWorkerStreamProvider, (_, _) {});

    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: HomeflixTheme.dark(isTv: true),
      builder: Dpad.wrap(),
      home: _TvUpdaterHost(
        child: credsAsync.when(
          loading: () => const HomeflixSplashView(),
          error: (_, _) => const TvPairingScreen(),
          data: (creds) =>
              creds.isPaired ? const TvHomeScreen() : const TvPairingScreen(),
        ),
      ),
    );
  }
}

/// Lives inside MaterialApp so Updater dialogs have a valid Navigator context.
class _TvUpdaterHost extends StatefulWidget {
  const _TvUpdaterHost({required this.child});

  final Widget child;

  @override
  State<_TvUpdaterHost> createState() => _TvUpdaterHostState();
}

class _TvUpdaterHostState extends State<_TvUpdaterHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => Updater.check(context, isTv: true),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
