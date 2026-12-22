import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/device.dart';
import '../core/library_view.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../player/player_screen.dart';
import '../torrent/mobile_torrents_screen.dart';
import 'mobile_details_screen.dart';
import 'mobile_search_screen.dart';
import 'mobile_widgets.dart';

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
  bool _loaded = false;
  int _loadSeq = 0;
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

    // Only the first load shows the skeleton; later ones keep the content.
    if (!_loaded) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final seq = ++_loadSeq;

    try {
      final results = await Future.wait([
        client.getItems(),
        client.getContinueWatching(),
      ]);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = results[0];
        _continueItems = results[1];
        _loading = false;
        _loaded = true;
        _error = null;
      });
    } on HomeflixApiException catch (e) {
      if (e.isDeviceRevoked) {
        _loaded = false;
        await ref.read(tvCredentialsProvider.notifier).clearPairing();
        if (mounted) setState(() => _loading = false);
        return;
      }
      if (!mounted || seq != _loadSeq) return;
      _loadFailed(e.message);
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      _loadFailed('$e');
    }
  }

  void _loadFailed(String message) {
    if (!_loaded) {
      setState(() {
        _error = message;
        _loading = false;
      });
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Could not refresh your library.'),
        action: SnackBarAction(
          label: 'Retry',
          onPressed: () {
            if (mounted) _loadLibrary();
          },
        ),
      ),
    );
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

  /// The library list may lack the watch position that /continue carries.
  MediaItem _withProgress(MediaItem item) => _continueItems.firstWhere(
        (c) => c.id == item.id,
        orElse: () => item,
      );

  Future<void> _openDetails(MediaItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => MobileDetailsScreen(initialItem: item)),
    );
    if (mounted) _loadLibrary();
  }

  Future<void> _playItem(MediaItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          item: item,
          seriesEpisodes: episodesOf(item, _items),
        ),
      ),
    );
    if (mounted) _loadLibrary();
  }

  @override
  Widget build(BuildContext context) {
    final tvCredsAsync = ref.watch(tvCredentialsProvider);
    final isPaired = tvCredsAsync.value?.isPaired ?? false;
    final heroHeight =
        (MediaQuery.sizeOf(context).height * 0.58).clamp(360.0, 520.0);

    // Don't flash the activation screen while saved credentials are read.
    if (tvCredsAsync.isLoading && !tvCredsAsync.hasValue) {
      return MobileHomeSkeleton(heroHeight: heroHeight);
    }

    if (!isPaired) {
      return SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: HomeflixWordmark(fontSize: 28),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Activate Watch on This Phone',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: HomeflixColors.textPrimary,
                  ),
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

    if (_loading) return MobileHomeSkeleton(heroHeight: heroHeight);

    if (_error != null) {
      return MobileMessage(
        message: _error!,
        color: HomeflixColors.accent,
        onRetry: _loadLibrary,
      );
    }

    final cards = collapseSeries(_filtered, continueItems: _continueItems);
    final showContinue =
        _filter == _MobileWatchFilter.all && _continueItems.isNotEmpty;
    final hero = showContinue
        ? _continueItems.first
        : cards.isEmpty
            ? null
            : _withProgress(cards.first);
    final genres = groupByGenre(cards);
    final genreRows = genres.entries
        .where((e) => genres.length == 1 || e.value.length >= 2);

    return Stack(
      children: [
        RefreshIndicator(
          color: HomeflixColors.accent,
          onRefresh: _loadLibrary,
          child: ListView(
            controller: _scrollCtrl,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(
              top: MediaQuery.paddingOf(context).top + 66,
              bottom: 24,
            ),
            children: [
              // Netflix mobile filter pills
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final (filter, label) in const [
                      (_MobileWatchFilter.all, 'All'),
                      (_MobileWatchFilter.movies, 'Movies'),
                      (_MobileWatchFilter.series, 'Series'),
                    ])
                      MobilePill(
                        label: label,
                        selected: _filter == filter,
                        onTap: () => setState(() => _filter = filter),
                      ),
                  ],
                ),
              ),
              if (hero == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 80, 24, 0),
                  child: Text(
                    switch (_filter) {
                      _MobileWatchFilter.all =>
                        'No videos yet. Add a video from the Add tab.',
                      _MobileWatchFilter.movies =>
                        'No movies yet. Add a video from the Add tab.',
                      _MobileWatchFilter.series =>
                        'No series yet. Add a video from the Add tab.',
                    },
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
                )
              else ...[
                _MobileHeroCard(
                  item: hero,
                  height: heroHeight,
                  onPlay: () => _playItem(hero),
                  onInfo: () => _openDetails(hero),
                ),
                if (showContinue)
                  _MobileContinueRow(
                    items: _continueItems,
                    onPlay: _playItem,
                    onInfo: _openDetails,
                  ),
              ],
              if (cards.isNotEmpty) ...[
                _MobilePosterRow(
                  title: 'Recently added',
                  items: cards,
                  onTap: _openDetails,
                ),
                for (final e in genreRows)
                  _MobilePosterRow(
                    title: e.key,
                    items: e.value,
                    onTap: _openDetails,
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
                const Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: HomeflixWordmark(fontSize: 21),
                  ),
                ),
                IconButton(
                  tooltip: 'Torrents',
                  icon: const Icon(
                    LucideIcons.magnet,
                    color: HomeflixColors.textPrimary,
                    size: 22,
                  ),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const MobileTorrentsScreen(),
                    ),
                  ),
                ),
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

class _MobileHeroCard extends StatelessWidget {
  const _MobileHeroCard({
    required this.item,
    required this.height,
    required this.onPlay,
    required this.onInfo,
  });

  final MediaItem item;
  final double height;
  final VoidCallback onPlay;
  final VoidCallback onInfo;

  Widget _button({
    required IconData icon,
    required String label,
    required Color background,
    required Color foreground,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 46,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        icon: Icon(icon, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (item.year != null) '${item.year}',
      ?runtimeLabel(item),
      ...item.genres.take(2),
    ].join(' · ');
    final ratio = watchedRatio(item);
    final left = timeLeftLabel(item);
    const small = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: HomeflixColors.textSecondary,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: GestureDetector(
        onTap: onInfo,
        child: Container(
          height: height,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: HomeflixColors.surface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              MobileArtwork(url: item.posterUrl ?? item.backdropUrl),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.3, 1.0],
                    colors: [Colors.transparent, Color(0xF5141414)],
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
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                    ],
                    if (ratio != null) ...[
                      const SizedBox(height: 10),
                      MobileProgressBar(value: ratio),
                      if (left != null) ...[
                        const SizedBox(height: 4),
                        Text(left, style: small),
                      ],
                    ],
                    const SizedBox(height: 12),
                    _button(
                      icon: LucideIcons.play,
                      label: item.positionS > 0 ? 'Resume' : 'Play',
                      background: HomeflixColors.textPrimary,
                      foreground: HomeflixColors.background,
                      onPressed: onPlay,
                    ),
                    const SizedBox(height: 8),
                    _button(
                      icon: LucideIcons.info,
                      label: 'More info',
                      background: HomeflixColors.moreInfoFill,
                      foreground: HomeflixColors.textPrimary,
                      onPressed: onInfo,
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

class _RowTitle extends StatelessWidget {
  const _RowTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w600,
          color: HomeflixColors.textPrimary,
        ),
      ),
    );
  }
}

class _MobileContinueRow extends StatelessWidget {
  const _MobileContinueRow({
    required this.items,
    required this.onPlay,
    required this.onInfo,
  });

  final List<MediaItem> items;
  final ValueChanged<MediaItem> onPlay;
  final ValueChanged<MediaItem> onInfo;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _RowTitle('Continue watching'),
          // A Row (not a fixed-height list) so large text can grow the card.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: _ContinueCard(
                      key: ValueKey('continue-${item.id}'),
                      item: item,
                      onPlay: () => onPlay(item),
                      onInfo: () => onInfo(item),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({
    super.key,
    required this.item,
    required this.onPlay,
    required this.onInfo,
  });

  final MediaItem item;
  final VoidCallback onPlay;
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context) {
    final ratio = watchedRatio(item);
    final episode = item.season != null && item.episode != null
        ? 'S${'${item.season}'.padLeft(2, '0')}'
            'E${'${item.episode}'.padLeft(2, '0')}'
        : null;
    final subtitle = [?episode, ?timeLeftLabel(item)].join(' · ');

    return SizedBox(
      width: 220,
      child: Material(
        color: HomeflixColors.surface,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              label: 'Play ${item.displayTitle}',
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileArtwork(url: item.backdropUrl ?? item.posterUrl),
                    const Center(
                      child: CircleAvatar(
                        radius: 22,
                        backgroundColor: Color(0xAA141414),
                        child: Icon(
                          LucideIcons.play,
                          size: 20,
                          color: HomeflixColors.textPrimary,
                        ),
                      ),
                    ),
                    if (ratio != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: MobileProgressBar(value: ratio),
                      ),
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(onTap: onPlay),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onPlay,
                    excludeFromSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 0, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: HomeflixColors.textPrimary,
                            ),
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: HomeflixColors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'More info about ${item.displayTitle}',
                  icon: const Icon(
                    LucideIcons.info,
                    size: 20,
                    color: HomeflixColors.textSecondary,
                  ),
                  onPressed: onInfo,
                ),
              ],
            ),
          ],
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
  });

  final String title;
  final List<MediaItem> items;
  final ValueChanged<MediaItem> onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RowTitle(title),
          SizedBox(
            height: 174,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, index) => SizedBox(
                width: 116,
                child: MobilePosterCard(
                  item: items[index],
                  onTap: () => onTap(items[index]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
