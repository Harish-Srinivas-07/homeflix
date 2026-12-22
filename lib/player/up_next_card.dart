import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import 'player_screen.dart';

/// Shown near the end of an episode, before the next one starts by itself.
class UpNextCard extends StatelessWidget {
  const UpNextCard({
    super.key,
    required this.isTv,
    required this.label,
    required this.seconds,
    required this.playFocus,
    required this.cancelFocus,
    required this.onPlay,
    required this.onCancel,
  });

  final bool isTv;
  final String label;
  final int seconds;
  final FocusNode playFocus, cancelFocus;
  final VoidCallback onPlay, onCancel;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xF21F1F1F),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: EdgeInsets.all(isTv ? 18 : 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Next episode in $seconds',
              style: TextStyle(
                fontSize: isTv ? 18 : 13,
                fontWeight: FontWeight.w700,
                color: HomeflixColors.textPrimary,
              ),
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: isTv ? 16 : 12,
                color: HomeflixColors.textSecondary,
              ),
            ),
            SizedBox(height: isTv ? 14 : 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayerButton(
                  key: const Key('up_next_play'),
                  isTv: isTv,
                  label: 'Play now',
                  icon: LucideIcons.play,
                  primary: true,
                  focusNode: playFocus,
                  onTap: onPlay,
                ),
                const SizedBox(width: 10),
                PlayerButton(
                  key: const Key('up_next_cancel'),
                  isTv: isTv,
                  label: 'Cancel',
                  icon: LucideIcons.x,
                  focusNode: cancelFocus,
                  onTap: onCancel,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
