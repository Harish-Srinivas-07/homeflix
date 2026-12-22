import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/about_screen.dart';
import '../core/api_client.dart';
import '../core/library_view.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../player/player_screen.dart';
import '../torrent/tv_torrents_screen.dart';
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
  bool _loaded = false;
  bool _refreshing = false;
  String? _error;

  /// Item id of the focused card; null while the featured item is shown.
  final _preview = ValueNotifier<String?>(null);
  Timer? _previewTimer;

  final _navKey = GlobalKey<DpadRegionState>();
  final _buttonsKey = GlobalKey<DpadRegionState>();
  final _rowKeys = <String, GlobalKey<DpadRegionState>>{};
  final _tabFocus = {
    for (final tab in _TvNavTab.values)
      tab: FocusNode(debugLabel: 'tv_tab_${tab.name}'),
  };

  @override
  void initState() {
    super.initState();
    _loadLibrary();
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _preview.dispose();
    _scrollCtrl.dispose();
    for (final node in _tabFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// [silent] keeps the current screen (and its focus) while reloading.
  Future<void> _loadLibrary({bool silent = false}) async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) return;

    if (!silent) {
      setState(() {
        _loading = !_loaded;
        _refreshing = _loaded;
        _error = null;
      });
    }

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
        _loaded = true;
        _refreshing = false;
        _error = null;
      });
    } on HomeflixApiException catch (e) {
      if (e.isDeviceRevoked) {
        await ref.read(tvCredentialsProvider.notifier).clearPairing();
        return;
      }
      _loadFailed(e.message, silent);
    } catch (e) {
      _loadFailed('$e', silent);
    }
  }

  /// For a Worker that moved: unpairs, and the pairing screen takes it on.
  Future<void> _changeServer() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: const Text('Disconnect this TV?'),
        content: const Text(
          'Do this only if your Worker address changed. '
          'You will pair this TV again from your phone.',
        ),
        actions: [
          TvDialogButtonPair(
            secondaryLabel: 'Cancel',
            primaryLabel: 'Disconnect',
            focusPrimaryFirst: false,
            onSecondary: () => Navigator.of(ctx).pop(false),
            onPrimary: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(tvCredentialsProvider.notifier).clearPairing();
  }

  void _loadFailed(String message, bool silent) {
    if (!mounted || silent) return;
    setState(() {
      _error = message;
      _loading = false;
      _refreshing = false;
    });
  }

  void _setPreview(String? id) {
    _previewTimer?.cancel();
    _previewTimer = Timer(const Duration(milliseconds: 200), () {
      _preview.value = id;
    });
  }

  void _selectTab(_TvNavTab tab) {
    if (tab == _tab) return;
    _previewTimer?.cancel();
    _preview.value = null;
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
    setState(() => _tab = tab);
  }

  bool _focusRegion(GlobalKey<DpadRegionState> key, [FocusNode? fallback]) {
    final region = key.currentState;
    if (region == null) return false;
    final nodes = region.focusNodes.toList();
    var target = region.lastFocused;
    if (target == null || !nodes.contains(target)) {
      nodes.sort((a, b) => a.rect.left.compareTo(b.rect.left));
      target = fallback ??
          nodes.where((n) => n.rect.left >= 0).firstOrNull ??
          nodes.firstOrNull;
    }
    target?.requestFocus();
    return target != null;
  }

  /// Vertical moves go strictly nav <-> buttons <-> row 1 <-> row 2, so an
  /// off-beam card can never jump over the buttons to a nav icon.
  bool _vertical(
    List<GlobalKey<DpadRegionState>> order,
    int from,
    TraversalDirection direction,
  ) {
    if (direction == TraversalDirection.up) {
      if (from == 0) {
        _focusRegion(_navKey, _tabFocus[_tab]);
      } else {
        _focusRegion(order[from - 1]);
      }
      return true;
    }
    if (direction == TraversalDirection.down) {
      if (from + 1 < order.length) _focusRegion(order[from + 1]);
      return true;
    }
    return false;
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

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => screen),
    );
    if (!mounted) return;
    await _loadLibrary(silent: true);
    if (!mounted) return;
    // The focused card may be gone after the reload.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final focus = FocusManager.instance.primaryFocus;
      if (focus == null || focus is FocusScopeNode) {
        if (!_focusRegion(_buttonsKey)) _tabFocus[_tab]!.requestFocus();
      }
    });
  }

  void _openDetails(MediaItem item) => _push(TvDetailsScreen(initialItem: item));

  void _playItem(MediaItem item) => _push(
        PlayerScreen(
          item: item,
          seriesEpisodes: episodesOf(item, _allItems),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final hPad = (size.width * 0.045).clamp(24.0, 64.0);
    final cardWidth = (size.width * 0.125).clamp(112.0, 156.0);
    final topHeight = (size.height * 0.5).roundToDouble();
    final onHome = _tab == _TvNavTab.home;

    final items = _filteredItems;
    final cards = collapseSeries(items, continueItems: _continueItems);
    final continueCards = onHome
        ? collapseSeries(_continueItems, continueItems: _continueItems)
        : const <MediaItem>[];

    MediaItem? featured;
    if (continueCards.isNotEmpty) {
      featured = continueCards.first;
    } else if (items.isNotEmpty) {
      final newest = items.reduce(
        (a, b) => b.createdAt.compareTo(a.createdAt) > 0 ? b : a,
      );
      featured = collapseSeries(
        items.where((i) => i.displayTitle == newest.displayTitle).toList(),
        continueItems: _continueItems,
      ).first;
    }

    final genres = groupByGenre(cards);
    final rows = <({String title, List<MediaItem> items})>[
      if (continueCards.isNotEmpty)
        (title: 'Continue watching', items: continueCards),
      if (cards.isNotEmpty) (title: 'Recently added', items: cards),
      for (final entry in genres.entries)
        if (entry.value.length >= 2 || genres.length == 1)
          (title: entry.key, items: entry.value),
    ];
    final order = [
      _buttonsKey,
      for (final row in rows)
        _rowKeys.putIfAbsent(row.title, GlobalKey<DpadRegionState>.new),
    ];

    final Widget body;
    if (_loading) {
      body = _Skeleton(horizontalPadding: hPad, cardWidth: cardWidth);
    } else if (_error != null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: HomeflixColors.accent),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TvActionButton(
                  label: 'Retry',
                  icon: LucideIcons.refreshCw,
                  primary: true,
                  autofocus: true,
                  onSelect: _loadLibrary,
                ),
                const SizedBox(width: 14),
                TvActionButton(
                  label: 'Change server',
                  icon: LucideIcons.server,
                  onSelect: _changeServer,
                ),
              ],
            ),
          ],
        ),
      );
    } else if (featured == null) {
      body = Center(
        child: Text(
          switch (_tab) {
            _TvNavTab.home =>
              'No videos yet. Add videos from HomeFlix on your phone.',
            _TvNavTab.movies =>
              'No movies yet. Add movies from HomeFlix on your phone.',
            _TvNavTab.series =>
              'No series yet. Add episodes from HomeFlix on your phone.',
          },
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 18,
            color: HomeflixColors.textSecondary,
          ),
        ),
      );
    } else {
      final hero = featured;
      body = SingleChildScrollView(
        key: const Key('tv_rows'),
        controller: _scrollCtrl,
        padding: const EdgeInsets.only(bottom: 48),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 12),
              child: DpadRegion(
                key: _buttonsKey,
                horizontalEdge: DpadEdgeBehavior.stop,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TvActionButton(
                      label: hero.positionS > 0 ? 'Resume' : 'Play',
                      icon: LucideIcons.play,
                      primary: true,
                      autofocus: true,
                      entry: true,
                      onDirection: (d) => _vertical(order, 0, d),
                      onFocusChange: (f) {
                        if (f) _setPreview(null);
                      },
                      onSelect: () => _playItem(hero),
                    ),
                    const SizedBox(width: 12),
                    TvActionButton(
                      label: 'More info',
                      icon: LucideIcons.info,
                      onDirection: (d) => _vertical(order, 0, d),
                      onFocusChange: (f) {
                        if (f) _setPreview(null);
                      },
                      onSelect: () => _openDetails(hero),
                    ),
                  ],
                ),
              ),
            ),
            for (final (index, row) in rows.indexed)
              _PosterRow(
                key: ValueKey('${_tab.name}/${row.title}'),
                regionKey: order[index + 1],
                title: row.title,
                items: row.items,
                horizontalPadding: hPad,
                cardWidth: cardWidth,
                onDirection: (d) => _vertical(order, index + 1, d),
                onFocusItem: (item) => _setPreview(item.id),
                subtitleFor: (item) => row.title == 'Continue watching'
                    ? timeLeftLabel(item)
                    : episodeCountLabel(item, _allItems),
                onSelectItem: row.title == 'Continue watching'
                    ? _playItem
                    : _openDetails,
              ),
          ],
        ),
      );
    }

    return TvExitGuard(
      child: Scaffold(
        backgroundColor: HomeflixColors.background,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (!_loading && _error == null && featured != null)
              ValueListenableBuilder<String?>(
                valueListenable: _preview,
                builder: (_, id, _) =>
                    _Backdrop(item: _itemFor(id) ?? featured!),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: topHeight,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildNav(hPad, size.height, featured == null, order),
                      Expanded(
                        child: _loading || _error != null || featured == null
                            ? const SizedBox.shrink()
                            : ValueListenableBuilder<String?>(
                                key: const Key('tv_info_panel'),
                                valueListenable: _preview,
                                builder: (_, id, _) => _InfoPanel(
                                  item: _itemFor(id) ?? featured!,
                                  allItems: _allItems,
                                  horizontalPadding: hPad,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          ],
        ),
      ),
    );
  }

  MediaItem? _itemFor(String? id) {
    if (id == null) return null;
    return _continueItems.where((i) => i.id == id).firstOrNull ??
        _allItems.where((i) => i.id == id).firstOrNull;
  }

  Widget _buildNav(
    double hPad,
    double height,
    bool empty,
    List<GlobalKey<DpadRegionState>> order,
  ) {
    bool down(TraversalDirection d) {
      if (d != TraversalDirection.down) return false;
      // The error screen's Retry button is reached by normal traversal.
      // While loading or on an empty tab there is nothing below, so the
      // press is consumed and focus stays put.
      if (_error != null) return false;
      _focusRegion(order.first);
      return true;
    }

    Widget tab(_TvNavTab value, String label) => _NavTabButton(
          label: label,
          selected: _tab == value,
          focusNode: _tabFocus[value]!,
          autofocus: value == _TvNavTab.home && empty,
          entry: value == _TvNavTab.home,
          onDirection: down,
          onSelect: () => _selectTab(value),
        );

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, height * 0.025, hPad, 4),
      child: DpadRegion(
        key: _navKey,
        horizontalEdge: DpadEdgeBehavior.stop,
        child: Row(
          children: [
            const HomeflixWordmark(fontSize: 22),
            const SizedBox(width: 32),
            tab(_TvNavTab.home, 'Home'),
            const SizedBox(width: 6),
            tab(_TvNavTab.movies, 'Movies'),
            const SizedBox(width: 6),
            tab(_TvNavTab.series, 'Series'),
            const Spacer(),
            _NavIconButton(
              icon: LucideIcons.search,
              label: 'Search',
              onDirection: down,
              onSelect: () => _push(const TvSearchScreen()),
            ),
            const SizedBox(width: 8),
            _NavIconButton(
              icon: LucideIcons.magnet,
              label: 'Torrents',
              onDirection: down,
              onSelect: () => _push(const TvTorrentsScreen()),
            ),
            const SizedBox(width: 8),
            _NavIconButton(
              icon: LucideIcons.refreshCw,
              label: 'Refresh',
              busy: _refreshing,
              onDirection: down,
              onSelect: _loadLibrary,
            ),
            const SizedBox(width: 8),
            _NavIconButton(
              icon: LucideIcons.info,
              label: 'About',
              onDirection: down,
              onSelect: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const AboutScreen(isTv: true),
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
    required this.onDirection,
    required this.focusNode,
    this.autofocus = false,
    this.entry = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelect;
  final DpadDirectionCallback onDirection;
  final FocusNode focusNode;
  final bool autofocus;
  final bool entry;

  @override
  Widget build(BuildContext context) {
    return DpadFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      entry: entry,
      onSelect: onSelect,
      onDirection: onDirection,
      builder: (context, state, _) => Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
        decoration: BoxDecoration(
          color: state.focused ? HomeflixColors.textPrimary : null,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                color: state.focused
                    ? HomeflixColors.background
                    : selected
                        ? HomeflixColors.textPrimary
                        : HomeflixColors.textSecondary,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              width: 18,
              height: 3,
              color: selected ? HomeflixColors.accent : Colors.transparent,
            ),
          ],
        ),
      ),
      child: const SizedBox.shrink(),
    );
  }
}

class _NavIconButton extends StatelessWidget {
  const _NavIconButton({
    required this.icon,
    required this.label,
    required this.onSelect,
    required this.onDirection,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onSelect;
  final DpadDirectionCallback onDirection;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return DpadFocusable(
      onSelect: onSelect,
      onDirection: onDirection,
      semanticLabel: label,
      builder: (context, state, _) {
        final color = state.focused
            ? HomeflixColors.background
            : HomeflixColors.textPrimary;
        return Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: state.focused ? HomeflixColors.textPrimary : null,
          ),
          child: SizedBox.square(
            dimension: 22,
            child: busy
                ? CircularProgressIndicator(strokeWidth: 2, color: color)
                : Icon(icon, size: 22, color: color),
          ),
        );
      },
      child: const SizedBox.shrink(),
    );
  }
}

/// Full-screen artwork behind the info panel, fading into the background.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final url = (item.backdropUrl ?? item.posterUrl)
        ?.replaceFirst('/t/p/w780/', '/t/p/original/');
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Align(
        key: ValueKey(item.id),
        alignment: Alignment.topRight,
        child: FractionallySizedBox(
          widthFactor: 0.72,
          heightFactor: 0.75,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (url != null && url.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  memCacheWidth: 1280,
                  errorWidget: (_, _, _) => const SizedBox.shrink(),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    stops: [0, 0.6],
                    colors: [HomeflixColors.background, Color(0x00141414)],
                  ),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.45, 1],
                    colors: [Color(0x00141414), HomeflixColors.background],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoPanel extends StatelessWidget {
  const _InfoPanel({
    required this.item,
    required this.allItems,
    required this.horizontalPadding,
  });

  final MediaItem item;
  final List<MediaItem> allItems;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final meta = [
      if (item.year != null) '${item.year}',
      ?runtimeLabel(item),
      if (item.genres.isNotEmpty) item.genres.take(2).join(', '),
      ?item.episodeLabel,
      ?episodeCountLabel(item, allItems),
    ].join('  ·  ');
    final overview = item.overview;

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 4),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.expand,
          children: [...previous, ?current],
        ),
        child: ClipRect(
          key: ValueKey(item.id),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: SizedBox(
              width: size.width * 0.5,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: (size.height * 40 / 720).clamp(28.0, 40.0),
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                      color: HomeflixColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
                  if (overview != null && overview.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      overview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: HomeflixColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Static first-load placeholder (deliberately not animated).
class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.horizontalPadding, required this.cardWidth});

  final double horizontalPadding;
  final double cardWidth;

  @override
  Widget build(BuildContext context) {
    Widget box(double width, double height) => Container(
          width: width,
          height: height,
          margin: const EdgeInsets.only(right: 12, bottom: 12),
          decoration: BoxDecoration(
            color: HomeflixColors.surface,
            borderRadius: BorderRadius.circular(4),
          ),
        );
    return SingleChildScrollView(
      key: const Key('tv_skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(left: horizontalPadding, top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          box(200, 44),
          box(160, 20),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            child: Row(
              children: [
                for (var i = 0; i < 8; i++) box(cardWidth, cardWidth * 1.5),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

bool _isNew(MediaItem item) {
  final added = DateTime.tryParse(item.createdAt);
  return added != null &&
      item.positionS == 0 &&
      DateTime.now().difference(added) <= const Duration(days: 14);
}

class _PosterRow extends StatelessWidget {
  const _PosterRow({
    super.key,
    required this.regionKey,
    required this.title,
    required this.items,
    required this.horizontalPadding,
    required this.cardWidth,
    required this.onDirection,
    required this.onFocusItem,
    required this.subtitleFor,
    required this.onSelectItem,
  });

  final GlobalKey<DpadRegionState> regionKey;
  final String title;
  final List<MediaItem> items;
  final double horizontalPadding;
  final double cardWidth;
  final DpadDirectionCallback onDirection;
  final ValueChanged<MediaItem> onFocusItem;
  final String? Function(MediaItem) subtitleFor;
  final ValueChanged<MediaItem> onSelectItem;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, 0, 16, 0),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                height: 1.3,
                color: HomeflixColors.textPrimary,
              ),
            ),
          ),
          DpadRegion(
            key: regionKey,
            horizontalEdge: DpadEdgeBehavior.stop,
            child: SizedBox(
              height: cardWidth * 1.5 + 20,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding - 6),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return TvPosterCard(
                    item: item,
                    width: cardWidth,
                    entry: index == 0,
                    subtitle: subtitleFor(item),
                    showNewBadge: _isNew(item),
                    onDirection: onDirection,
                    onFocusChange: (focused) {
                      if (focused) onFocusItem(item);
                    },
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
