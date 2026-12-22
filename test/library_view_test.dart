import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/library_view.dart';
import 'package:homeflix/core/models.dart';

MediaItem _ep(String id, int season, int episode,
        {String series = 'Cosmos', int positionS = 0}) =>
    MediaItem(
      id: id,
      kind: ItemKind.episode,
      title: id,
      seriesTitle: series,
      season: season,
      episode: episode,
      positionS: positionS,
      durationS: 3600,
      genres: const ['Docs', 'Docs'],
      status: ItemStatus.ready,
      createdAt: '',
    );

const _movie = MediaItem(
  id: 'm',
  kind: ItemKind.movie,
  title: 'Movie',
  durationS: 10140,
  status: ItemStatus.ready,
  createdAt: '',
);

void main() {
  final library = [_ep('b', 1, 2), _movie, _ep('c', 2, 1), _ep('a', 1, 1)];

  test('collapses a series to one card at its first position', () {
    expect(collapseSeries(library).map((i) => i.id), ['a', 'm']);
  });

  test('the card stands for the episode in progress', () {
    final watching = _ep('b', 1, 2, positionS: 60);
    final out = collapseSeries(library, continueItems: [watching]);
    expect(out.first, same(watching));
  });

  test('a started movie keeps its progress in library rows', () {
    final started = MediaItem.fromJson({
      'id': 'm',
      'kind': 'movie',
      'title': 'Movie',
      'status': 'ready',
      'created_at': '',
      'position_s': 60,
    });
    final out = collapseSeries(library, continueItems: [started]);
    expect(out.last, same(started));
  });

  test('episodes without a series title are never merged', () {
    final loose = [_ep('x', 1, 1, series: ''), _ep('y', 1, 2, series: ' ')];
    expect(collapseSeries(loose).length, 2);
    expect(episodesOf(loose.first, loose), isEmpty);
  });

  test('episodesOf sorts by season then episode; movies have none', () {
    expect(episodesOf(library.first, library).map((i) => i.id), ['a', 'b', 'c']);
    expect(episodesOf(_movie, library), isEmpty);
    expect(episodeCountLabel(library.first, library), '3 episodes');
    expect(episodeCountLabel(_movie, library), isNull);
  });

  test('labels and genres', () {
    expect(runtimeLabel(_movie), '2h 49m');
    expect(timeLeftLabel(_movie), isNull);
    expect(timeLeftLabel(_ep('p', 1, 1, positionS: 1320)), '38m left');
    expect(watchedRatio(_ep('p', 1, 1, positionS: 1800)), 0.5);
    expect(groupByGenre([_ep('p', 1, 1)])['Docs']!.length, 1);
  });
}
