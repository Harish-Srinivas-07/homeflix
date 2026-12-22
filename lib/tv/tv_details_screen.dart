import 'package:cached_network_image/cached_network_image.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/library_view.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../player/player_screen.dart';
import 'tv_widgets.dart';

class TvDetailsScreen extends ConsumerStatefulWidget {
  const TvDetailsScreen({
    super.key,
    required this.initialItem,
  });

  final MediaItem initialItem;

  @override
  ConsumerState<TvDetailsScreen> createState() => _TvDetailsScreenState();
}

class _TvDetailsScreenState extends ConsumerState<TvDetailsScreen> {
  late MediaItem _item = widget.initialItem;
  List<MediaItem> _episodes = const [];
  bool _loading = true;
  int? _season;
  final _seasonFocus = <int, FocusNode>{};

  @override
  void dispose() {
    for (final node in _seasonFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final detail = await client.getItemDetail(widget.initialItem.id);
      if (!mounted) return;
      setState(() {
        _item = detail.item;
        _episodes = detail.episodes;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _openPlayer(MediaItem target, {int? startPositionS}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          item: target,
          seriesEpisodes: _episodes,
          overrideStartPositionS: startPositionS,
        ),
      ),
    );
    _loadDetail();
  }

  @override
  Widget build(BuildContext context) {
    final hasResume = _item.positionS > 0;
    final meta = [
      if (_item.year != null) '${_item.year}',
      ?runtimeLabel(_item),
      if (_item.sizeBytes != null) formatBytes(_item.sizeBytes),
    ].join('  ·  ');
    final ratio = watchedRatio(_item);
    final seasons = {for (final e in _episodes) e.season ?? 1}.toList()..sort();
    final current = _season ?? _item.season ?? 1;
    final season = seasons.contains(current)
        ? current
        : (seasons.isEmpty ? 1 : seasons.first);
    final shown = seasons.length > 1
        ? _episodes.where((e) => (e.season ?? 1) == season).toList()
        : _episodes;
    // Down from the buttons must reach the season row, not skip past it to a
    // full-width episode that happens to sit in the button's beam.
    bool toSeasons(TraversalDirection direction) {
      if (direction != TraversalDirection.down || seasons.length < 2) {
        return false;
      }
      final node = _seasonFocus[season];
      node?.requestFocus();
      return node != null;
    }

    return Scaffold(
      backgroundColor: HomeflixColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_item.backdropUrl != null && _item.backdropUrl!.isNotEmpty)
            CachedNetworkImage(
              imageUrl: _item.backdropUrl!,
              fit: BoxFit.cover,
              memCacheWidth: 1280,
            ),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xEE141414),
                  Color(0xAA141414),
                  Color(0x55141414),
                ],
              ),
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.15, 0.85],
                colors: [
                  Colors.transparent,
                  HomeflixColors.background,
                ],
              ),
            ),
          ),
          TvSafeArea(
            child: SingleChildScrollView(
              // Focus rings and scrolled rows may use the overscan margin.
              clipBehavior: Clip.none,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Row(
                  children: [
                    TvActionButton(
                      label: 'Back',
                      icon: LucideIcons.arrowLeft,
                      onSelect: () => Navigator.of(context).pop(),
                    ),
                    const Spacer(),
                    const HomeflixWordmark(fontSize: 20),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  _item.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                if (_item.episodeLabel != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _item.episodeLabel!,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
                ],
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(meta, style: _secondary),
                ],
                if (_item.genres.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(_item.genres.join(' · '), style: _secondary),
                ],
                if (_item.overview != null && _item.overview!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Text(
                      _item.overview!,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.45,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                  ),
                ],
                if (ratio != null) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      SizedBox(
                        width: 240,
                        child: LinearProgressIndicator(
                          value: ratio,
                          minHeight: 4,
                          backgroundColor: HomeflixColors.emptyTrack,
                          color: HomeflixColors.accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(timeLeftLabel(_item) ?? '', style: _secondary),
                    ],
                  ),
                ],
                const SizedBox(height: 20),
                DpadRegion(
                  child: Wrap(
                    spacing: 14,
                    runSpacing: 12,
                    children: [
                      TvActionButton(
                        label: hasResume
                            ? 'Resume (${formatDuration(Duration(seconds: _item.positionS))})'
                            : 'Play',
                        icon: LucideIcons.play,
                        primary: true,
                        autofocus: true,
                        entry: true,
                        onDirection: toSeasons,
                        onSelect: () => _openPlayer(_item),
                      ),
                      if (hasResume)
                        TvActionButton(
                          label: 'Start over',
                          icon: LucideIcons.rotateCcw,
                          onDirection: toSeasons,
                          onSelect: () =>
                              _openPlayer(_item, startPositionS: 0),
                        ),
                    ],
                  ),
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: 32),
                    child: CircularProgressIndicator(
                      color: HomeflixColors.accent,
                    ),
                  )
                else if (_episodes.isNotEmpty) ...[
                  const SizedBox(height: 32),
                  const Text(
                    'Episodes',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: HomeflixColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (seasons.length > 1) ...[
                    DpadRegion(
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          for (final n in seasons)
                            TvActionButton(
                              key: ValueKey('season_$n'),
                              focusNode: _seasonFocus.putIfAbsent(
                                n,
                                () => FocusNode(debugLabel: 'tv_season_$n'),
                              ),
                              label: 'Season $n',
                              primary: n == season,
                              entry: n == season,
                              onSelect: () => setState(() => _season = n),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  DpadRegion(
                    child: Column(
                      children: [
                        for (final ep in shown)
                          _EpisodeRow(
                            key: ValueKey(ep.id),
                            episode: ep,
                            current: ep.id == _item.id,
                            onSelect: () => _openPlayer(ep),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _secondary = TextStyle(
  fontSize: 14,
  color: HomeflixColors.textSecondary,
);

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    super.key,
    required this.episode,
    required this.current,
    required this.onSelect,
  });

  final MediaItem episode;
  final bool current;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final runtime = runtimeLabel(episode);
    final overview = episode.overview;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DpadFocusable(
        onSelect: onSelect,
        effects: tvFocusEffects(radius: 6, scale: 1.02),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: current
                ? HomeflixColors.surfaceElevated
                : HomeflixColors.surface,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 40,
                color: current ? HomeflixColors.accent : Colors.transparent,
              ),
              SizedBox(
                width: 48,
                child: Text(
                  '${episode.episode ?? '–'}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: HomeflixColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episode.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                    if (overview != null && overview.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          overview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: HomeflixColors.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (current) ...[
                const SizedBox(width: 12),
                const Text(
                  'Current episode',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HomeflixColors.textPrimary,
                  ),
                ),
              ],
              if (runtime != null) ...[
                const SizedBox(width: 12),
                Text(runtime, style: _secondary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
