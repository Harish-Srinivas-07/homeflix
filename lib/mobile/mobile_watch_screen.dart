import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/device.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import 'mobile_details_screen.dart';
import 'mobile_player_screen.dart';
import 'mobile_search_screen.dart';

enum _MobileWatchFilter { all, movies, series }

class MobileWatchScreen extends ConsumerStatefulWidget {
  const MobileWatchScreen({
    super.key,
    this.onOpenSetup,
  });

  final VoidCallback? onOpenSetup;

  @override
  ConsumerState<MobileWatchScreen> createState() => _MobileWatchScreenState();
}

class _MobileWatchScreenState extends ConsumerState<MobileWatchScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  _MobileWatchFilter _filter = _MobileWatchFilter.all;
  List<MediaItem> _items = const [];
  List<MediaItem> _continueItems = const [];
  bool _loading = true;
  bool _enablingSelfWatch = false;
  bool _scrolled = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _loadOrAutoPair();
  }

  void _onScroll() {
    final next = _scrollCtrl.hasClients && _scrollCtrl.offset > 24;
    if (next != _scrolled) {
      setState(() => _scrolled = next);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadOrAutoPair() async {
    final tvCreds = await ref.read(tvCredentialsProvider.future);
    if (!mounted) return;

    if (!tvCreds.isPaired) {
      final adminCreds = ref.read(adminCredentialsProvider).value;
      if (adminCreds != null && adminCreds.isConfigured) {
        await _enableSelfWatch();
        return;
      }
      setState(() => _loading = false);
      return;
    }

    await _loadLibrary();
  }

  Future<void> _enableSelfWatch() async {
    final adminClient = ref.read(adminApiClientProvider);
    final adminCreds = ref.read(adminCredentialsProvider).value;
    if (adminClient == null || adminCreds == null || !adminCreds.isConfigured) {
      widget.onOpenSetup?.call();
      return;
    }

    setState(() {
      _enablingSelfWatch = true;
      _error = null;
    });

    try {
      final deviceInfo = ref.read(deviceFormFactorProvider).value;
      final registered = await adminClient.registerSelfDevice(
        name: deviceInfo?.deviceName ?? 'Admin Phone',
      );
      await ref.read(tvCredentialsProvider.notifier).setPaired(
            workerUrl: adminCreds.workerUrl,
            deviceToken: registered.deviceToken,
            deviceId: registered.deviceId,
          );
      if (!mounted) return;
      setState(() => _enablingSelfWatch = false);
      await _loadLibrary();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _enablingSelfWatch = false;
        _loading = false;
        _error = 'Could not authorize mobile playback: $e';
      });
    }
  }

  Future<void> _loadLibrary() async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) {
      setState(() => _loading = false);
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final results = await Future.wait([
        client.getItems(),
        client.getContinueWatching(),
      ]);
      if (!mounted) return;
      setState(() {
        _items = results[0];
        _continueItems = results[1];
        _loading = false;
      });
    } on HomeflixApiException catch (e) {
      if (e.isUnauthorized) {
        await ref.read(tvCredentialsProvider.notifier).clearPairing();
        if (mounted) setState(() => _loading = false);
        return;
      }
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  List<MediaItem> get _filtered {
    switch (_filter) {
      case _MobileWatchFilter.all:
        return _items;
      case _MobileWatchFilter.movies:
        return _items.where((i) => i.kind == ItemKind.movie).toList();
      case _MobileWatchFilter.series:
        return _items.where((i) => i.kind == ItemKind.episode).toList();
    }
  }

  Map<String, List<MediaItem>> _groupByGenre(List<MediaItem> list) {
    final map = <String, List<MediaItem>>{};
    for (final item in list) {
      for (final g in item.genres) {
        map.putIfAbsent(g, () => []).add(item);
      }
    }
    return map;
  }

  Future<void> _openDetails(MediaItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => MobileDetailsScreen(initialItem: item)),
    );
    _loadLibrary();
  }

  Future<void> _playItem(MediaItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => MobilePlayerScreen(item: item)),
    );
    _loadLibrary();
  }

  @override
  Widget build(BuildContext context) {
    final tvCreds = ref.watch(tvCredentialsProvider).value;
    final isPaired = tvCreds?.isPaired ?? false;

    if (!isPaired) {
      return SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const HomeflixWordmark(fontSize: 28),
                const SizedBox(height: 20),
                const Text(
                  'Activate Watch on This Phone',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Configure your Worker URL & Admin token in Setup to unlock streaming on this device.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: HomeflixColors.textSecondary),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: HomeflixColors.accent),
                  ),
                ],
                const SizedBox(height: 20),
                SizedBox(
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _enablingSelfWatch ? null : _enableSelfWatch,
                    child: Text(
                      _enablingSelfWatch
                          ? 'Activating...'
                          : 'Activate Watch',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: HomeflixColors.accent),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: HomeflixColors.accent),
              ),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _loadLibrary, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    final filtered = _filtered;
    final hero = filtered.isNotEmpty ? filtered.first : null;
    final genres = _groupByGenre(filtered);

    return Stack(
      children: [
        RefreshIndicator(
          color: HomeflixColors.accent,
          onRefresh: _loadLibrary,
          child: ListView(
            controller: _scrollCtrl,
            padding: EdgeInsets.only(
              top: MediaQuery.paddingOf(context).top + 64,
              bottom: 24,
            ),
            children: [
              // Netflix mobile filter pills
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Row(
                  children: [
                    _NetflixPill(
                      label: 'All',
                      selected: _filter == _MobileWatchFilter.all,
                      onTap: () =>
                          setState(() => _filter = _MobileWatchFilter.all),
                    ),
                    const SizedBox(width: 8),
                    _NetflixPill(
                      label: 'Movies',
                      selected: _filter == _MobileWatchFilter.movies,
                      onTap: () =>
                          setState(() => _filter = _MobileWatchFilter.movies),
                    ),
                    const SizedBox(width: 8),
                    _NetflixPill(
                      label: 'Series',
                      selected: _filter == _MobileWatchFilter.series,
                      onTap: () =>
                          setState(() => _filter = _MobileWatchFilter.series),
                    ),
                  ],
                ),
              ),
              if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 120),
                  child: Center(
                    child: Text(
                      'No ready videos yet.',
                      style: TextStyle(color: HomeflixColors.textSecondary),
                    ),
                  ),
                )
              else ...[
                if (hero != null)
                  _MobileHeroCard(
                    item: hero,
                    onPlay: () => _playItem(hero),
                    onInfo: () => _openDetails(hero),
                  ),
                if (_filter == _MobileWatchFilter.all &&
                    _continueItems.isNotEmpty)
                  _MobilePosterRow(
                    title: 'Continue Watching',
                    items: _continueItems,
                    isContinueRow: true,
                    onTap: _openDetails,
                  ),
                _MobilePosterRow(
                  title: 'Recently Added',
                  items: filtered,
                  showNewBadge: true,
                  onTap: _openDetails,
                ),
                ...genres.entries.map(
                  (e) => _MobilePosterRow(
                    title: e.key,
                    items: e.value,
                    onTap: _openDetails,
                  ),
                ),
              ],
            ],
          ),
        ),

        // Netflix-style translucent-to-solid top nav bar
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + 8,
              8,
              10,
            ),
            decoration: BoxDecoration(
              gradient: _scrolled
                  ? null
                  : const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xE6141414), Colors.transparent],
                    ),
              color: _scrolled ? HomeflixColors.background : null,
            ),
            child: Row(
              children: [
                const HomeflixWordmark(fontSize: 21),
                const Spacer(),
                IconButton(
                  tooltip: 'Search',
                  icon: const Icon(
                    LucideIcons.search,
                    color: HomeflixColors.textPrimary,
                    size: 22,
                  ),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const MobileSearchScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NetflixPill extends StatelessWidget {
  const _NetflixPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? HomeflixColors.textPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(9999),
          border: Border.all(
            color: selected
                ? HomeflixColors.textPrimary
                : HomeflixColors.textMuted,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected
                ? HomeflixColors.background
                : HomeflixColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _MobileHeroCard extends StatelessWidget {
  const _MobileHeroCard({
    required this.item,
    required this.onPlay,
    required this.onInfo,
  });

  final MediaItem item;
  final VoidCallback onPlay;
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context) {
    final artwork = item.posterUrl ?? item.backdropUrl;
    final tags = <String>[
      if (item.year != null) '${item.year}',
      ...item.genres.take(3),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: GestureDetector(
        onTap: onInfo,
        child: Container(
          height: 410,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: HomeflixColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HomeflixColors.divider),
            boxShadow: const [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 24,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (artwork != null && artwork.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: artwork,
                  fit: BoxFit.cover,
                )
              else
                Container(color: HomeflixColors.surfaceElevated),
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.35, 1.0],
                    colors: [
                      Colors.transparent,
                      Color(0xF5141414),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      item.displayTitle,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        tags.join('  •  '),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: ElevatedButton.icon(
                              onPressed: onPlay,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: HomeflixColors.textPrimary,
                                foregroundColor: HomeflixColors.background,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                              icon: const Icon(LucideIcons.play, size: 18),
                              label: Text(
                                item.positionS > 0 ? 'Resume' : 'Play',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: ElevatedButton.icon(
                              onPressed: onInfo,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: HomeflixColors.moreInfoFill,
                                foregroundColor: HomeflixColors.textPrimary,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                              icon: const Icon(LucideIcons.info, size: 18),
                              label: const Text(
                                'More Info',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobilePosterRow extends StatelessWidget {
  const _MobilePosterRow({
    required this.title,
    required this.items,
    required this.onTap,
    this.isContinueRow = false,
    this.showNewBadge = false,
  });

  final String title;
  final List<MediaItem> items;
  final ValueChanged<MediaItem> onTap;
  final bool isContinueRow;
  final bool showNewBadge;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w600,
                color: HomeflixColors.textPrimary,
              ),
            ),
          ),
          SizedBox(
            height: isContinueRow ? 196 : 170,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, index) {
                final item = items[index];
                final progressRatio = (item.positionS > 0 &&
                        item.durationS != null &&
                        item.durationS! > 0)
                    ? (item.positionS / item.durationS!).clamp(0.0, 1.0)
                    : null;

                return GestureDetector(
                  onTap: () => onTap(item),
                  child: SizedBox(
                    width: 114,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (item.posterUrl != null &&
                                    item.posterUrl!.isNotEmpty)
                                  CachedNetworkImage(
                                    imageUrl: item.posterUrl!,
                                    fit: BoxFit.cover,
                                  )
                                else
                                  Container(
                                    color: HomeflixColors.surface,
                                    padding: const EdgeInsets.all(8),
                                    alignment: Alignment.center,
                                    child: Text(
                                      item.displayTitle,
                                      textAlign: TextAlign.center,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: HomeflixColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                if (showNewBadge && index < 3)
                                  Positioned(
                                    top: 6,
                                    left: 6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: HomeflixColors.accent,
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                      child: const Text(
                                        'NEW',
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w800,
                                          color: HomeflixColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                if (isContinueRow)
                                  Center(
                                    child: Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: const Color(0xAA141414),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: HomeflixColors.textPrimary,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: const Icon(
                                        LucideIcons.play,
                                        size: 18,
                                        color: HomeflixColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                if (progressRatio != null)
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    child: LinearProgressIndicator(
                                      value: progressRatio,
                                      minHeight: 4,
                                      backgroundColor:
                                          HomeflixColors.emptyTrack,
                                      valueColor:
                                          const AlwaysStoppedAnimation<Color>(
                                        HomeflixColors.accent,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (isContinueRow)
                          Container(
                            height: 28,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: const BoxDecoration(
                              color: HomeflixColors.surface,
                              borderRadius: BorderRadius.vertical(
                                bottom: Radius.circular(4),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.episodeLabel ?? item.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: HomeflixColors.textSecondary,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  LucideIcons.info,
                                  size: 14,
                                  color: HomeflixColors.textSecondary,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
