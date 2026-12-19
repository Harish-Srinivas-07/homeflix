import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import 'mobile_player_screen.dart';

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
        builder: (_) => MobilePlayerScreen(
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
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 250,
            pinned: true,
            backgroundColor: HomeflixColors.background,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (_item.backdropUrl != null || _item.posterUrl != null)
                    CachedNetworkImage(
                      imageUrl: (_item.backdropUrl ?? _item.posterUrl)!,
                      fit: BoxFit.cover,
                    )
                  else
                    Container(color: HomeflixColors.surface),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.3, 1.0],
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
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                Text(
                  _item.displayTitle,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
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
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'READY TO STREAM',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: HomeflixColors.matchGreen,
                      ),
                    ),
                    if (_item.year != null)
                      Text(
                        '${_item.year}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    if (runtimeMinutes != null)
                      Text(
                        '$runtimeMinutes min',
                        style: const TextStyle(
                          fontSize: 13,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: HomeflixColors.textMuted),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: const Text(
                        'HD',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ),
                    if (_item.sizeBytes != null)
                      Text(
                        formatBytes(_item.sizeBytes),
                        style: const TextStyle(
                          fontSize: 12,
                          color: HomeflixColors.textMuted,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () => _play(_item),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: HomeflixColors.textPrimary,
                      foregroundColor: HomeflixColors.background,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    icon: const Icon(LucideIcons.play, size: 20),
                    label: Text(
                      hasResume
                          ? 'Resume (${formatDuration(Duration(seconds: _item.positionS))})'
                          : 'Play',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                if (hasResume) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: () => _play(_item, startPositionS: 0),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: HomeflixColors.surfaceElevated,
                        foregroundColor: HomeflixColors.textPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      icon: const Icon(LucideIcons.rotateCcw, size: 18),
                      label: const Text('Start over'),
                    ),
                  ),
                ],
                if (_item.overview != null && _item.overview!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    _item.overview!,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: HomeflixColors.textPrimary,
                    ),
                  ),
                ],
                if (_item.genres.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Genres: ${_item.genres.join(', ')}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: HomeflixColors.textMuted,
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
                else if (_episodes.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  const Text(
                    'Episodes',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  ..._episodes.map(
                    (ep) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Material(
                        color: HomeflixColors.surface,
                        borderRadius: BorderRadius.circular(6),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: HomeflixColors.background,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Icon(
                            LucideIcons.play,
                            size: 18,
                            color: HomeflixColors.textPrimary,
                          ),
                        ),
                        title: Text(
                          ep.episodeLabel ?? ep.title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: ep.overview != null
                            ? Text(
                                ep.overview!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              )
                            : null,
                        onTap: () => _play(ep),
                      ),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
