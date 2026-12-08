import 'package:comicnotes/features/library/series_edition_filter.dart';
import 'package:comicnotes/features/reader/reader_volume_sequence.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('regular reading never steps through artbooks or reference books', () {
    final first = _entry('one', number: 1);
    final next = _entry('two', number: 2, order: 4);
    final artbook = _entry(
      'artbook',
      title: '海风原画第 2 册',
      number: 2,
      order: 2,
      type: PublicationType.artbook,
    );
    final reference = _entry(
      'reference',
      order: 3,
      type: PublicationType.fanbook,
    );
    final books = [first, next, artbook, reference];

    final story = ReaderVolumeSequence(books, first);
    expect(story.next!.candidates, [next]);
    expect(story.volumes.expand((volume) => volume.candidates), [first, next]);
    final companion = ReaderVolumeSequence(books, artbook);
    expect(companion.volumes.single.candidates, [artbook]);
    expect(companion.next, isNull);
    expect(companion.previous, isNull);
    expect(readerVolumeTitle(artbook), '海风原画第 2 册');
  });

  test('confirmed volume order ignores display order and identifies gaps', () {
    final first = _entry('one', number: 1);
    final second = _entry('two', number: 2);
    final fourth = _entry('four', number: 4);
    final otherSeries = _entry('unrelated', number: 3, series: _otherSeries);
    final entries = [fourth, second, otherSeries, first];

    final sequence = ReaderVolumeSequence(entries, second);
    expect(sequence.previous!.candidates, [first]);
    expect(sequence.next!.candidates, [fourth]);
    expect(sequence.next!.title, '第 4 卷');
    expect(sequence.next!.gap, (first: 3, last: 3));
    expect(sequence.unordered, isEmpty);

    final last = ReaderVolumeSequence(entries, fourth);
    expect(last.previous!.gap, (first: 3, last: 3));
    expect(last.next, isNull);
  });

  test('keeps all imported versions under one confirmed volume', () {
    final current = _entry('one-tw', number: 1, edition: '臺版');
    final alternateCurrent = _entry('one-jp', number: 1, edition: '日版');
    final japanese = _entry('two-jp', number: 2, edition: '日版');
    final taiwan = _entry('two-tw', number: 2, order: 2, edition: '台版');
    final replica = _entry(
      'two-tw',
      publication: 'volume-two-tw',
      number: 2,
      order: 2,
      edition: '台版',
    );
    final sequence = ReaderVolumeSequence([
      japanese,
      current,
      alternateCurrent,
      replica,
      taiwan,
    ], current);

    expect(sequence.previous, isNull);
    expect(sequence.next!.candidates, unorderedEquals([japanese, taiwan]));
    expect(sequence.next!.preferred(current), taiwan);
    expect(
      sequence.next!.preferred(current, remembered: japanese.document.id),
      japanese,
    );
    expect(
      sequence.next!.preferred(
        current,
        remembered: const DocumentId('removed'),
      ),
      taiwan,
    );
    expect(readerVolumeTitle(taiwan), '第 2 卷 · 台版');
  });

  test(
    'preserves alternate files in one publication without inferring order',
    () {
      final current = _entry('one', order: 10, edition: '台版');
      final a = _entry(
        'special-a',
        publication: 'special',
        order: 20,
        title: '番外篇',
      );
      final b = _entry(
        'special-b',
        publication: 'special',
        order: 20,
        title: '番外篇',
      );
      final sequence = ReaderVolumeSequence([b, current, a], current);

      expect(sequence.next!.title, '番外篇');
      expect(sequence.next!.gap, isNull);
      expect(sequence.next!.candidates, [a, b]);
      expect(sequence.next!.preferred(current), isNull);
    },
  );

  test('conflicting and ambiguous versions require a choice', () {
    final current = _entry('one', number: 1, edition: '台版');
    final japanese = _entry('jp', number: 2, edition: '日版');
    final taiwan = _entry('tw', number: 2, edition: '台版');
    final sameLabel = _entry('tw-other-file', number: 2, edition: '台版');
    final unknown = _entry('unknown', number: 2);

    ReaderVolumeTarget target(List<LibraryEntry> files) =>
        ReaderVolumeSequence([current, ...files], current).next!;

    expect(target([japanese]).preferred(current), isNull);
    expect(target([unknown]).preferred(current), unknown);
    expect(target([japanese, unknown]).preferred(current), isNull);
    expect(target([japanese, unknown, taiwan]).preferred(current), taiwan);
    expect(target([taiwan, sameLabel]).preferred(current), isNull);
    expect(
      target([
        taiwan,
        sameLabel,
      ]).preferred(current, remembered: sameLabel.document.id),
      sameLabel,
    );
  });

  test('automatic local continuation requires a unique exact edition', () {
    final current = _entry('one', number: 1, edition: '台版', local: true);
    final same = _entry('two', number: 2, edition: '臺版', local: true);
    final duplicate = _entry('dup', number: 2, edition: '台版', local: true);
    final foreign = _entry('jp', number: 2, edition: '日版', local: true);
    final remote = _entry('remote', number: 2, edition: '台版');
    final missing = _entry('four', number: 4, edition: '台版', local: true);
    final third = _entry('third', number: 3, edition: '台版', local: true);
    final reorderedForeign = _entry(
      'jp-later',
      number: 2,
      order: 10,
      edition: '日版',
      local: true,
    );

    LibraryEntry? next(List<LibraryEntry> candidates) =>
        ReaderVolumeSequence(candidates, current).automaticLocalNext(current);

    expect(next([same, foreign]), same);
    expect(next([same, duplicate]), isNull);
    expect(next([foreign]), isNull);
    expect(next([remote]), isNull);
    expect(next([missing]), isNull);
    final sequence = ReaderVolumeSequence([third, reorderedForeign], current);
    expect(sequence.next?.gap, isNull);
    expect(sequence.automaticLocalNext(current), isNull);
  });

  test(
    'respects an explicitly cleared edition and normalizes known labels',
    () {
      final cleared = _entry(
        'manual-clear',
        number: 1,
        fileTitle: '漫画（台版）第01卷',
        editionIsManual: true,
      );
      final japanese = _entry('japanese', number: 2, edition: '日版');
      final sequence = ReaderVolumeSequence([japanese, cleared], cleared);
      expect(readerVolumeEdition(cleared), isNull);
      expect(sequence.next!.preferred(cleared), japanese);
      expect(
        readerVolumeEdition(_entry('label', edition: '彩版，臺版 · 彩版')),
        '台版 · 彩版',
      );
    },
  );

  test(
    'an explicit resource edition cannot cross layouts or reuse a remembered other edition',
    () {
      const labels = '集英社 · 日版 · 彩版 · 双页';
      final filter = SeriesEditionFilter.exact(labels.split(' · '));
      final current = _entry('color-1', number: 1, edition: labels);
      final color = _entry('color-2', number: 2, edition: '双页 · 集英社 · 日版 · 彩版');
      final single = _entry('single', number: 2, edition: '集英社 · 日版 · 彩版 · 单页');
      final secondCopy = _entry('another-color', number: 2, edition: labels);
      LibraryEntry? preferred(List<LibraryEntry> next, DocumentId remembered) =>
          ReaderVolumeSequence([current, ...next], current).next!.preferred(
            current,
            selectedEdition: filter,
            remembered: remembered,
          );
      expect(preferred([color, single], single.document.id), color);
      expect(preferred([single], single.document.id), isNull);
      expect(preferred([color, secondCopy], single.document.id), isNull);
      expect(
        preferred([color, secondCopy], secondCopy.document.id),
        secondCopy,
      );
    },
  );

  test('conflicting legacy title numbers do not acquire a position', () {
    final current = _entry('start', number: 1);
    final other = _entry(
      'conflict',
      title: '漫画 第002卷 故事',
      fileTitle: '漫画 第003卷 故事',
    );
    final differentSeries = _entry('different', title: '其他漫画 第002卷 故事');
    for (final item in [other, differentSeries]) {
      final seq = ReaderVolumeSequence([current, item], current);
      expect(seq.next, isNull);
      expect(seq.unordered.single.candidates, [item]);
    }
  });

  test('explicit order overrides numbers and includes positioned specials', () {
    final laterNumber = _entry('two', number: 2, order: 10);
    final special = _entry(
      'special',
      order: 20,
      title: '番外',
      type: PublicationType.special,
    );
    final earlierNumber = _entry('one', number: 1, order: 30);
    final entries = [earlierNumber, laterNumber, special];

    final fromTwo = ReaderVolumeSequence(entries, laterNumber);
    expect(fromTwo.previous, isNull);
    expect(fromTwo.next!.candidates, [special]);
    expect(fromTwo.next!.gap, isNull);
    expect(ReaderVolumeSequence(entries, special).next!.candidates, [
      earlierNumber,
    ]);
  });

  test('unconfirmed and tied slots are offered for manual selection', () {
    final current = _entry('one', number: 1);
    final two = _entry('two', number: 2);
    final tied = _entry('tied', order: 2, title: '顺序相同的番外');
    final filenameOnly = _entry('filename-only', title: '第 3 卷');
    final four = _entry('four', number: 4);
    final entries = [current, two, tied, filenameOnly, four];

    final fromOne = ReaderVolumeSequence(entries, current);
    expect(fromOne.next, isNull);
    expect(fromOne.hasAmbiguousNextOrder, isTrue);
    expect(
      fromOne.unordered.map((target) => target.candidates.single),
      unorderedEquals([two, tied, filenameOnly]),
    );

    final unpositioned = ReaderVolumeSequence(entries, filenameOnly);
    expect(unpositioned.previous, isNull);
    expect(unpositioned.next, isNull);
    expect(unpositioned.hasAmbiguousNextOrder, isTrue);
    expect(
      unpositioned.unordered.map((target) => target.candidates.single),
      unorderedEquals([current, two, tied, four]),
    );
    expect(ReaderVolumeSequence(entries, two).hasAmbiguousNextOrder, isTrue);
  });

  test('formats legacy imported names without assigning a reading order', () {
    const fileTitle = '我內心的糟糕念頭_02';
    final legacy = _entry('legacy', title: fileTitle, fileTitle: fileTitle);
    final manual = _entry('renamed', title: '手动命名', fileTitle: fileTitle);
    final first = _entry('first', number: 1);
    final sequence = ReaderVolumeSequence([first, legacy, manual], legacy);

    expect(readerVolumeTitle(legacy), '第 2 卷');
    expect(readerVolumeTitle(manual), '手动命名');
    expect(legacy.publication.number, isNull);
    expect(sequence.previous, isNull);
    expect(sequence.next, isNull);
    expect(
      sequence.volumes
          .firstWhere((volume) => volume.candidates.contains(legacy))
          .isNumbered,
      isFalse,
    );
  });

  test(
    'does not report a gap when the volume is registered elsewhere in sequence',
    () {
      final current = _entry('five', number: 5);
      final six = _entry('six', number: 6, order: 10);
      final seven = _entry('seven', number: 7);
      final next = ReaderVolumeSequence([current, six, seven], current).next!;
      expect(next.candidates, [seven]);
      expect(next.gap, isNull);
    },
  );
}

final _series = Series(id: const SeriesId('series'), title: '漫画');
final _otherSeries = Series(id: const SeriesId('other-series'), title: '漫画');

LibraryEntry _entry(
  String id, {
  String? publication,
  String? title,
  String? fileTitle,
  int? number,
  int order = 0,
  PublicationType type = PublicationType.volume,
  String? edition,
  bool editionIsManual = false,
  bool local = false,
  Series? series,
}) {
  final work = series ?? _series;
  return LibraryEntry(
    series: work,
    publication: Publication(
      id: PublicationId(publication ?? 'volume-$id'),
      seriesId: work.id,
      title: title ?? id,
      type: type,
      number: number,
      sortOrder: order,
    ),
    document: Document(
      id: DocumentId(id),
      format: DocumentFormat.cbz,
      pageCount: 2,
      title: fileTitle,
    ),
    edition: edition,
    editionIsManual: editionIsManual,
    replica: local
        ? DocumentReplica(
            id: DocumentReplicaId('replica-$id'),
            documentId: DocumentId(id),
            sourceId: const SourceId('local'),
            locator: SourceLocator(id),
          )
        : null,
  );
}
