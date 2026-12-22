import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../admin/admin_add_video_screen.dart';
import '../admin/admin_library_screen.dart';
import '../admin/admin_setup_screen.dart';
import '../admin/admin_tvs_screen.dart';
import '../admin/admin_uploads_screen.dart';
import '../core/about_screen.dart';
import '../core/providers.dart';
import '../core/share_intent.dart';
import '../core/theme.dart';
import '../core/updater.dart';
import '../torrent/mobile_torrents_screen.dart';
import '../torrent/torrent_link.dart';
import 'mobile_watch_screen.dart';

/// Separate Mobile UI tree: provides Netflix-style Watch playback + Admin
/// management, file picker, QR scanner, and Android Share Intent handling.
class MobileShell extends ConsumerStatefulWidget {
  const MobileShell({super.key, this.shareIntentService});

  final ShareIntentService? shareIntentService;

  @override
  ConsumerState<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends ConsumerState<MobileShell> {
  late final ShareIntentService _shareService =
      widget.shareIntentService ?? ShareIntentService();
  final ValueNotifier<String?> _sharedLink = ValueNotifier<String?>(null);
  final ValueNotifier<int> _uploadsRefreshTick = ValueNotifier<int>(0);
  StreamSubscription<String>? _shareSub;
  StreamSubscription<SharedFile>? _fileSub;
  final ValueNotifier<Object?> _sharedTorrent = ValueNotifier<Object?>(null);
  bool _torrentsOpen = false;

  int _index = 0;
  bool _initializedTab = false;

  @override
  void initState() {
    super.initState();
    _shareSub = _shareService.stream.listen((url) {
      if (!mounted) return;
      if (findMagnet(url) != null) {
        _openTorrent(url);
        return;
      }
      _sharedLink.value = url;
      setState(() => _index = 2);
    });
    _fileSub = _shareService.files.listen(_openTorrent);
    _shareService.init();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => Updater.check(context, isTv: false),
    );
  }

  /// Hands shared torrent input to the Torrents screen, opening it if needed.
  Future<void> _openTorrent(Object input) async {
    if (!mounted) return;
    _sharedTorrent.value = input;
    if (_torrentsOpen) return;
    _torrentsOpen = true;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MobileTorrentsScreen(shared: _sharedTorrent),
      ),
    );
    _torrentsOpen = false;
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _fileSub?.cancel();
    if (widget.shareIntentService == null) {
      _shareService.dispose();
    }
    _sharedLink.dispose();
    _uploadsRefreshTick.dispose();
    _sharedTorrent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final adminCredsAsync = ref.watch(adminCredentialsProvider);
    // Warm the saved stream source before any player opens.
    ref.listen(preferWorkerStreamProvider, (_, _) {});

    return adminCredsAsync.when(
      loading: () => const HomeflixSplashView(),
      error: (_, _) => const Scaffold(body: AdminSetupScreen()),
      data: (creds) {
        if (!_initializedTab) {
          _initializedTab = true;
          _index = creds.isConfigured ? 0 : 5;
        }

        final pages = [
          MobileWatchScreen(
            onOpenSetup: () => setState(() => _index = 5),
          ),
          const AdminLibraryScreen(),
          AdminAddVideoScreen(
            sharedLinkListenable: _sharedLink,
            onUploadStarted: () {
              _uploadsRefreshTick.value++;
              setState(() => _index = 3);
            },
          ),
          AdminUploadsScreen(refreshListenable: _uploadsRefreshTick),
          const AdminTvsScreen(),
          AdminSetupScreen(
            onSaved: () => setState(() => _index = 0),
          ),
        ];

        return Scaffold(
          backgroundColor: HomeflixColors.background,
          appBar: _index == 0
              ? null
              : AppBar(
                  backgroundColor: HomeflixColors.background,
                  title: const HomeflixWordmark(
                    fontSize: 20,
                    suffix: 'ADMIN',
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'About HomeFlix',
                      icon: const Icon(LucideIcons.info, size: 20),
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => const AboutScreen(isTv: false),
                        ),
                      ),
                    ),
                  ],
                ),
          body: IndexedStack(index: _index, children: pages),
          bottomNavigationBar: Container(
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: HomeflixColors.surfaceElevated),
              ),
            ),
            child: NavigationBar(
              backgroundColor: HomeflixColors.background,
              height: 64,
              selectedIndex: _index,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (idx) {
                if (idx == 3) {
                  _uploadsRefreshTick.value++;
                }
                setState(() => _index = idx);
              },
              destinations: const [
                NavigationDestination(
                  icon: Icon(LucideIcons.house),
                  selectedIcon: Icon(LucideIcons.house),
                  label: 'Watch',
                ),
                NavigationDestination(
                  icon: Icon(LucideIcons.library),
                  selectedIcon: Icon(LucideIcons.library),
                  label: 'Library',
                ),
                NavigationDestination(
                  icon: Icon(LucideIcons.circlePlus),
                  selectedIcon: Icon(LucideIcons.circlePlus),
                  label: 'Add',
                ),
                NavigationDestination(
                  icon: Icon(LucideIcons.cloudUpload),
                  selectedIcon: Icon(LucideIcons.cloudUpload),
                  label: 'Uploads',
                ),
                NavigationDestination(
                  icon: Icon(LucideIcons.tv),
                  selectedIcon: Icon(LucideIcons.tv),
                  label: 'TVs',
                ),
                NavigationDestination(
                  icon: Icon(LucideIcons.settings),
                  selectedIcon: Icon(LucideIcons.settings),
                  label: 'Setup',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
