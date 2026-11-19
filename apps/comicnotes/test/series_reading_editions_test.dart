import 'package:comicnotes/features/library/series_reading_editions.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an explicit reading edition wins over the Taiwan default', () {
    final editions = seriesReadingEditions([
      _entry('taiwan', edition: '台版'),
      _entry('japanese', edition: '日版'),
      _entry('unlabelled'),
    ]);
    final japanese = _containing(editions, 'japanese');
    final unlabelled = _containing(editions, 'unlabelled');
    expect(selectSeriesReadingEdition(editions)?.isTaiwan, isTrue);
    expect(
      selectSeriesReadingEdition(editions, preferredKey: japanese.key),
      same(japanese),
    );
    expect(
      selectSeriesReadingEdition(editions, preferredKey: unlabelled.key),
      same(unlabelled),
    );
  });

  test(
    'Taiwan defaults ahead of another edition history without changing that progress',
    () {
      final japanese = _entry(
        'japanese',
        edition: '日版',
        pageIndex: 12,
        readAt: 5,
      );
      final taiwan = _entry('taiwan', edition: '台版');
      final editions = seriesReadingEditions([japanese, taiwan]);
      final initial = selectSeriesReadingEdition(editions)!;
      expect(initial.documents.map((entry) => entry.document.id.value), [
        'taiwan',
      ]);
      expect(initial.summary.lastRead, isNull);
      final resumed = selectSeriesReadingEdition(
        editions,
        preferredKey: _containing(editions, 'japanese').key,
      )!;
      expect(resumed.summary.lastRead, same(japanese));
      expect(resumed.summary.lastRead!.progress!.pageIndex, 12);
      expect(japanese.progress!.updatedAt, DateTime.utc(2026, 11, 19, 0, 5));
      expect(taiwan.progress, isNull);
    },
  );

  test('explicit Taiwan aliases share one group and one default', () {
    final entries = [
      _entry('tw', edition: '台版'),
      _entry('traditional', edition: '臺版'),
      _entry('long', edition: '台湾版'),
      _entry('long-traditional', edition: '臺灣版'),
    ];
    final editions = seriesReadingEditions(entries);
    expect(editions, hasLength(1));
    expect(editions.single.isTaiwan, isTrue);
    expect(
      editions.single.documents.map((entry) => entry.document.id.value).toSet(),
      entries.map((entry) => entry.document.id.value).toSet(),
    );
  });

  test(
    'filenames titles language and publisher do not invent a Taiwan market',
    () {
      final editions = seriesReadingEditions([
        _entry('filename', originalFilename: '作品 [台版] 第01卷.cbz'),
        _entry('title', title: '作品 台版第2卷', originalFilename: 'original.cbz'),
        _entry('traditional-language', edition: '繁體版'),
        _entry('publisher', publisher: '東立出版社'),
        _entry('custom-tag', edition: '非台版参考'),
        _entry('japanese', edition: '日版'),
      ]);
      expect(editions.any((edition) => edition.isTaiwan), isFalse);
      final unlabelled = _containing(editions, 'filename');
      expect(
        unlabelled.documents.map((entry) => entry.document.id.value).toSet(),
        {'filename', 'title'},
      );
      expect(selectSeriesReadingEdition(editions), isNot(same(unlabelled)));
    },
  );

  test('manual clearing suppresses old metadata and filename hints', () {
    final editions = seriesReadingEditions([
      _entry(
        'cleared',
        manual: true,
        publisher: '東立',
        originalFilename: '作品 [台版][東立][彩版].cbz',
        title: '台版',
      ),
      _entry('unknown'),
      _entry('japanese', edition: '日版'),
    ]);
    final cleared = _containing(editions, 'cleared');
    expect(cleared.isTaiwan, isFalse);
    expect(cleared.documents.map((entry) => entry.document.id.value).toSet(), {
      'cleared',
      'unknown',
    });
    expect(
      selectSeriesReadingEdition(editions)?.documents.single.document.id.value,
      'japanese',
    );
  });

  test('contradictory explicit markets do not become the Taiwan default', () {
    final editions = seriesReadingEditions([
      _entry('mixed', edition: '台版 · 日版'),
      _entry('taiwan', edition: '台版'),
    ]);
    expect(_containing(editions, 'mixed').isTaiwan, isFalse);
    expect(
      selectSeriesReadingEdition(editions)?.documents.single.document.id.value,
      'taiwan',
    );
  });

  test(
    'publisher editions ignore file quality but retain market and special edition distinctions',
    () {
      final editions = seriesReadingEditions([
        _entry('scan', number: 1, edition: '台版 · 东立 · 扫描版 · 4K'),
        _entry('digital', number: 2, edition: '台版 · 电子版', publisher: '東立出版社'),
        _entry('collector', number: 2, edition: '台版 · 东立 · 珍藏版'),
        _entry('japanese', number: 1, edition: '日版 · 东立'),
        _entry('other-publisher', number: 1, edition: '台版 · 尖端'),
      ]);
      expect(editions, hasLength(4));
      final ordinary = _containing(editions, 'scan');
      expect(
        ordinary.documents.map((entry) => entry.document.id.value).toSet(),
        {'scan', 'digital'},
      );
      expect(ordinary.isTaiwan, isTrue);
      expect(_containing(editions, 'collector').key, isNot(ordinary.key));
      expect(_containing(editions, 'japanese').key, isNot(ordinary.key));
      expect(_containing(editions, 'other-publisher').key, isNot(ordinary.key));
      expect(_containing(editions, 'japanese').isTaiwan, isFalse);
    },
  );

  test(
    'fan groups remain separate even when both lack an official publisher',
    () {
      final editions = seriesReadingEditions([
        _entry('fan-a', edition: '民间 · 译者：样本汉化组甲'),
        _entry('fan-b', edition: '民间 · 译者：样本汉化组乙'),
      ]);
      expect(editions, hasLength(2));
      expect(
        _containing(editions, 'fan-a').key,
        isNot(_containing(editions, 'fan-b').key),
      );
      expect(editions.any((edition) => edition.isTaiwan), isFalse);
    },
  );

  test(
    'without Taiwan a stable known group wins before unknown regardless of input order or progress',
    () {
      final entries = [
        _entry('unknown', pageIndex: 19, readAt: 20),
        _entry('japanese', edition: '日版', pageIndex: 4, readAt: 15),
        _entry('hong-kong', edition: '港版'),
      ];
      final forward = seriesReadingEditions(entries),
          reverse = seriesReadingEditions(entries.reversed);
      expect(
        forward.map((edition) => edition.key),
        reverse.map((edition) => edition.key),
      );
      expect(
        selectSeriesReadingEdition(forward)?.key,
        selectSeriesReadingEdition(reverse)?.key,
      );
      expect(
        selectSeriesReadingEdition(forward)?.documents.single.document.id.value,
        isNot('unknown'),
      );
    },
  );

  test(
    'a removed explicit group falls back and works again if that same group returns',
    () {
      final taiwan = _entry('taiwan', edition: '台版');
      final japanese = _entry(
        'japanese',
        edition: '日版',
        pageIndex: 7,
        readAt: 2,
      );
      final initial = seriesReadingEditions([taiwan, japanese]);
      final preferred = _containing(initial, 'japanese').key;
      final removed = seriesReadingEditions([taiwan]);
      expect(
        selectSeriesReadingEdition(removed, preferredKey: preferred)?.isTaiwan,
        isTrue,
      );
      final restored = selectSeriesReadingEdition(
        seriesReadingEditions([japanese, taiwan]),
        preferredKey: preferred,
      )!;
      expect(restored.documents.single, same(japanese));
      expect(restored.summary.lastRead!.progress!.pageIndex, 7);
    },
  );

  test('missing volumes and specials stay scoped to the selected edition', () {
    final editions = seriesReadingEditions([
      _entry('taiwan-one', number: 1, edition: '台版'),
      _entry('taiwan-three', number: 3, edition: '台版'),
      _entry(
        'taiwan-special',
        number: null,
        type: PublicationType.special,
        edition: '台版',
      ),
      _entry(
        'japanese-two',
        number: 2,
        edition: '日版',
        completed: true,
        pageIndex: 19,
        readAt: 4,
      ),
    ]);
    final selected = selectSeriesReadingEdition(editions)!;
    expect(selected.documents.map((entry) => entry.document.id.value).toSet(), {
      'taiwan-one',
      'taiwan-three',
      'taiwan-special',
    });
    expect(selected.summary.lastRead, isNull);
    expect(selected.summary.documents.any((entry) => entry.isRead), isFalse);
    expect(
      selected.summary.documents
          .map((entry) => entry.publication.number)
          .toSet(),
      {1, 3, null},
    );
    expect(editions.expand((edition) => edition.documents), hasLength(4));
  });

  test(
    'same publication across editions keeps exact document progress and read state',
    () {
      final taiwan = _entry(
        'taiwan',
        edition: '台版',
        publicationId: 'shared-volume',
        readOverride: false,
      );
      final japanese = _entry(
        'japanese',
        edition: '日版',
        publicationId: 'shared-volume',
        pageIndex: 19,
        readAt: 3,
        completed: true,
      );
      final editions = seriesReadingEditions([japanese, taiwan]);
      final selected = selectSeriesReadingEdition(editions)!;
      expect(selected.summary.publications.single, same(taiwan));
      expect(selected.summary.publications.single.isRead, isFalse);
      expect(selected.summary.lastRead, isNull);
      final other = _containing(editions, 'japanese').summary;
      expect(other.publications.single, same(japanese));
      expect(other.publications.single.isRead, isTrue);
      expect(other.lastRead!.progress!.pageIndex, 19);
    },
  );

  test(
    'duplicate document references do not duplicate an edition and empty series has no default',
    () {
      final entry = _entry('taiwan', edition: '台版');
      expect(seriesReadingEditions([entry, entry]).single.documents, [entry]);
      expect(seriesReadingEditions(const []), isEmpty);
      expect(selectSeriesReadingEdition(const []), isNull);
      expect(
        selectSeriesReadingEdition(const [], preferredKey: 'removed'),
        isNull,
      );
    },
  );
}

SeriesReadingEdition _containing(
  List<SeriesReadingEdition> editions,
  String id,
) => editions.singleWhere(
  (edition) => edition.documents.any((entry) => entry.document.id.value == id),
);

LibraryEntry _entry(
  String id, {
  String? edition,
  String? publisher,
  bool manual = false,
  String? originalFilename,
  String? title,
  String? publicationId,
  int? number = 1,
  PublicationType type = PublicationType.volume,
  int? pageIndex,
  int readAt = 0,
  bool completed = false,
  bool? readOverride,
}) => LibraryEntry(
  series: Series(id: const SeriesId('reading-series'), title: '阅读首页版本'),
  publication: Publication(
    id: PublicationId(publicationId ?? 'publication-$id'),
    seriesId: const SeriesId('reading-series'),
    title: number == null ? '番外篇' : '第 $number 卷',
    number: number,
    type: type,
  ),
  document: Document(
    id: DocumentId(id),
    title: title,
    originalFilename: originalFilename,
    format: DocumentFormat.cbz,
    pageCount: 20,
    createdAt: DateTime.utc(2026, 11, 1),
  ),
  edition: edition,
  editionPublisher: publisher,
  editionIsManual: manual,
  progress: pageIndex == null
      ? null
      : DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: pageIndex,
          updatedAt: DateTime.utc(2026, 11, 19, 0, readAt),
          completed: completed,
        ),
  readOverride: readOverride,
);
