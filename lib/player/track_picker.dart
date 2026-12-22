import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:media_kit/media_kit.dart';

import '../core/theme.dart';
import '../tv/tv_widgets.dart';

const _languageNames = <String, String>{
  'en': 'English',
  'eng': 'English',
  'hi': 'Hindi',
  'hin': 'Hindi',
  'ta': 'Tamil',
  'tam': 'Tamil',
  'te': 'Telugu',
  'tel': 'Telugu',
  'ml': 'Malayalam',
  'mal': 'Malayalam',
  'kn': 'Kannada',
  'kan': 'Kannada',
  'bn': 'Bengali',
  'ben': 'Bengali',
  'mr': 'Marathi',
  'mar': 'Marathi',
  'pa': 'Punjabi',
  'pan': 'Punjabi',
  'ja': 'Japanese',
  'jpn': 'Japanese',
  'ko': 'Korean',
  'kor': 'Korean',
  'es': 'Spanish',
  'spa': 'Spanish',
  'fr': 'French',
  'fra': 'French',
  'fre': 'French',
  'de': 'German',
  'deu': 'German',
  'ger': 'German',
  'it': 'Italian',
  'ita': 'Italian',
  'pt': 'Portuguese',
  'por': 'Portuguese',
  'ru': 'Russian',
  'rus': 'Russian',
  'zh': 'Chinese',
  'zho': 'Chinese',
  'chi': 'Chinese',
  'ar': 'Arabic',
  'ara': 'Arabic',
  'tr': 'Turkish',
  'tur': 'Turkish',
  'th': 'Thai',
  'tha': 'Thai',
  'id': 'Indonesian',
  'ind': 'Indonesian',
  'vi': 'Vietnamese',
  'vie': 'Vietnamese',
  'und': 'Unknown',
};

String? _humanizeLanguage(String? code) {
  final clean = code?.trim().toLowerCase();
  if (clean == null || clean.isEmpty) return null;
  if (_languageNames.containsKey(clean)) return _languageNames[clean];
  final prefix = clean.split(RegExp(r'[-_]')).first;
  if (_languageNames.containsKey(prefix)) return _languageNames[prefix];
  return clean.toUpperCase();
}

String? _formatChannels(String? channels, int? count) {
  final ch = channels?.trim().toLowerCase();
  if (ch != null && ch.isNotEmpty) {
    if (ch == 'mono' || ch == '1.0') return 'Mono';
    if (ch == 'stereo' || ch == '2.0') return 'Stereo';
    if (ch.contains('5.1')) return '5.1';
    if (ch.contains('7.1')) return '7.1';
  }
  if (count == 1) return 'Mono';
  if (count == 2) return 'Stereo';
  if (count == 6) return '5.1';
  if (count == 8) return '7.1';
  if (count != null && count > 0) return '$count ch';
  return null;
}

({String title, String? subtitle}) describeTrack(
  Object track,
  int number,
  bool audio,
) {
  if (track is AudioTrack) {
    if (track.id == 'no') {
      return (title: 'Off (Mute)', subtitle: 'Disable audio output');
    }
    if (track.id == 'auto') {
      return (
        title: 'Auto (Default)',
        subtitle: 'Let the player choose the best track',
      );
    }
    final rawTitle = track.title?.trim();
    final lang = _humanizeLanguage(track.language);
    final title = (rawTitle != null && rawTitle.isNotEmpty)
        ? rawTitle
        : (lang ?? 'Audio Track $number');
    final details = <String>[
      if (lang != null && !title.toLowerCase().contains(lang.toLowerCase()))
        lang,
      if (_formatChannels(track.channels, track.channelscount) != null)
        _formatChannels(track.channels, track.channelscount)!,
      if (track.codec != null && track.codec!.trim().isNotEmpty)
        track.codec!.trim().toUpperCase(),
      if (track.isDefault == true) 'Default',
    ];
    return (
      title: title,
      subtitle: details.isEmpty ? null : details.join(' · '),
    );
  }

  if (track is SubtitleTrack) {
    if (track.id == 'no') {
      return (title: 'Off', subtitle: 'Hide subtitles');
    }
    if (track.id == 'auto') {
      return (
        title: 'Auto (Default)',
        subtitle: 'Show default subtitles if available',
      );
    }
    final rawTitle = track.title?.trim();
    final lang = _humanizeLanguage(track.language);
    final title = (rawTitle != null && rawTitle.isNotEmpty)
        ? rawTitle
        : (lang ?? 'Subtitle $number');
    final details = <String>[
      if (lang != null && !title.toLowerCase().contains(lang.toLowerCase()))
        lang,
      if (track.codec != null && track.codec!.trim().isNotEmpty)
        track.codec!.trim().toUpperCase(),
      if (track.isDefault == true) 'Default',
    ];
    return (
      title: title,
      subtitle: details.isEmpty ? null : details.join(' · '),
    );
  }

  return (title: 'Track $number', subtitle: null);
}

String _trackId(Object t) => t is AudioTrack
    ? t.id
    : t is SubtitleTrack
        ? t.id
        : '';

// Put Off / Auto first so users immediately understand the choices,
// followed by the actual embedded/external tracks.
List<Object> orderTracks(List<Object> rawList) => <Object>[
      ...rawList.where((t) => _trackId(t) == 'no'),
      ...rawList.where((t) => _trackId(t) == 'auto'),
      ...rawList.where((t) {
        final id = _trackId(t);
        return id != 'no' && id != 'auto';
      }),
    ];

int trackNumber(List<Object> list, int index) =>
    list.take(index + 1).where((t) {
      final id = _trackId(t);
      return id != 'no' && id != 'auto';
    }).length;

class TrackSidePanel extends StatefulWidget {
  const TrackSidePanel({
    super.key,
    required this.tracks,
    required this.selected,
    required this.isTv,
    required this.initialAudio,
    required this.onPick,
    required this.onClose,
    this.onAddSubtitle,
  });

  final Tracks tracks;
  final Track selected;
  final bool isTv;
  final bool initialAudio;
  final void Function(Object) onPick;
  final VoidCallback onClose;

  /// Phone only: pick a .srt/.vtt file. TVs get files added from the phone.
  final VoidCallback? onAddSubtitle;

  @override
  State<TrackSidePanel> createState() => _TrackSidePanelState();
}

class _TrackSidePanelState extends State<TrackSidePanel> {
  late bool audio = widget.initialAudio;
  final _panelScope = FocusScopeNode(debugLabel: 'track_panel_scope');
  final _audioTabFocus = FocusNode(debugLabel: 'panel_tab_audio');
  final _subsTabFocus = FocusNode(debugLabel: 'panel_tab_subtitles');
  List<FocusNode> _rowNodes = [];

  List<Object> get _currentList => orderTracks(
        audio ? widget.tracks.audio : widget.tracks.subtitle,
      );

  void _syncRowNodes(int count) {
    if (_rowNodes.length == count) return;
    if (_rowNodes.length < count) {
      for (var i = _rowNodes.length; i < count; i++) {
        _rowNodes.add(FocusNode(debugLabel: 'track_row_$i'));
      }
    } else {
      for (var i = count; i < _rowNodes.length; i++) {
        _rowNodes[i].dispose();
      }
      _rowNodes = _rowNodes.sublist(0, count);
    }
  }

  void _focusActiveTab() {
    if (!mounted) return;
    (audio ? _audioTabFocus : _subsTabFocus).requestFocus();
  }

  void _focusFirstOrSelectedRow(List<Object> list) {
    if (list.isEmpty || _rowNodes.isEmpty) return;
    final idx = list.indexWhere(
      (t) => audio
          ? t == widget.selected.audio
          : t == widget.selected.subtitle,
    );
    final preferred = idx >= 0 ? idx : 0;
    if (_rowNodes[preferred].context != null) {
      _rowNodes[preferred].requestFocus();
    } else if (_rowNodes[0].context != null) {
      _rowNodes[0].requestFocus();
    }
  }

  void _switchTab(bool toAudio) {
    if (audio == toAudio) return;
    setState(() => audio = toAudio);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusActiveTab());
  }

  @override
  void initState() {
    super.initState();
    if (widget.isTv) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusActiveTab());
    }
  }

  @override
  void dispose() {
    for (final n in _rowNodes) {
      n.dispose();
    }
    _audioTabFocus.dispose();
    _subsTabFocus.dispose();
    _panelScope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = _currentList;
    final tv = widget.isTv;
    if (tv) _syncRowNodes(list.length);

    final content = Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(tv ? 16 : 12, tv ? 16 : 12, 6, 8),
          child: Row(
            children: [
              _PanelTab(
                key: const Key('panel_tab_audio'),
                label: 'Audio',
                icon: LucideIcons.volume2,
                on: audio,
                isTv: tv,
                focusNode: tv ? _audioTabFocus : null,
                autofocus: tv && audio,
                onTap: () => _switchTab(true),
                onDirection: tv
                    ? (dir) {
                        if (dir == TraversalDirection.right) {
                          _subsTabFocus.requestFocus();
                          return true;
                        }
                        if (dir == TraversalDirection.down) {
                          _focusFirstOrSelectedRow(list);
                          return true;
                        }
                        return dir == TraversalDirection.left ||
                            dir == TraversalDirection.up;
                      }
                    : null,
              ),
              SizedBox(width: tv ? 8 : 6),
              _PanelTab(
                key: const Key('panel_tab_subtitles'),
                label: 'Subtitles',
                icon: LucideIcons.captions,
                on: !audio,
                isTv: tv,
                focusNode: tv ? _subsTabFocus : null,
                autofocus: tv && !audio,
                onTap: () => _switchTab(false),
                onDirection: tv
                    ? (dir) {
                        if (dir == TraversalDirection.left) {
                          _audioTabFocus.requestFocus();
                          return true;
                        }
                        if (dir == TraversalDirection.down) {
                          _focusFirstOrSelectedRow(list);
                          return true;
                        }
                        return dir == TraversalDirection.right ||
                            dir == TraversalDirection.up;
                      }
                    : null,
              ),
              const Spacer(),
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
          child: list.isEmpty
              ? Center(
                  child: Text(
                    audio ? 'No audio tracks' : 'No subtitles',
                    style: const TextStyle(color: HomeflixColors.textSecondary),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final t = list[i];
                    final sel = audio
                        ? t == widget.selected.audio
                        : t == widget.selected.subtitle;
                    final info = describeTrack(t, trackNumber(list, i), audio);
                    return TrackRow(
                      title: info.title,
                      subtitle: info.subtitle,
                      selected: sel,
                      isTv: tv,
                      focusNode: tv ? _rowNodes[i] : null,
                      autofocus: false,
                      onDirection: tv
                          ? (dir) {
                              if (dir == TraversalDirection.up) {
                                if (i == 0) {
                                  _focusActiveTab();
                                  return true;
                                }
                                if (_rowNodes[i - 1].context != null) {
                                  _rowNodes[i - 1].requestFocus();
                                  return true;
                                }
                                return false;
                              }
                              if (dir == TraversalDirection.down) {
                                if (i < _rowNodes.length - 1) {
                                  if (_rowNodes[i + 1].context != null) {
                                    _rowNodes[i + 1].requestFocus();
                                    return true;
                                  }
                                  return false;
                                }
                                return true;
                              }
                              if (dir == TraversalDirection.left) {
                                _switchTab(true);
                                return true;
                              }
                              if (dir == TraversalDirection.right) {
                                _switchTab(false);
                                return true;
                              }
                              return false;
                            }
                          : null,
                      onTap: () => widget.onPick(t),
                    );
                  },
                ),
        ),
        if (!audio && widget.onAddSubtitle != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton.icon(
                key: const Key('panel_add_subtitle'),
                onPressed: widget.onAddSubtitle,
                icon: const Icon(LucideIcons.plus, size: 18),
                label: const Text('Add subtitle file'),
              ),
            ),
          )
        else if (!audio && tv)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              'To add a .srt file, open Library in HomeFlix on your phone.',
              style: TextStyle(
                fontSize: 13,
                color: HomeflixColors.textSecondary,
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
                  node: _panelScope,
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

class _PanelTab extends StatelessWidget {
  const _PanelTab({
    super.key,
    required this.label,
    required this.icon,
    required this.on,
    required this.isTv,
    required this.autofocus,
    required this.onTap,
    this.focusNode,
    this.onDirection,
  });

  final String label;
  final IconData icon;
  final bool on;
  final bool isTv;
  final bool autofocus;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final DpadDirectionCallback? onDirection;

  @override
  Widget build(BuildContext context) {
    Widget face(bool focused) => AnimatedScale(
          scale: focused ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 120),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: isTv ? 14 : 10,
              vertical: isTv ? 10 : 8,
            ),
            decoration: BoxDecoration(
              color: focused
                  ? HomeflixColors.textPrimary
                  : on
                      ? HomeflixColors.accent.withValues(alpha: 0.18)
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: focused
                  ? Border.all(color: HomeflixColors.accent, width: 2.0)
                  : on
                      ? Border.all(
                          color: HomeflixColors.accent.withValues(alpha: 0.7),
                          width: 1.5,
                        )
                      : Border.all(color: Colors.transparent, width: 1.5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: isTv ? 18 : 16,
                  color: focused
                      ? HomeflixColors.background
                      : on
                          ? HomeflixColors.textPrimary
                          : HomeflixColors.textSecondary,
                ),
                SizedBox(width: isTv ? 8 : 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: isTv ? 16 : 13,
                    fontWeight: (on || focused) ? FontWeight.w700 : FontWeight.w500,
                    color: focused
                        ? HomeflixColors.background
                        : on
                            ? HomeflixColors.textPrimary
                            : HomeflixColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        );

    if (isTv) {
      return DpadFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        onSelect: onTap,
        onDirection: onDirection,
        builder: (_, state, _) => face(state.focused),
        child: const SizedBox.shrink(),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: face(false),
      ),
    );
  }
}

// One row. Title/subtitle come from describeTrack().
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.isTv,
    required this.autofocus,
    required this.onTap,
    this.focusNode,
    this.onDirection,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final bool isTv;
  final bool autofocus;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final DpadDirectionCallback? onDirection;

  @override
  Widget build(BuildContext context) {
    final face = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: selected
            ? HomeflixColors.accent.withValues(alpha: 0.14)
            : HomeflixColors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected ? HomeflixColors.accent : Colors.transparent,
          width: 1.2,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    color: HomeflixColors.textPrimary,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Icon(
            selected ? LucideIcons.circleCheck : LucideIcons.circle,
            size: 20,
            color: selected
                ? HomeflixColors.accent
                : HomeflixColors.textSecondary,
          ),
        ],
      ),
    );
    if (isTv) {
      return DpadFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        onSelect: onTap,
        onDirection: onDirection,
        effects: tvFocusEffects(radius: 12, scale: 1.02),
        child: face,
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: face,
      ),
    );
  }
}
