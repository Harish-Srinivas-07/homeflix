import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:media_kit/media_kit.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/player_config.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../env.dart';

class MobilePlayerScreen extends ConsumerStatefulWidget {
  const MobilePlayerScreen({
    super.key,
    required this.item,
    this.seriesEpisodes = const [],
    this.overrideStartPositionS,
  });

  final MediaItem item;
  final List<MediaItem> seriesEpisodes;
  final int? overrideStartPositionS;

  @override
  ConsumerState<MobilePlayerScreen> createState() => _MobilePlayerScreenState();
}

class _MobilePlayerScreenState extends ConsumerState<MobilePlayerScreen> {
  late final PlaybackEngine _engine;
  late final HomeflixApiClient? _apiClient;

  late MediaItem _currentItem = widget.item;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffered = Duration.zero;
  bool _playing = false;
  bool _buffering = true;
  bool _overlayVisible = true;
  bool _refreshingUrl = false;
  double? _dragSeconds;
  String? _error;

  Tracks _tracks = const Tracks();
  Track _selectedTracks = const Track();

  Timer? _hideTimer;
  Timer? _progressTimer;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
      DeviceOrientation.portraitUp,
    ]);
    _apiClient = ref.read(tvApiClientProvider);
    _engine = ref.read(playbackEngineFactoryProvider)();
    _bindStreams();
    _openItem(_currentItem, startPositionS: widget.overrideStartPositionS);
  }

  void _bindStreams() {
    _subs.add(
      _engine.positionStream.listen((pos) {
        if (mounted) setState(() => _position = pos);
      }),
    );
    _subs.add(
      _engine.durationStream.listen((dur) {
        if (mounted) setState(() => _duration = dur);
      }),
    );
    _subs.add(
      _engine.bufferStream.listen((buf) {
        if (mounted) setState(() => _buffered = buf);
      }),
    );
    _subs.add(
      _engine.bufferingStream.listen((buf) {
        if (mounted) setState(() => _buffering = buf);
      }),
    );
    _subs.add(
      _engine.playingStream.listen((playing) {
        if (mounted) setState(() => _playing = playing);
      }),
    );
    _subs.add(
      _engine.tracksStream.listen((tracks) {
        if (mounted) setState(() => _tracks = tracks);
      }),
    );
    _subs.add(
      _engine.trackStream.listen((track) {
        if (mounted) setState(() => _selectedTracks = track);
      }),
    );
    _subs.add(
      _engine.errorStream.listen((message) {
        if (!mounted || message.isEmpty) return;
        if (message.contains('403') && !_refreshingUrl) {
          _refreshAndResume();
        } else {
          setState(() => _error = message);
        }
      }),
    );
  }

  Future<void> _openItem(MediaItem item, {int? startPositionS}) async {
    final client = _apiClient;
    if (client == null) {
      setState(() {
        _error = 'Watch access is not paired.';
        _buffering = false;
      });
      return;
    }

    setState(() {
      _currentItem = item;
      _error = null;
      _buffering = true;
    });

    try {
      final session = await client.getPlaybackSession(item.id);
      if (!mounted) return;
      final resumeSec = startPositionS ?? session.positionS;
      await _engine.open(
        session.url,
        start: resumeSec > 0 ? Duration(seconds: resumeSec) : null,
        play: true,
      );
      _progressTimer?.cancel();
      _progressTimer = Timer.periodic(
        Env.progressSaveInterval,
        (_) => _saveProgress(),
      );
      _scheduleOverlayHide();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Playback failed: $e';
        _buffering = false;
      });
    }
  }

  Future<void> _refreshAndResume() async {
    _refreshingUrl = true;
    try {
      await _openItem(_currentItem, startPositionS: _position.inSeconds);
    } finally {
      _refreshingUrl = false;
    }
  }

  Future<void> _saveProgress() async {
    final client = _apiClient;
    if (client == null) return;
    final posSec = _position.inSeconds;
    if (posSec <= 0) return;
    try {
      await client.saveProgress(_currentItem.id, posSec);
    } catch (_) {
      // Best-effort resume save
    }
  }

  void _scheduleOverlayHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _playing && _dragSeconds == null) {
        setState(() => _overlayVisible = false);
      }
    });
  }

  void _toggleOverlay() {
    setState(() => _overlayVisible = !_overlayVisible);
    if (_overlayVisible) _scheduleOverlayHide();
  }

  Future<void> _seekBy(Duration delta) async {
    final maxMs = _duration.inMilliseconds;
    final nextMs = (_position + delta).inMilliseconds.clamp(
          0,
          maxMs > 0 ? maxMs : 1 << 30,
        );
    await _engine.seek(Duration(milliseconds: nextMs));
    _scheduleOverlayHide();
  }

  MediaItem? get _nextEpisode {
    if (widget.seriesEpisodes.length < 2) return null;
    final idx =
        widget.seriesEpisodes.indexWhere((ep) => ep.id == _currentItem.id);
    if (idx < 0 || idx + 1 >= widget.seriesEpisodes.length) return null;
    return widget.seriesEpisodes[idx + 1];
  }

  static const _languageNames = <String, String>{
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

  ({String title, String? subtitle}) _describeTrack(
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

  Future<void> _showTrackSheet({required bool audio}) async {
    final rawList = audio ? _tracks.audio : _tracks.subtitle;
    if (rawList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            audio
                ? 'No audio tracks available for this video.'
                : 'No subtitles available for this video.',
          ),
        ),
      );
      return;
    }

    // Put Off / Auto first so users immediately understand the choices,
    // followed by the actual embedded/external tracks.
    final list = <Object>[
      ...rawList.where((t) {
        final id = t is AudioTrack
            ? t.id
            : t is SubtitleTrack
                ? t.id
                : '';
        return id == 'no';
      }),
      ...rawList.where((t) {
        final id = t is AudioTrack
            ? t.id
            : t is SubtitleTrack
                ? t.id
                : '';
        return id == 'auto';
      }),
      ...rawList.where((t) {
        final id = t is AudioTrack
            ? t.id
            : t is SubtitleTrack
                ? t.id
                : '';
        return id != 'no' && id != 'auto';
      }),
    ];

    final realCount = list.where((t) {
      final id = t is AudioTrack
          ? t.id
          : t is SubtitleTrack
              ? t.id
              : '';
      return id != 'no' && id != 'auto';
    }).length;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: HomeflixColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final maxSheetHeight = MediaQuery.sizeOf(ctx).height * 0.72;

        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxSheetHeight),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: HomeflixColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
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
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(ctx).pop(),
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
                      final trackNumber = list
                          .take(index + 1)
                          .where((t) {
                            final id = t is AudioTrack
                                ? t.id
                                : t is SubtitleTrack
                                    ? t.id
                                    : '';
                            return id != 'no' && id != 'auto';
                          })
                          .length;
                      final selected = audio
                          ? track == _selectedTracks.audio
                          : track == _selectedTracks.subtitle;
                      final info = _describeTrack(track, trackNumber, audio);

                      return Material(
                        color: selected
                            ? HomeflixColors.accent.withValues(alpha: 0.14)
                            : HomeflixColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            if (audio && track is AudioTrack) {
                              _engine.setAudioTrack(track);
                            } else if (!audio && track is SubtitleTrack) {
                              _engine.setSubtitleTrack(track);
                            }
                            Navigator.of(ctx).pop();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? HomeflixColors.accent
                                    : Colors.transparent,
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        info.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: HomeflixColors.textPrimary,
                                        ),
                                      ),
                                      if (info.subtitle != null) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          info.subtitle!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: HomeflixColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Icon(
                                  selected
                                      ? LucideIcons.circleCheck
                                      : LucideIcons.circle,
                                  size: 20,
                                  color: selected
                                      ? HomeflixColors.accent
                                      : HomeflixColors.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    _scheduleOverlayHide();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _saveProgress();
    _engine.stop();
    _engine.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final durSec = _duration.inSeconds.toDouble();
    final posSec = _dragSeconds ??
        _position.inSeconds
            .toDouble()
            .clamp(0.0, durSec > 0 ? durSec : 1.0);
    final bufRatio = durSec > 0
        ? (_buffered.inSeconds / durSec).clamp(0.0, 1.0)
        : 0.0;
    final remaining = _duration > Duration(seconds: posSec.round())
        ? _duration - Duration(seconds: posSec.round())
        : Duration.zero;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleOverlay,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _engine.buildVideo(),
            if (!_overlayVisible && _buffering && _error == null)
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    color: Color(0x99000000),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton(
                        onPressed: _refreshAndResume,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_overlayVisible)
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xCC000000),
                      Colors.transparent,
                      Colors.transparent,
                      Color(0xEE000000),
                    ],
                  ),
                ),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(LucideIcons.arrowLeft),
                              onPressed: () async {
                                await _saveProgress();
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _currentItem.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (_currentItem.episodeLabel != null)
                                    Text(
                                      _currentItem.episodeLabel!,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: HomeflixColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              iconSize: 30,
                              icon: const Icon(LucideIcons.rotateCcw),
                              onPressed: () =>
                                  _seekBy(const Duration(seconds: -10)),
                            ),
                            const SizedBox(width: 24),
                            SizedBox(
                              width: 64,
                              height: 64,
                              child: Material(
                                color: HomeflixColors.accent,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () async {
                                    await _engine.playOrPause();
                                    if (!_engine.isPlaying) {
                                      await _saveProgress();
                                    }
                                    _scheduleOverlayHide();
                                  },
                                  child: Center(
                                    child: (_buffering && _error == null)
                                        ? const SizedBox(
                                            width: 26,
                                            height: 26,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 3,
                                              color: Colors.white,
                                            ),
                                          )
                                        : Icon(
                                            _playing
                                                ? LucideIcons.pause
                                                : LucideIcons.play,
                                            size: 28,
                                            color: Colors.white,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 24),
                            IconButton(
                              iconSize: 30,
                              icon: const Icon(LucideIcons.rotateCw),
                              onPressed: () =>
                                  _seekBy(const Duration(seconds: 10)),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            Container(
                              height: 4,
                              margin:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: HomeflixColors.emptyTrack,
                                borderRadius: BorderRadius.circular(2),
                              ),
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: bufRatio,
                                child: Container(
                                  color: HomeflixColors.bufferTrack,
                                ),
                              ),
                            ),
                            Slider(
                              value: durSec > 0 ? posSec : 0,
                              max: durSec > 0 ? durSec : 1,
                              activeColor: HomeflixColors.accent,
                              inactiveColor: Colors.transparent,
                              onChanged: (v) =>
                                  setState(() => _dragSeconds = v),
                              onChangeEnd: (v) async {
                                setState(() => _dragSeconds = null);
                                await _engine.seek(
                                  Duration(seconds: v.round()),
                                );
                                _scheduleOverlayHide();
                              },
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Text(
                              formatDuration(Duration(seconds: posSec.round())),
                              style: const TextStyle(fontSize: 12),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: () => _showTrackSheet(audio: true),
                              icon: const Icon(LucideIcons.volume2, size: 17),
                              label: const Text('Audio'),
                            ),
                            TextButton.icon(
                              onPressed: () => _showTrackSheet(audio: false),
                              icon: const Icon(LucideIcons.captions, size: 17),
                              label: const Text('Subtitles'),
                            ),
                            if (_nextEpisode != null)
                              TextButton.icon(
                                onPressed: () async {
                                  await _saveProgress();
                                  await _openItem(_nextEpisode!);
                                },
                                icon: const Icon(
                                  LucideIcons.skipForward,
                                  size: 17,
                                ),
                                label: const Text('Next'),
                              ),
                            const Spacer(),
                            Text(
                              '-${formatDuration(remaining)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: HomeflixColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
