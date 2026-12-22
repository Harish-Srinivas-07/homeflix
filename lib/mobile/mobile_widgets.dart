import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/theme.dart';

/// Widgets shared by the phone Watch, details and search screens.

/// True when [item] was added in the last 14 days and not started yet. Bad or
/// empty dates are false.
bool isNewItem(MediaItem item, {DateTime? now}) {
  if (item.positionS > 0) return false;
  final created = DateTime.tryParse(item.createdAt);
  if (created == null) return false;
  return (now ?? DateTime.now()).difference(created) <=
      const Duration(days: 14);
}

/// Network artwork with a plain fallback (optionally naming the title).
class MobileArtwork extends StatelessWidget {
  const MobileArtwork({super.key, this.url, this.fallbackText});

  final String? url;
  final String? fallbackText;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: HomeflixColors.surfaceElevated,
      padding: const EdgeInsets.all(8),
      alignment: Alignment.center,
      child: fallbackText == null
          ? null
          : Text(
              fallbackText!,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                color: HomeflixColors.textSecondary,
              ),
            ),
    );
    final source = url;
    if (source == null || source.isEmpty) return fallback;
    return CachedNetworkImage(
      imageUrl: source,
      fit: BoxFit.cover,
      errorWidget: (_, _, _) => fallback,
    );
  }
}

class MobileBadge extends StatelessWidget {
  const MobileBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: HomeflixColors.accent,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: HomeflixColors.textPrimary,
        ),
      ),
    );
  }
}

class MobileProgressBar extends StatelessWidget {
  const MobileProgressBar({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 4,
      backgroundColor: HomeflixColors.emptyTrack,
      color: HomeflixColors.accent,
    );
  }
}

/// 2:3 poster with press feedback. Fills its parent's constraints.
class MobilePosterCard extends StatelessWidget {
  const MobilePosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.showNewBadge = true,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final bool showNewBadge;

  @override
  Widget build(BuildContext context) {
    final isNew = showNewBadge && isNewItem(item);
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: isNew ? '${item.displayTitle}, new' : item.displayTitle,
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          fit: StackFit.expand,
          children: [
            MobileArtwork(
              url: item.posterUrl,
              fallbackText: item.displayTitle,
            ),
            if (isNew)
              const Positioned(
                top: 6,
                left: 6,
                child: MobileBadge(label: 'NEW'),
              ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: onTap),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rounded toggle with a 44px touch target.
class MobilePill extends StatelessWidget {
  const MobilePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9999),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color:
                    selected ? HomeflixColors.textPrimary : Colors.transparent,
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
          ),
        ),
      ),
    );
  }
}

/// Centered message with an optional Retry button; scrolls when space is tight.
class MobileMessage extends StatelessWidget {
  const MobileMessage({
    super.key,
    required this.message,
    this.onRetry,
    this.color = HomeflixColors.textSecondary,
  });

  final String message;
  final VoidCallback? onRetry;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: color),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}

/// Static placeholder shown while the library loads for the first time.
class MobileHomeSkeleton extends StatelessWidget {
  const MobileHomeSkeleton({super.key, required this.heroHeight});

  final double heroHeight;

  static Widget _box({double? width, required double height}) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: HomeflixColors.surface,
          borderRadius: BorderRadius.circular(6),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading library',
      child: SafeArea(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 66, 16, 24),
          children: [
            _box(height: heroHeight),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerLeft,
              child: _box(width: 140, height: 20),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: Row(
                children: [
                  for (var i = 0; i < 4; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _box(width: 116, height: 174),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
