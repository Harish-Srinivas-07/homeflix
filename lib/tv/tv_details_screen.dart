import 'package:cached_network_image/cached_network_image.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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
    final runtimeMinutes =
        _item.durationS != null ? (_item.durationS! / 60).round() : null;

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
            child: ListView(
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
                const SizedBox(height: 40),
                Text(
                  _item.displayTitle,
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                if (_item.episodeLabel != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _item.episodeLabel!,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'READY TO STREAM',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: HomeflixColors.matchGreen,
                      ),
                    ),
                    if (_item.year != null)
                      Text(
                        '${_item.year}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    if (runtimeMinutes != null)
                      Text(
                        '$runtimeMinutes min',
                        style: const TextStyle(
                          fontSize: 14,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: HomeflixColors.textMuted),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: const Text(
                        'HD',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ),
                    if (_item.sizeBytes != null)
                      Text(
                        formatBytes(_item.sizeBytes),
                        style: const TextStyle(
                          fontSize: 13,
                          color: HomeflixColors.textMuted,
                        ),
                      ),
                  ],
                ),
                if (_item.genres.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    _item.genres.join(' · '),
                    style: const TextStyle(
                      fontSize: 14,
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
                ],
                if (_item.overview != null && _item.overview!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Text(
                      _item.overview!,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.5,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 28),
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
                        onSelect: () => _openPlayer(_item),
                      ),
                      if (hasResume)
                        TvActionButton(
                          label: 'Start over',
                          icon: LucideIcons.rotateCcw,
                          onSelect: () =>
                              _openPlayer(_item, startPositionS: 0),
                        ),
                    ],
                  ),
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: 32),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: CircularProgressIndicator(
                        color: HomeflixColors.accent,
                      ),
                    ),
                  )
                else if (_episodes.isNotEmpty) ...[
                  const SizedBox(height: 40),
                  const Text(
                    'Episodes',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: HomeflixColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  DpadRegion(
                    child: Column(
                      children: _episodes.map((ep) {
                        final isCurrent = ep.id == _item.id;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: DpadFocusable(
                            onSelect: () => _openPlayer(ep),
                            effects: tvFocusEffects(radius: 6, scale: 1.02),
                            child: Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? HomeflixColors.surfaceElevated
                                    : HomeflixColors.surface,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: HomeflixColors.background,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Icon(
                                      LucideIcons.play,
                                      size: 20,
                                      color: HomeflixColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          ep.episodeLabel ?? ep.title,
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            color: HomeflixColors.textPrimary,
                                          ),
                                        ),
                                        if (ep.overview != null &&
                                            ep.overview!.isNotEmpty)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 4),
                                            child: Text(
                                              ep.overview!,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 13,
                                                color:
                                                    HomeflixColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
