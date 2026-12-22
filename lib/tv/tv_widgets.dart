import 'package:cached_network_image/cached_network_image.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../core/theme.dart';

List<DpadEffect> tvFocusEffects({
  double radius = 4,
  double scale = 1.06,
  Color borderColor = HomeflixColors.textPrimary,
}) {
  return [
    DpadScaleEffect(
      scale: scale,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    ),
    DpadBorderEffect(
      color: borderColor,
      width: 2.5,
      borderRadius: BorderRadius.circular(radius),
      duration: const Duration(milliseconds: 150),
    ),
  ];
}

class TvSafeArea extends StatelessWidget {
  const TvSafeArea({
    super.key,
    required this.child,
    this.horizontalPercent = 0.045,
    this.verticalPercent = 0.035,
  });

  final Widget child;
  final double horizontalPercent;
  final double verticalPercent;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: (size.width * horizontalPercent).clamp(24.0, 64.0),
        vertical: (size.height * verticalPercent).clamp(14.0, 40.0),
      ),
      child: child,
    );
  }
}

/// Netflix-style TV button: white fill + dark text for primary Play CTA,
/// or translucent `#6D6D6E` (`rgba(109,109,110,0.7)`) for secondary / More Info.
class TvActionButton extends StatelessWidget {
  const TvActionButton({
    super.key,
    required this.label,
    required this.onSelect,
    this.icon,
    this.primary = false,
    this.brandAccent = false,
    this.autofocus = false,
    this.entry = false,
    this.focusNode,
    this.onDirection,
    this.onFocusChange,
  });

  final String label;
  final VoidCallback onSelect;
  final IconData? icon;
  final bool primary;
  final bool brandAccent;
  final bool autofocus;
  final bool entry;
  final FocusNode? focusNode;
  final DpadDirectionCallback? onDirection;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    if (brandAccent) {
      bg = HomeflixColors.accent;
      fg = HomeflixColors.textPrimary;
    } else if (primary) {
      bg = HomeflixColors.textPrimary;
      fg = HomeflixColors.background;
    } else {
      bg = HomeflixColors.moreInfoFill;
      fg = HomeflixColors.textPrimary;
    }

    return DpadFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      entry: entry,
      onSelect: onSelect,
      onDirection: onDirection,
      onFocusChange: onFocusChange,
      effects: tvFocusEffects(
        radius: 4,
        scale: 1.06,
        borderColor: primary ? HomeflixColors.accent : HomeflixColors.textPrimary,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 22, color: fg),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Manrope',
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Netflix-style poster card: artwork-only at rest; scales up with elevation
/// shadow, crisp white ring, and bottom title reveal when focused via D-pad.
class TvPosterCard extends StatelessWidget {
  const TvPosterCard({
    super.key,
    required this.item,
    required this.onSelect,
    this.autofocus = false,
    this.entry = false,
    this.width = 156,
    this.showNewBadge = false,
    this.subtitle,
    this.onFocusChange,
    this.onDirection,
  });

  final MediaItem item;
  final VoidCallback onSelect;
  final bool autofocus;
  final bool entry;
  final double width;
  final bool showNewBadge;
  final String? subtitle;
  final ValueChanged<bool>? onFocusChange;
  final DpadDirectionCallback? onDirection;

  @override
  Widget build(BuildContext context) {
    final progressRatio =
        (item.positionS > 0 && item.durationS != null && item.durationS! > 0)
            ? (item.positionS / item.durationS!).clamp(0.0, 1.0)
            : null;
    final hasPoster = item.posterUrl != null && item.posterUrl!.isNotEmpty;
    final detail = subtitle ??
        item.episodeLabel ??
        (item.year != null ? '${item.year}' : null);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      child: DpadFocusable(
        autofocus: autofocus,
        entry: entry,
        onSelect: onSelect,
        onFocusChange: onFocusChange,
        onDirection: onDirection,
        semanticLabel: item.displayTitle,
        child: const SizedBox.shrink(),
        builder: (context, state, _) {
          final focused = state.focused;
          final scale = state.pressed
              ? 1.02
              : focused
                  ? 1.06
                  : 1.0;

          return AnimatedScale(
            scale: scale,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: width,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(focused ? 6 : 4),
                boxShadow: focused
                    ? const [
                        BoxShadow(
                          color: Color(0xB3000000),
                          blurRadius: 24,
                          offset: Offset(0, 8),
                        ),
                      ]
                    : null,
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(focused ? 6 : 4),
                border: Border.all(
                  color: focused
                      ? HomeflixColors.textPrimary
                      : Colors.transparent,
                  width: 2.5,
                ),
              ),
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(focused ? 6 : 4),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: HomeflixColors.surface),
                      if (item.posterUrl != null && item.posterUrl!.isNotEmpty)
                        CachedNetworkImage(
                          imageUrl: item.posterUrl!,
                          fit: BoxFit.cover,
                          memCacheWidth: 320,
                          // The focus overlay already prints the title.
                          errorWidget: (_, _, _) => _PosterFallback(
                            title: focused ? null : item.displayTitle,
                          ),
                          placeholder: (_, _) => const _PosterFallback(),
                        )
                      else
                        const _PosterFallback(),
                      if (showNewBadge)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: HomeflixColors.accent,
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: const Text(
                              'NEW',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                                color: HomeflixColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      // Reveal metadata overlay smoothly on focus (or when poster missing)
                      AnimatedOpacity(
                        opacity: focused ||
                                !hasPoster ||
                                (subtitle != null && progressRatio != null)
                            ? 1.0
                            : 0.0,
                        duration: const Duration(milliseconds: 150),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.fromLTRB(10, 28, 10, 10),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                // Solid behind the text: posters often
                                // print their own title there.
                                stops: [0, 0.35, 1],
                                colors: [
                                  Colors.transparent,
                                  HomeflixColors.background,
                                  HomeflixColors.background,
                                ],
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item.displayTitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: HomeflixColors.textPrimary,
                                  ),
                                ),
                                if (detail != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      detail,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: HomeflixColors.textSecondary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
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
                            backgroundColor: HomeflixColors.emptyTrack,
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              HomeflixColors.accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback({this.title});

  final String? title;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: HomeflixColors.surface,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            LucideIcons.film,
            size: 32,
            color: HomeflixColors.textMuted,
          ),
          if (title != null) ...[
            const SizedBox(height: 8),
            Text(
              title!,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: HomeflixColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Intercepts the Android TV Back button on root TV screens and asks the user
/// whether to Quit Homeflix or Cancel.
class TvExitGuard extends StatefulWidget {
  const TvExitGuard({super.key, required this.child});

  final Widget child;

  @override
  State<TvExitGuard> createState() => _TvExitGuardState();
}

class _TvExitGuardState extends State<TvExitGuard> {
  bool _dialogOpen = false;
  DateTime _lastClosedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _promptQuit() async {
    if (_dialogOpen || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    // Ignore trailing duplicate Back/popRoute events right after closing.
    if (DateTime.now().difference(_lastClosedAt) <
        const Duration(milliseconds: 300)) {
      return;
    }

    _dialogOpen = true;
    final openedAt = DateTime.now();
    try {
      final shouldQuit = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        barrierColor: const Color(0xCC000000),
        builder: (ctx) => PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            // On Android TV, a single Back press can emit both KeyDownEvent
            // (which opens this dialog) and a trailing platform popRoute.
            // Ignore Back briefly right after opening so the dialog never
            // flashes and disappears immediately.
            if (DateTime.now().difference(openedAt) <
                const Duration(milliseconds: 450)) {
              return;
            }
            Navigator.of(ctx).pop(false);
          },
          child: AlertDialog(
            backgroundColor: HomeflixColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: HomeflixColors.surfaceElevated),
            ),
            titlePadding: const EdgeInsets.fromLTRB(28, 24, 28, 8),
            contentPadding: const EdgeInsets.fromLTRB(28, 4, 28, 24),
            actionsPadding: const EdgeInsets.fromLTRB(28, 0, 28, 24),
            title: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                HomeflixWordmark(fontSize: 18),
                SizedBox(height: 16),
                Text(
                  'Quit HomeFlix?',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: HomeflixColors.textPrimary,
                  ),
                ),
              ],
            ),
            content: const Text(
              'Do you want to exit to the Android TV home screen?',
              style: TextStyle(
                fontSize: 15,
                color: HomeflixColors.textSecondary,
              ),
            ),
            actions: [
              TvDialogButtonPair(
                secondaryLabel: 'Cancel',
                primaryLabel: 'Quit',
                primaryIcon: LucideIcons.logOut,
                primaryBrandAccent: true,
                focusPrimaryFirst: false,
                onSecondary: () => Navigator.of(ctx).pop(false),
                onPrimary: () => Navigator.of(ctx).pop(true),
              ),
            ],
          ),
        ),
      );
      if (shouldQuit == true) {
        await SystemNavigator.pop();
      }
    } finally {
      _lastClosedAt = DateTime.now();
      _dialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _promptQuit();
        }
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _promptQuit();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: widget.child,
      ),
    );
  }
}

/// Deterministic TV-remote-friendly two-button action row for dialogs.
///
/// Explicitly assigns [FocusNode]s, traps focus inside the dialog region,
/// handles Left/Right directly between buttons, and requests focus post-frame
/// so Android TV remotes can always navigate and confirm reliably.
class TvDialogButtonPair extends StatefulWidget {
  const TvDialogButtonPair({
    super.key,
    required this.secondaryLabel,
    required this.onSecondary,
    required this.primaryLabel,
    required this.onPrimary,
    this.primaryIcon,
    this.primaryBrandAccent = false,
    this.focusPrimaryFirst = true,
  });

  final String secondaryLabel;
  final VoidCallback onSecondary;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final IconData? primaryIcon;
  final bool primaryBrandAccent;
  final bool focusPrimaryFirst;

  @override
  State<TvDialogButtonPair> createState() => _TvDialogButtonPairState();
}

class _TvDialogButtonPairState extends State<TvDialogButtonPair> {
  final _scopeNode = FocusScopeNode(debugLabel: 'tv_dialog_actions_scope');
  final _secondaryFocus = FocusNode(debugLabel: 'tv_dialog_secondary');
  final _primaryFocus = FocusNode(debugLabel: 'tv_dialog_primary');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = widget.focusPrimaryFirst ? _primaryFocus : _secondaryFocus;
      target.requestFocus();
    });
  }

  @override
  void dispose() {
    _secondaryFocus.dispose();
    _primaryFocus.dispose();
    _scopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: _scopeNode,
      autofocus: true,
      child: DpadRegion(
        horizontalEdge: DpadEdgeBehavior.stop,
        verticalEdge: DpadEdgeBehavior.stop,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TvActionButton(
              focusNode: _secondaryFocus,
              label: widget.secondaryLabel,
              autofocus: !widget.focusPrimaryFirst,
              entry: !widget.focusPrimaryFirst,
              onSelect: widget.onSecondary,
              onDirection: (dir) {
                if (dir == TraversalDirection.right) {
                  _primaryFocus.requestFocus();
                  return true;
                }
                if (dir == TraversalDirection.left ||
                    dir == TraversalDirection.up ||
                    dir == TraversalDirection.down) {
                  return true;
                }
                return false;
              },
            ),
            const SizedBox(width: 12),
            TvActionButton(
              focusNode: _primaryFocus,
              label: widget.primaryLabel,
              icon: widget.primaryIcon,
              primary: !widget.primaryBrandAccent,
              brandAccent: widget.primaryBrandAccent,
              autofocus: widget.focusPrimaryFirst,
              entry: widget.focusPrimaryFirst,
              onSelect: widget.onPrimary,
              onDirection: (dir) {
                if (dir == TraversalDirection.left) {
                  _secondaryFocus.requestFocus();
                  return true;
                }
                if (dir == TraversalDirection.right ||
                    dir == TraversalDirection.up ||
                    dir == TraversalDirection.down) {
                  return true;
                }
                return false;
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Deterministic TV-remote-friendly single action button for dialogs
/// (e.g. Cancel during OTA download).
class TvDialogSingleButton extends StatefulWidget {
  const TvDialogSingleButton({
    super.key,
    required this.label,
    required this.onSelect,
    this.brandAccent = false,
  });

  final String label;
  final VoidCallback onSelect;
  final bool brandAccent;

  @override
  State<TvDialogSingleButton> createState() => _TvDialogSingleButtonState();
}

class _TvDialogSingleButtonState extends State<TvDialogSingleButton> {
  final _focusNode = FocusNode(debugLabel: 'tv_dialog_single');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DpadRegion(
      horizontalEdge: DpadEdgeBehavior.stop,
      verticalEdge: DpadEdgeBehavior.stop,
      child: TvActionButton(
        focusNode: _focusNode,
        label: widget.label,
        brandAccent: widget.brandAccent,
        autofocus: true,
        entry: true,
        onSelect: widget.onSelect,
      ),
    );
  }
}
