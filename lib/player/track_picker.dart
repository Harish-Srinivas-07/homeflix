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

Future<void> showTrackPicker(
  BuildContext context, {
  required bool audio,
  required Tracks tracks,
  required Track selected,
  required bool isTv,
  required void Function(Object track) onPick,
}) async {
  final raw = audio ? tracks.audio : tracks.subtitle;
  if (raw.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          audio ? 'No audio tracks available.' : 'No subtitles available.',
        ),
      ),
    );
    return;
  }
  final list = orderTracks(raw);
  Widget body(BuildContext ctx) => TrackList(
        audio: audio,
        list: list,
        selected: selected,
        isTv: isTv,
        onPick: (t) {
          onPick(t);
          Navigator.of(ctx).pop();
        },
        onClose: () => Navigator.of(ctx).pop(),
      );
  if (isTv) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: HomeflixColors.surface,
        child: SizedBox(width: 520, child: body(ctx)),
      ),
    );
  } else {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: HomeflixColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.72),
          child: body(ctx),
        ),
      ),
    );
  }
}

class TrackList extends StatelessWidget {
  const TrackList({
    super.key,
    required this.audio,
    required this.list,
    required this.selected,
    required this.isTv,
    required this.onPick,
    required this.onClose,
  });

  final bool audio;
  final List<Object> list;
  final Track selected;
  final bool isTv;
  final void Function(Object track) onPick;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final realCount = list.where((t) {
      final id = _trackId(t);
      return id != 'no' && id != 'auto';
    }).length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!isTv) ...[
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: HomeflixColors.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
          child: Row(
            children: [
              Icon(
                audio ? LucideIcons.volume2 : LucideIcons.captions,
                size: 20,
                color: HomeflixColors.accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      audio ? 'Audio' : 'Subtitles',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: HomeflixColors.textPrimary,
                      ),
                    ),
                    Text(
                      realCount == 1
                          ? '1 track available'
                          : '$realCount tracks available',
                      style: const TextStyle(
                        fontSize: 12,
                        color: HomeflixColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (!isTv)
                IconButton(
                  tooltip: 'Close',
                  onPressed: onClose,
                  icon: const Icon(LucideIcons.x, size: 20),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: HomeflixColors.divider),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, index) {
              final track = list[index];
              final trackNumber = list.take(index + 1).where((t) {
                final id = _trackId(t);
                return id != 'no' && id != 'auto';
              }).length;
              final isSelected = audio
                  ? track == selected.audio
                  : track == selected.subtitle;
              final info = describeTrack(track, trackNumber, audio);

              return TrackRow(
                title: info.title,
                subtitle: info.subtitle,
                selected: isSelected,
                isTv: isTv,
                autofocus: isSelected || index == 0,
                onTap: () => onPick(track),
              );
            },
          ),
        ),
      ],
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
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final bool isTv;
  final bool autofocus;
  final VoidCallback onTap;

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
        autofocus: autofocus,
        onSelect: onTap,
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
