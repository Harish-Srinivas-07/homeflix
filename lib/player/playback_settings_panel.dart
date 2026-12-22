import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import 'track_picker.dart';

const playbackRates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
const subtitleSizes = {
  'Small': 0.75,
  'Normal': 1.0,
  'Large': 1.3,
  'Extra large': 1.6,
};

String subtitleTimingLabel(Duration delay) {
  if (delay == Duration.zero) return 'On time';
  final s = (delay.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return delay.isNegative ? '$s s earlier' : '+$s s later';
}

typedef _Row = ({
  String key,
  String? header,
  String title,
  String? subtitle,
  bool selected,
  VoidCallback onTap,
});

/// Right side panel for speed, subtitles, autoplay and intro marking.
class PlaybackSettingsPanel extends StatefulWidget {
  const PlaybackSettingsPanel({
    super.key,
    required this.isTv,
    required this.tuning,
    required this.rate,
    required this.subtitleScale,
    required this.subtitleDelay,
    required this.autoplay,
    required this.onRate,
    required this.onSubtitleScale,
    required this.onSubtitleDelay,
    required this.onAutoplay,
    required this.onClose,
    this.canMarkIntro = false,
    this.introStart,
    this.introEnd,
    this.onIntroStart,
    this.onIntroEnd,
    this.onIntroClear,
  });

  final bool isTv;

  /// False when the engine cannot change speed or subtitles.
  final bool tuning;
  final double rate, subtitleScale;
  final Duration subtitleDelay;
  final bool autoplay, canMarkIntro;
  final ValueChanged<double> onRate, onSubtitleScale;
  final ValueChanged<Duration> onSubtitleDelay;
  final ValueChanged<bool> onAutoplay;
  final VoidCallback onClose;

  /// Times picked so far, already formatted.
  final String? introStart, introEnd;
  final VoidCallback? onIntroStart, onIntroEnd, onIntroClear;

  @override
  State<PlaybackSettingsPanel> createState() => _PlaybackSettingsPanelState();
}

class _PlaybackSettingsPanelState extends State<PlaybackSettingsPanel> {
  final _scope = FocusScopeNode(debugLabel: 'settings_panel_scope');
  final _nodes = <String, FocusNode>{};

  FocusNode _node(String key) =>
      _nodes.putIfAbsent(key, () => FocusNode(debugLabel: 'setting_$key'));

  @override
  void initState() {
    super.initState();
    if (!widget.isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rows = _rows();
      _node(
        rows.firstWhere((r) => r.selected, orElse: () => rows.first).key,
      ).requestFocus();
    });
  }

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    _scope.dispose();
    super.dispose();
  }

  List<_Row> _rows() {
    final w = widget;
    _Row row(
      String key,
      String title,
      VoidCallback onTap, {
      String? header,
      String? subtitle,
      bool selected = false,
    }) =>
        (
          key: key,
          header: header,
          title: title,
          subtitle: subtitle,
          selected: selected,
          onTap: onTap,
        );
    const step = Duration(milliseconds: 500);
    return [
      if (w.tuning) ...[
        for (final r in playbackRates)
          row(
            'rate_$r',
            r == 1 ? '1x (normal)' : '${r == r.roundToDouble() ? r.round() : r}x',
            () => w.onRate(r),
            header: r == playbackRates.first ? 'Speed' : null,
            selected: w.rate == r,
          ),
        for (final s in subtitleSizes.entries)
          row(
            'size_${s.value}',
            s.key,
            () => w.onSubtitleScale(s.value),
            header: s.key == subtitleSizes.keys.first ? 'Subtitle size' : null,
            selected: w.subtitleScale == s.value,
          ),
        row(
          'delay_minus',
          '- 0.5 s',
          () => w.onSubtitleDelay(w.subtitleDelay - step),
          header: 'Subtitle timing: ${subtitleTimingLabel(w.subtitleDelay)}',
          subtitle: 'Show subtitles earlier',
        ),
        row(
          'delay_plus',
          '+ 0.5 s',
          () => w.onSubtitleDelay(w.subtitleDelay + step),
          subtitle: 'Show subtitles later',
        ),
        row('delay_reset', 'Reset timing',
            () => w.onSubtitleDelay(Duration.zero)),
      ],
      row(
        'autoplay',
        'Play next episode',
        () => w.onAutoplay(!w.autoplay),
        header: 'Autoplay',
        subtitle: w.autoplay ? 'On' : 'Off',
        selected: w.autoplay,
      ),
      if (w.canMarkIntro) ...[
        row(
          'intro_start',
          'Starts here',
          () => w.onIntroStart?.call(),
          header: 'Mark intro',
          subtitle: w.introStart,
        ),
        row('intro_end', 'Ends here', () => w.onIntroEnd?.call(),
            subtitle: w.introEnd),
        row('intro_clear', 'Clear', () => w.onIntroClear?.call()),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tv = widget.isTv;
    final rows = _rows();

    bool move(int i, TraversalDirection dir) {
      if (dir == TraversalDirection.up && i > 0) {
        _node(rows[i - 1].key).requestFocus();
      } else if (dir == TraversalDirection.down && i < rows.length - 1) {
        _node(rows[i + 1].key).requestFocus();
      }
      return true;
    }

    final content = Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(tv ? 20 : 16, tv ? 16 : 12, 6, 8),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Playback settings',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: HomeflixColors.textPrimary,
                  ),
                ),
              ),
              if (!tv)
                IconButton(
                  key: const Key('panel_close'),
                  tooltip: 'Close',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(LucideIcons.x, size: 20),
                  onPressed: widget.onClose,
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: HomeflixColors.divider),
        Expanded(
          // Every row is built, so D-pad focus can always reach the next one.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, r) in rows.indexed) ...[
                  if (r.header != null)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 10, bottom: 8),
                      child: Text(
                        r.header!,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TrackRow(
                      key: Key('setting_${r.key}'),
                      title: r.title,
                      subtitle: r.subtitle,
                      selected: r.selected,
                      isTv: tv,
                      autofocus: false,
                      focusNode: tv ? _node(r.key) : null,
                      onDirection: tv ? (dir) => move(i, dir) : null,
                      onTap: r.onTap,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
    return Material(
      color: const Color(0xF2141414),
      child: SizedBox(
        width: tv ? 460 : 360,
        child: tv
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: FocusScope(
                  node: _scope,
                  autofocus: true,
                  child: DpadRegion(
                    horizontalEdge: DpadEdgeBehavior.stop,
                    verticalEdge: DpadEdgeBehavior.stop,
                    child: content,
                  ),
                ),
              )
            : SafeArea(left: false, child: content),
      ),
    );
  }
}
