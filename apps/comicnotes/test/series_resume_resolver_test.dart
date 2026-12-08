import 'package:comicnotes/features/library/series_resume_resolver.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('completed volume continues at the next unread volume', () {
    final first = _volume(1, completed: true);
    final second = _volume(2);
    final result = _resolve([second, first])!;
    expect(result.state, SeriesResumeState.nextVolume);
    expect(result.entry, same(second));
    expect(result.previous, same(first));
    expect(result.updatedAt, first.progress!.updatedAt);
    expect(result.startsAtBeginning, isTrue);
    expect(result.gap, isNull);
  });

  test(
    'continues in the latest edition without crossing to another edition',
    () {
      final first = _volume(1, completed: true, day: 8, edition: '台版');
      final japanese = _volume(2, day: 4, edition: '日版');
      final taiwanese = _volume(2, edition: '臺版');
      expect(_resolve([first, japanese, taiwanese])!.entry, same(taiwanese));
      expect(_resolve([first, japanese])!.canContinue, isFalse);
      expect(_resolve([japanese])!.state, SeriesResumeState.inProgress);
    },
  );

  test('reports a missing volume before the next available unread volume', () {
    final first = _volume(1, completed: true);
    final fourth = _volume(4);
    final result = _resolve([first, fourth])!;
    expect(result.entry, same(fourth));
    expect(result.gap, (first: 2, last: 3));
    expect(result.nextVolumeLabel, '下一卷 · 第 4 卷 · 缺第 2–3 卷');
  });

  test('all volumes read leaves only the reread action', () {
    final result = _resolve([
      _volume(1, completed: true, day: 2),
      _volume(2, completed: true, day: 7),
    ])!;
    expect(result.state, SeriesResumeState.finished);
    expect(result.canContinue, isFalse);
    expect(result.actionLabel, '重新阅读');
    expect(result.nextVolumeLabel, isNull);
  });

  test(
    'same edition keeps the newest unfinished position ahead of advancing',
    () {
      final first = _volume(1, day: 3);
      final second = _volume(2, day: 6);
      final third = _volume(3, completed: true, day: 9);
      final result = _resolve([first, third, second, _volume(4)])!;
      expect(result.state, SeriesResumeState.inProgress);
      expect(result.entry, same(second));
      expect(result.previous, same(third));
    },
  );
}

SeriesResume? _resolve(List<LibraryEntry> volumes) =>
    resolveSeriesResume(summarizeSeries(volumes).single);

LibraryEntry _volume(
  int number, {
  bool completed = false,
  int? day,
  String? edition,
}) {
  final series = Series(id: const SeriesId('title'), title: 'Title');
  final id = DocumentId('$number-$edition');
  return LibraryEntry(
    series: series,
    publication: Publication(
      id: PublicationId('pub-$number-$edition'),
      seriesId: series.id,
      title: '第 $number 卷',
      number: number,
    ),
    document: Document(id: id, pageCount: 20, format: DocumentFormat.cbz),
    edition: edition,
    progress: completed || day != null
        ? DocumentProgress(
            documentId: id,
            pageIndex: completed ? 19 : 5,
            completed: completed,
            updatedAt: DateTime.utc(2026, 12, day ?? 1),
          )
        : null,
  );
}
