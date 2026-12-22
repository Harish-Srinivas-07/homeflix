import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/library_view.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../player/player_screen.dart';
import 'mobile_widgets.dart';

class MobileDetailsScreen extends ConsumerStatefulWidget {
  const MobileDetailsScreen({super.key, required this.initialItem});

  final MediaItem initialItem;

  @override
  ConsumerState<MobileDetailsScreen> createState() =>
      _MobileDetailsScreenState();
}

class _MobileDetailsScreenState extends ConsumerState<MobileDetailsScreen> {
  late MediaItem _item = widget.initialItem;
  List<MediaItem> _episodes = const [];
  bool _loading = true;
  bool _expanded = false;
  int? _season;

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
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _play(MediaItem target, {int? startPositionS}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          item: target,
          seriesEpisodes: _episodes,
          overrideStartPositionS: startPositionS,
        ),
      ),
    );
    if (mounted) _loadDetail();
  }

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
        label: Text(label),
      ),
    );
  }

  Widget _overview(String text) {
    const style = TextStyle(
      fontSize: 14,
      height: 1.5,
      color: HomeflixColors.textPrimary,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          maxLines: 4,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        void toggle() => setState(() => _expanded = !_expanded);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: long ? toggle : null,
              child: Text(
                text,
                style: style,
                maxLines: _expanded ? null : 4,
                overflow: _expanded ? null : TextOverflow.ellipsis,
              ),
            ),
            if (long)
              TextButton(
                onPressed: toggle,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 44),
                  padding: EdgeInsets.zero,
                  foregroundColor: HomeflixColors.textSecondary,
                ),
                child: Text(_expanded ? 'Less' : 'More'),
              ),
          ],
        );
      },
    );
  }

  List<Widget> _episodeSection() {
    final seasons = {for (final e in _episodes) e.season ?? 0}.toList()
      ..sort();
    final wanted = _season ?? _item.season ?? 0;
    final season = seasons.contains(wanted) ? wanted : seasons.first;
    final shown = seasons.length > 1
        ? _episodes.where((e) => (e.season ?? 0) == season).toList()
        : _episodes;

    return [
      const SizedBox(height: 24),
      const Text(
        'Episodes',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: HomeflixColors.textPrimary,
        ),
      ),
      const SizedBox(height: 8),
      if (seasons.length > 1)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final s in seasons)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: MobilePill(
                    label: s == 0 ? 'Specials' : 'Season $s',
                    selected: s == season,
                    onTap: () => setState(() => _season = s),
                  ),
                ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      for (final (index, ep) in shown.indexed)
        _EpisodeRow(
          episode: ep,
          number: ep.episode ?? index + 1,
          current: ep.id == _item.id,
          onTap: () => _play(ep),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final hasResume = _item.positionS > 0;
    final ratio = watchedRatio(_item);
    final left = timeLeftLabel(_item);
    final meta = [
      if (_item.year != null) '${_item.year}',
      ?runtimeLabel(_item),
      if (_item.sizeBytes != null) formatBytes(_item.sizeBytes),
    ].join(' · ');
    final screen = MediaQuery.sizeOf(context);
    // 16:9, capped so landscape phones still see the Play button.
    final headerHeight =
        (screen.width * 9 / 16).clamp(0.0, screen.height * 0.55);

    return Scaffold(
      backgroundColor: HomeflixColors.background,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: headerHeight,
            pinned: true,
            backgroundColor: HomeflixColors.background,
            leading: IconButton(
              tooltip: 'Back',
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xAA141414),
              ),
              icon: const Icon(LucideIcons.arrowLeft, size: 22),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  MobileArtwork(url: _item.backdropUrl ?? _item.posterUrl),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.4, 1.0],
                        colors: [
                          Colors.transparent,
                          HomeflixColors.background,
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverSafeArea(
            top: false,
            sliver: SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  Text(
                    _item.displayTitle,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                      color: HomeflixColors.textPrimary,
                    ),
                  ),
                  if (_item.episodeLabel != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _item.episodeLabel!,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: HomeflixColors.textSecondary,
                      ),
                    ),
                  ],
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      meta,
                      style: const TextStyle(
                        fontSize: 13,
                        color: HomeflixColors.textSecondary,
                      ),
                    ),
                  ],
                  if (ratio != null) ...[
                    const SizedBox(height: 12),
                    MobileProgressBar(value: ratio),
                    if (left != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        left,
                        style: const TextStyle(
                          fontSize: 12,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),
                  _button(
                    icon: LucideIcons.play,
                    label: hasResume ? 'Resume' : 'Play',
                    background: HomeflixColors.textPrimary,
                    foreground: HomeflixColors.background,
                    onPressed: () => _play(_item),
                  ),
                  if (hasResume) ...[
                    const SizedBox(height: 8),
                    _button(
                      icon: LucideIcons.rotateCcw,
                      label: 'Start over',
                      background: HomeflixColors.surfaceElevated,
                      foreground: HomeflixColors.textPrimary,
                      onPressed: () => _play(_item, startPositionS: 0),
                    ),
                  ],
                  if (_item.overview != null && _item.overview!.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _overview(_item.overview!),
                  ],
                  if (_item.genres.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Genres: ${_item.genres.join(', ')}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: HomeflixColors.textSecondary,
                      ),
                    ),
                  ],
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: HomeflixColors.accent,
                        ),
                      ),
                    )
                  else if (_episodes.isNotEmpty)
                    ..._episodeSection(),
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.episode,
    required this.number,
    required this.current,
    required this.onTap,
  });

  final MediaItem episode;
  final int number;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final runtime = runtimeLabel(episode);
    final overview = episode.overview;
    const small = TextStyle(
      fontSize: 12,
      color: HomeflixColors.textSecondary,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        button: true,
        selected: current,
        child: Material(
          color: current
              ? HomeflixColors.surfaceElevated
              : HomeflixColors.surface,
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 28),
                      child: Text(
                        '$number',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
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
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: HomeflixColors.textPrimary,
                            ),
                          ),
                          if (runtime != null) Text(runtime, style: small),
                          if (overview != null && overview.isNotEmpty)
                            Text(
                              overview,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: small,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      current ? LucideIcons.circlePlay : LucideIcons.play,
                      size: current ? 24 : 18,
                      color: current
                          ? HomeflixColors.accent
                          : HomeflixColors.textSecondary,
                      semanticLabel: current ? 'Current episode' : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
