import 'package:cached_network_image/cached_network_image.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/about_screen.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../player/player_screen.dart';
import 'tv_details_screen.dart';
import 'tv_search_screen.dart';
import 'tv_widgets.dart';

enum _TvNavTab { home, movies, series }

class TvHomeScreen extends ConsumerStatefulWidget {
  const TvHomeScreen({super.key});

  @override
  ConsumerState<TvHomeScreen> createState() => _TvHomeScreenState();
}

class _TvHomeScreenState extends ConsumerState<TvHomeScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  _TvNavTab _tab = _TvNavTab.home;
  List<MediaItem> _allItems = const [];
  List<MediaItem> _continueItems = const [];
  bool _loading = true;
  bool _scrolled = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _loadLibrary();
  }

  void _onScroll() {
    final isScrolled = _scrollCtrl.hasClients && _scrollCtrl.offset > 32;
    if (isScrolled != _scrolled) {
      setState(() => _scrolled = isScrolled);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLibrary() async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) return;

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
        _allItems = results[0];
        _continueItems = results[1];
        _loading = false;
      });
    } on HomeflixApiException catch (e) {
      if (e.isUnauthorized) {
        await ref.read(tvCredentialsProvider.notifier).clearPairing();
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

  List<MediaItem> get _filteredItems {
    switch (_tab) {
      case _TvNavTab.home:
        return _allItems;
      case _TvNavTab.movies:
        return _allItems.where((i) => i.kind == ItemKind.movie).toList();
      case _TvNavTab.series:
        return _allItems.where((i) => i.kind == ItemKind.episode).toList();
    }
  }

  Map<String, List<MediaItem>> _groupByGenre(List<MediaItem> items) {
    final map = <String, List<MediaItem>>{};
    for (final item in items) {
      for (final genre in item.genres) {
        map.putIfAbsent(genre, () => []).add(item);
      }
    }
    return map;
  }

  Future<void> _openDetails(MediaItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => TvDetailsScreen(initialItem: item)),
    );
    _loadLibrary();
  }

  Future<void> _playItem(MediaItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => PlayerScreen(item: item)),
    );
    _loadLibrary();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final hPad = (size.width * 0.045).clamp(24.0, 64.0);
    final items = _filteredItems;
    final heroItem = items.isNotEmpty ? items.first : null;
    final genreRows = _groupByGenre(items);

    return TvExitGuard(
      child: Scaffold(
        backgroundColor: HomeflixColors.background,
      body: Stack(
        children: [
          if (_loading)
            const Center(
              child: CircularProgressIndicator(color: HomeflixColors.accent),
            )
          else if (_error != null)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _error!,
                    style: const TextStyle(color: HomeflixColors.accent),
                  ),
                  const SizedBox(height: 16),
                  TvActionButton(
                    label: 'Retry',
                    icon: LucideIcons.refreshCw,
                    primary: true,
                    autofocus: true,
                    onSelect: _loadLibrary,
                  ),
                ],
              ),
            )
          else if (items.isEmpty)
            const Center(
              child: Text(
                'No videos yet. Add videos from HomeFlix on your phone.',
                style: TextStyle(
                  fontSize: 18,
                  color: HomeflixColors.textSecondary,
                ),
              ),
            )
          else
            ListView(
              controller: _scrollCtrl,
              padding: const EdgeInsets.only(bottom: 48),
              children: [
                if (heroItem != null)
                  _HeroBillboard(
                    item: heroItem,
                    horizontalPadding: hPad,
                    onPlay: () => _playItem(heroItem),
                    onMoreInfo: () => _openDetails(heroItem),
                  ),
                if (_tab == _TvNavTab.home && _continueItems.isNotEmpty)
                  _PosterRow(
                    title: 'Continue Watching',
                    items: _continueItems,
                    horizontalPadding: hPad,
                    onSelectItem: _openDetails,
                  ),
                _PosterRow(
                  title: 'Recently Added',
                  items: items,
                  horizontalPadding: hPad,
                  showNewBadge: true,
                  onSelectItem: _openDetails,
                ),
                ...genreRows.entries.map(
                  (entry) => _PosterRow(
                    title: entry.key,
                    items: entry.value,
                    horizontalPadding: hPad,
                    onSelectItem: _openDetails,
                  ),
                ),
              ],
            ),

          // Translucent-to-solid top Netflix navigation bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 16),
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
              child: DpadRegion(
                child: Row(
                  children: [
                    const HomeflixWordmark(fontSize: 24),
                    const SizedBox(width: 36),
                    _NavTabButton(
                      label: 'Home',
                      selected: _tab == _TvNavTab.home,
                      autofocus: heroItem == null,
                      entry: true,
                      onSelect: () => setState(() => _tab = _TvNavTab.home),
                    ),
                    const SizedBox(width: 6),
                    _NavTabButton(
                      label: 'Movies',
                      selected: _tab == _TvNavTab.movies,
                      onSelect: () => setState(() => _tab = _TvNavTab.movies),
                    ),
                    const SizedBox(width: 6),
                    _NavTabButton(
                      label: 'Series',
                      selected: _tab == _TvNavTab.series,
                      onSelect: () => setState(() => _tab = _TvNavTab.series),
                    ),
                    const Spacer(),
                    _NavIconButton(
                      icon: LucideIcons.search,
                      label: 'Search',
                      onSelect: () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => const TvSearchScreen(),
                          ),
                        );
                        _loadLibrary();
                      },
                    ),
                    const SizedBox(width: 8),
                    _NavIconButton(
                      icon: LucideIcons.refreshCw,
                      label: 'Refresh',
                      onSelect: _loadLibrary,
                    ),
                    const SizedBox(width: 8),
                    _NavIconButton(
                      icon: LucideIcons.info,
                      label: 'About',
                      onSelect: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => const AboutScreen(isTv: true),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }
}

class _NavTabButton extends StatelessWidget {
  const _NavTabButton({
    required this.label,
    required this.selected,
    required this.onSelect,
    this.autofocus = false,
    this.entry = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelect;
  final bool autofocus;
  final bool entry;

  @override
  Widget build(BuildContext context) {
    return DpadFocusable(
      autofocus: autofocus,
      entry: entry,
      onSelect: onSelect,
      effects: tvFocusEffects(radius: 4, scale: 1.05),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            letterSpacing: 0.3,
            color: selected
                ? HomeflixColors.textPrimary
                : HomeflixColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _NavIconButton extends StatelessWidget {
  const _NavIconButton({
    required this.icon,
    required this.label,
    required this.onSelect,
  });

  final IconData icon;
  final String label;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return DpadFocusable(
      onSelect: onSelect,
      semanticLabel: label,
      effects: tvFocusEffects(radius: 9999, scale: 1.08),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(icon, size: 22, color: HomeflixColors.textPrimary),
      ),
    );
  }
}

class _HeroBillboard extends StatelessWidget {
  const _HeroBillboard({
    required this.item,
    required this.horizontalPadding,
    required this.onPlay,
    required this.onMoreInfo,
  });

  final MediaItem item;
  final double horizontalPadding;
  final VoidCallback onPlay;
  final VoidCallback onMoreInfo;

  String? get _heroImageUrl {
    final url = item.backdropUrl ?? item.posterUrl;
    if (url == null) return null;
    return url.replaceFirst('/t/p/w780/', '/t/p/original/');
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 440,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_heroImageUrl != null)
            CachedNetworkImage(
              imageUrl: _heroImageUrl!,
              fit: BoxFit.cover,
              memCacheWidth: 1280,
            )
          else
            Container(color: HomeflixColors.surface),
          // Left-to-right readability vignette
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xEE141414),
                  Color(0x88141414),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          // Bottom fade to #141414 (Netflix core gradient)
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.35, 1.0],
                colors: [
                  Colors.transparent,
                  HomeflixColors.background,
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              88,
              horizontalPadding,
              32,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: HomeflixColors.accent,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(
                        item.kind == ItemKind.episode ? 'SERIES' : 'MOVIE',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                    if (item.year != null) ...[
                      const SizedBox(width: 10),
                      Text(
                        '${item.year}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ],
                    if (item.genres.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Text(
                        item.genres.take(3).join(' · '),
                        style: const TextStyle(
                          fontSize: 14,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Text(
                    item.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 48,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                      letterSpacing: -0.5,
                      color: HomeflixColors.textPrimary,
                    ),
                  ),
                ),
                if (item.overview != null && item.overview!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Text(
                      item.overview!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.45,
                        color: HomeflixColors.textSecondary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                DpadRegion(
                  child: Row(
                    children: [
                      TvActionButton(
                        label: item.positionS > 0 ? 'Resume' : 'Play',
                        icon: LucideIcons.play,
                        primary: true,
                        autofocus: true,
                        entry: true,
                        onSelect: onPlay,
                      ),
                      const SizedBox(width: 12),
                      TvActionButton(
                        label: 'More Info',
                        icon: LucideIcons.info,
                        onSelect: onMoreInfo,
                      ),
                    ],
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

class _PosterRow extends StatelessWidget {
  const _PosterRow({
    required this.title,
    required this.items,
    required this.horizontalPadding,
    required this.onSelectItem,
    this.showNewBadge = false,
  });

  final String title;
  final List<MediaItem> items;
  final double horizontalPadding;
  final ValueChanged<MediaItem> onSelectItem;
  final bool showNewBadge;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, 0, 16, 4),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                height: 1.3,
                color: HomeflixColors.textPrimary,
              ),
            ),
          ),
          DpadRegion(
            child: SizedBox(
              height: 254,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding - 6),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return TvPosterCard(
                    item: item,
                    entry: index == 0,
                    showNewBadge: showNewBadge && index < 3,
                    onSelect: () => onSelectItem(item),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
