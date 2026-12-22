import 'models.dart';

/// Pure helpers that turn the flat library list into what the TV and phone
/// screens show. Kept free of widgets so both UIs share one set of rules.

String? _seriesKey(MediaItem i) {
  if (i.kind != ItemKind.episode) return null;
  final title = i.seriesTitle?.trim().toLowerCase() ?? '';
  return title.isEmpty ? null : title;
}

int _byEpisode(MediaItem a, MediaItem b) {
  final s = (a.season ?? 0).compareTo(b.season ?? 0);
  return s != 0 ? s : (a.episode ?? 0).compareTo(b.episode ?? 0);
}

/// All episodes of [item]'s series in viewing order (empty for movies).
List<MediaItem> episodesOf(MediaItem item, List<MediaItem> all) {
  final key = _seriesKey(item);
  if (key == null) return const [];
  return all.where((i) => _seriesKey(i) == key).toList()..sort(_byEpisode);
}

/// Collapses episodes so each series is one card, keeping library order.
/// Started movies come from [continueItems] so they carry their progress.
///
/// The card stands for the episode to watch next: the one in progress (from
/// [continueItems], most recent first), otherwise the first episode.
List<MediaItem> collapseSeries(
  List<MediaItem> items, {
  List<MediaItem> continueItems = const [],
}) {
  final started = {for (final i in continueItems) i.id: i};
  final inProgress = <String, MediaItem>{};
  for (final i in continueItems) {
    final key = _seriesKey(i);
    if (key != null) inProgress.putIfAbsent(key, () => i);
  }
  final seen = <String>{};
  final out = <MediaItem>[];
  for (final i in items) {
    final key = _seriesKey(i);
    if (key == null) {
      out.add(started[i.id] ?? i);
    } else if (seen.add(key)) {
      out.add(inProgress[key] ?? episodesOf(i, items).first);
    }
  }
  return out;
}

/// Genre -> items, in first-seen order.
Map<String, List<MediaItem>> groupByGenre(List<MediaItem> items) {
  final map = <String, List<MediaItem>>{};
  for (final item in items) {
    for (final genre in item.genres.toSet()) {
      map.putIfAbsent(genre, () => []).add(item);
    }
  }
  return map;
}

/// Watched share in 0..1, or null when there is nothing to show.
double? watchedRatio(MediaItem item) {
  final total = item.durationS ?? 0;
  if (item.positionS <= 0 || total <= 0) return null;
  return (item.positionS / total).clamp(0.0, 1.0);
}

/// "2h 49m" / "24m", or null when the runtime is unknown.
String? runtimeLabel(MediaItem item) => _minutes(item.durationS);

/// "38m left", or null when the item is not in progress.
String? timeLeftLabel(MediaItem item) {
  if (watchedRatio(item) == null) return null;
  final left = _minutes(item.durationS! - item.positionS);
  return left == null ? null : '$left left';
}

String? _minutes(int? seconds) {
  if (seconds == null || seconds <= 0) return null;
  final m = (seconds / 60).ceil();
  if (m < 60) return '${m}m';
  return m % 60 == 0 ? '${m ~/ 60}h' : '${m ~/ 60}h ${m % 60}m';
}

/// Card subtitle for a collapsed series, e.g. "8 episodes"; null for movies.
String? episodeCountLabel(MediaItem item, List<MediaItem> all) {
  final n = episodesOf(item, all).length;
  if (n == 0) return null;
  return n == 1 ? '1 episode' : '$n episodes';
}
