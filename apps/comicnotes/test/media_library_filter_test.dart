import 'package:comicnotes/features/library/media_library_filter.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

LibraryEntry _entry(
  String id, {
  String? seriesId,
  String? publicationId,
  String? publicationTitle,
  String? edition,
  Uri? seriesCover,
  Uri? publicationCover,
  PublicationType type = PublicationType.volume,
  PublicationStatus status = PublicationStatus.unknown,
  DateTime? releaseDate,
  int pageCount = 40,
  int added = 1,
  int? read,
  bool completed = false,
  bool? readOverride,
}) => LibraryEntry(
  series: Series(
    id: SeriesId(seriesId ?? id),
    title: seriesId ?? id,
    author: '作者 $id',
    coverUri: seriesCover,
    publicationStatus: status,
    createdAt: DateTime.utc(2026, 1, 1),
  ),
  publication: Publication(
    id: PublicationId(publicationId ?? id),
    seriesId: SeriesId(seriesId ?? id),
    title: publicationTitle ?? '$id 卷册',
    type: type,
    releaseDate: releaseDate,
    coverUri: publicationCover,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: pageCount,
    createdAt: DateTime.utc(2026, 1, added),
  ),
  edition: edition,
  editionIsManual: edition != null,
  readOverride: readOverride,
  progress: read == null
      ? null
      : DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: completed ? 39 : 8,
          completed: completed,
          updatedAt: DateTime.utc(2026, 2, read),
        ),
);

List<String> _ids(List<MediaLibraryItem> values) => [
  for (final item in values) item.summary.series.id.value,
];

void main() {
  test(
    'Japanese Wikipedia IDs do not read Bangumi ratings or personal tags',
    () {
      final index = MediaLibraryIndex(
        summarizeSeries([_entry('wiki')]),
        metadataFor: (_) => {
          'provider': 'ja_wikipedia',
          'id': 17,
          'tags': ['冒険'],
        },
        personalRatingFor: (_) => fail('wrong rating provider'),
        personalTagsFor: (_) => fail('wrong tags provider'),
      );
      expect(
        index.select(const MediaLibraryFilter(tag: '冒険')).single.personalRating,
        isNull,
      );
    },
  );

  test('single books select individual editions with shared series facets', () {
    const series = '远行列车';
    final reading = _entry(
      'reading',
      seriesId: series,
      publicationId: 'first-volume',
      publicationTitle: '雪地车站',
      edition: '日版',
      status: PublicationStatus.ongoing,
      read: 2,
    );
    final unreadEdition = _entry(
      'alternate',
      seriesId: series,
      publicationId: 'first-volume',
      publicationTitle: '雪地车站',
      edition: '台版',
      status: PublicationStatus.ongoing,
    );
    final completed = _entry(
      'completed',
      seriesId: series,
      publicationTitle: '海边车站',
      edition: '日版',
      status: PublicationStatus.ongoing,
      readOverride: true,
    );
    final metadataReads = <String>[];
    final index = MediaLibraryIndex(
      summarizeSeries([reading, unreadEdition, completed]),
      singleBooks: true,
      metadataFor: (id) {
        metadataReads.add(id);
        return {
          'releaseDate': '2018-04-03',
          'tags': ['旅行'],
          'aliases': ['慢车札记'],
          'score': 8.5,
        };
      },
    );
    final byDocument = {
      for (final item in index.select(const MediaLibraryFilter()))
        item.readingEntry.document.id: item,
    };
    expect(
      byDocument.keys,
      unorderedEquals([
        reading.document.id,
        unreadEdition.document.id,
        completed.document.id,
      ]),
    );
    final readingItem = byDocument[reading.document.id]!;
    final unreadItem = byDocument[unreadEdition.document.id]!;
    final completedItem = byDocument[completed.document.id]!;
    expect(readingItem.progress, reading.progressFraction);
    expect(readingItem.readAt, reading.progress!.updatedAt);
    expect(unreadItem.progress, 0);
    expect(unreadItem.readAt, isNull);
    expect(completedItem.progress, 1);
    expect(
      index.select(
        const MediaLibraryFilter(category: MediaLibraryCategory.reading),
      ),
      [readingItem],
    );
    expect(
      index.select(
        const MediaLibraryFilter(category: MediaLibraryCategory.unread),
      ),
      [unreadItem],
    );
    expect(
      index.select(
        const MediaLibraryFilter(category: MediaLibraryCategory.completed),
      ),
      [completedItem],
    );
    expect(index.tagCounts['旅行'], 1);
    expect(index.yearCounts[2018], 1);
    final wantedCopies = index.select(
      const MediaLibraryFilter(
        category: MediaLibraryCategory.wanted,
        tag: '旅行',
        year: 2018,
        status: PublicationStatus.ongoing,
        query: '慢车札记',
      ),
      wantToRead: {const SeriesId(series)},
    );
    expect(wantedCopies, unorderedEquals(byDocument.values));
    expect(wantedCopies.map((item) => item.rating()), everyElement(8.5));
    expect(index.select(const MediaLibraryFilter(query: '雪地车站 日版')), [
      readingItem,
    ]);
    expect(metadataReads, [series]);
  });

  test('a scoped album is searchable by album and work titles', () {
    final albumCover = Uri.file('/virtual/album.png');
    final parentCover = Uri.file('/virtual/parent.png');
    final index = MediaLibraryIndex(
      summarizeSeries([
        _entry('middle'),
        _entry(
          'album',
          seriesId: 'z-parent',
          type: PublicationType.artbook,
          seriesCover: parentCover,
          publicationCover: albumCover,
          releaseDate: DateTime.utc(2024, 5, 14),
        ),
        _entry('without-date', type: PublicationType.artbook),
      ]),
      metadataFor: (id) => switch (id) {
        'z-parent' => {'releaseDate': '1998-03-01'},
        'without-date' => {'releaseDate': '2008-06-08'},
        _ => null,
      },
    );
    final album = index
        .select(const MediaLibraryFilter(query: 'album 卷册'))
        .single;
    expect(album.title, 'album 卷册');
    expect(album.artworkUri, albumCover);
    expect(album.publicationDate, DateTime.utc(2024, 5, 14));
    expect(
      index.select(const MediaLibraryFilter(query: 'without-date')).single.year,
      2008,
    );
    expect(index.select(const MediaLibraryFilter(query: 'z-parent')), [album]);
    expect(
      _ids(
        index.select(const MediaLibraryFilter(sort: MediaLibrarySort.title)),
      ),
      ['z-parent', 'middle', 'without-date'],
    );
  });

  test(
    'serialization filters consider comics and omit standalone artbooks',
    () {
      final index = MediaLibraryIndex(
        summarizeSeries([
          _entry('ongoing', status: PublicationStatus.ongoing),
          _entry('unlabelled'),
          _entry(
            'album',
            type: PublicationType.artbook,
            status: PublicationStatus.ongoing,
          ),
          _entry('unlabelled-album', type: PublicationType.artbook),
        ]),
      );
      expect(index.select(const MediaLibraryFilter()), hasLength(4));
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(status: PublicationStatus.ongoing),
          ),
        ),
        ['ongoing'],
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(status: PublicationStatus.unknown),
          ),
        ),
        ['unlabelled'],
      );
    },
  );

  test(
    'personal tags remain searchable while community facets respect visibility',
    () {
      final summaries = summarizeSeries([
        _entry('A'),
        _entry('B'),
        _entry('C'),
      ]);
      final community = ['冒险', '共用', '剧情', '科幻', '历史', '第六题材'];
      final personal = [' 自选 ', '自选', '共用', ' '];
      final data = <String, Map<String, dynamic>>{
        'A': {'id': 1, 'tags': community},
        'B': {
          'id': 2,
          'tags': ['日常'],
        },
        'C': {'id': 3},
      };
      MediaLibraryIndex index(CommunityTagVisibility visibility) =>
          MediaLibraryIndex(
            summaries,
            metadataFor: (id) => data[id],
            personalTagsFor: (id) => switch (id) {
              1 => personal,
              3 => ['个人题材'],
              _ => null,
            },
            communityTagVisibility: visibility,
          );

      final automatic = index(CommunityTagVisibility.automatic);
      expect(automatic.tags, containsAll(['自选', '共用', '日常', '个人题材']));
      expect(automatic.tags, isNot(contains('冒险')));
      expect(_ids(automatic.select(const MediaLibraryFilter(query: '自选'))), [
        'A',
      ]);
      expect(automatic.select(const MediaLibraryFilter(query: '冒险')), isEmpty);

      final hidden = index(CommunityTagVisibility.alwaysHide);
      expect(hidden.tags, containsAll(['自选', '共用', '个人题材']));
      expect(hidden.tags, isNot(contains('日常')));
      expect(_ids(hidden.select(const MediaLibraryFilter(tag: ''))), ['B']);
      expect(_ids(hidden.select(const MediaLibraryFilter(tag: '个人题材'))), ['C']);

      final shown = index(CommunityTagVisibility.alwaysShow);
      expect(shown.tags, containsAll(community));
      expect(shown.tagCounts['共用'], 1);
      expect(_ids(shown.select(const MediaLibraryFilter(tag: '第六题材'))), ['A']);
      expect(_ids(shown.select(const MediaLibraryFilter(query: '冒险 自选'))), [
        'A',
      ]);
      expect(personal, [' 自选 ', '自选', '共用', ' ']);
      expect(data['A']!['tags'], same(community));
    },
  );

  test(
    'mixed series use main reading progress and stand-alone albums can resume',
    () {
      final first = _entry(
        'main-first',
        seriesId: 'mixed',
        read: 2,
        completed: true,
        added: 2,
      );
      final second = _entry(
        'main-second',
        seriesId: 'mixed',
        read: 3,
        completed: true,
        added: 3,
      );
      final cover = _entry(
        'artbook-cover',
        seriesId: 'mixed',
        type: PublicationType.artbook,
      );
      final recent = _entry(
        'latest-album',
        seriesId: 'mixed',
        type: PublicationType.artbook,
        read: 18,
        added: 21,
      );
      final standalone = _entry(
        'stand-alone-album',
        type: PublicationType.artbook,
        read: 5,
      );
      final index = MediaLibraryIndex(
        summarizeSeries([first, second, cover, recent, standalone]),
      );

      final mixed = index
          .select(
            const MediaLibraryFilter(category: MediaLibraryCategory.completed),
          )
          .single;
      expect(mixed.summary.series.id, const SeriesId('mixed'));
      expect(mixed.summary.publicationCount, 4);
      expect(mixed.progress, 1);
      expect(mixed.readingEntry, same(second));
      expect(mixed.readAt, second.progress!.updatedAt);
      expect(mixed.coverEntry, same(cover));
      expect(mixed.addedAt, recent.document.createdAt);
      expect(index.select(const MediaLibraryFilter(query: 'mixed')), [mixed]);

      final solo = index
          .select(
            const MediaLibraryFilter(category: MediaLibraryCategory.reading),
          )
          .single;
      expect(solo.readingEntry, same(standalone));
      expect(solo.readAt, standalone.progress!.updatedAt);
      expect(solo.progress, standalone.progressFraction);
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(sort: MediaLibrarySort.recentRead),
          ),
        ),
        ['stand-alone-album', 'mixed'],
      );
    },
  );

  test(
    'local facets intersect, unknown publication years never use import dates',
    () {
      final data = <String, Map<String, dynamic>>{
        'A': {
          'tags': ['冒险', '冒险', '  日常  '],
          'releaseDate': '2018-04-03',
          'aliases': ['海边列车'],
          'score': 8.5,
        },
        'B': {
          'tags': ['冒险'],
          'releaseDate': '2024-02-30',
        },
        'C': {'releaseDate': '', 'tags': <String>[]},
      };
      var metadataReads = 0;
      final index = MediaLibraryIndex(
        summarizeSeries([
          _entry('A', status: PublicationStatus.ongoing, read: 2),
          _entry('B', status: PublicationStatus.completed),
          _entry('C', releaseDate: DateTime.utc(2012, 5, 1)),
        ]),
        metadataFor: (id) {
          metadataReads++;
          return data[id];
        },
      );
      expect(metadataReads, 3);
      expect(index.tagCounts['冒险'], 2);
      expect(index.tags, ['冒险', '日常']);
      expect(index.years, [2018, 2012]);
      expect(index.unlabelledYears, 1);
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(
              category: MediaLibraryCategory.reading,
              tag: '冒险',
              status: PublicationStatus.ongoing,
              year: 2018,
              query: '海边 作者',
            ),
          ),
        ),
        ['A'],
      );
      expect(_ids(index.select(const MediaLibraryFilter(year: 0))), ['B']);
      expect(_ids(index.select(const MediaLibraryFilter(year: 2026))), isEmpty);
      expect(_ids(index.select(const MediaLibraryFilter(tag: ''))), ['C']);
      expect(metadataReads, 3);
      expect(data['A']!['tags'], ['冒险', '冒险', '  日常  ']);
    },
  );

  test(
    'reading categories use preferred publications and preserve the exact last-read version',
    () {
      final old = _entry(
        'old',
        seriesId: 'A',
        publicationId: 'one',
        read: 1,
        completed: true,
      );
      final latest = _entry(
        'latest',
        seriesId: 'A',
        publicationId: 'one',
        read: 4,
        readOverride: false,
      );
      final index = MediaLibraryIndex(
        summarizeSeries([
          old,
          latest,
          _entry('mixed-done', seriesId: 'B', completed: true, read: 2),
          _entry('mixed-unread', seriesId: 'B'),
          _entry('finished', seriesId: 'C', completed: true, read: 3),
        ]),
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(category: MediaLibraryCategory.unread),
          ),
        ),
        ['A'],
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(category: MediaLibraryCategory.reading),
          ),
        ),
        ['B'],
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(category: MediaLibraryCategory.completed),
          ),
        ),
        ['C'],
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(category: MediaLibraryCategory.wanted),
            wantToRead: {const SeriesId('B')},
          ),
        ),
        ['B'],
      );
      expect(
        index
            .select(
              const MediaLibraryFilter(category: MediaLibraryCategory.unread),
            )
            .single
            .readingEntry,
        same(latest),
      );
      expect(
        index
            .select(
              const MediaLibraryFilter(category: MediaLibraryCategory.unread),
            )
            .single
            .progress,
        0,
      );
    },
  );

  test(
    'manual read marks count once per unread publication without changing reading identity',
    () {
      final first = _entry('first', seriesId: 'A', publicationId: 'A-one');
      final manuallyRead = _entry(
        'marked-copy',
        seriesId: 'A',
        publicationId: 'A-one',
        readOverride: true,
      );
      final summaries = summarizeSeries([
        first,
        manuallyRead,
        _entry('B-first', seriesId: 'B', publicationId: 'B-one'),
        _entry(
          'B-marked-copy',
          seriesId: 'B',
          publicationId: 'B-one',
          readOverride: true,
        ),
        _entry('B-second', seriesId: 'B', publicationId: 'B-two'),
      ]);
      final index = MediaLibraryIndex(summaries);
      final completed = index
          .select(
            const MediaLibraryFilter(category: MediaLibraryCategory.completed),
          )
          .single;
      expect(completed.summary.series.id, const SeriesId('A'));
      expect(completed.progress, 1);
      expect(completed.readingEntry, same(first));
      expect(summaries.first.publications.single, same(first));
      expect(first.readOverride, isNull);
      expect(manuallyRead.progress, isNull);
      final reading = index
          .select(
            const MediaLibraryFilter(category: MediaLibraryCategory.reading),
          )
          .single;
      expect(reading.summary.series.id, const SeriesId('B'));
      expect(reading.progress, .5);
      expect(
        index.select(
          const MediaLibraryFilter(category: MediaLibraryCategory.unread),
        ),
        isEmpty,
      );
    },
  );

  test(
    'unknown page counts keep started progress unknown but retain explicit read states',
    () {
      final unknown = _entry('A', pageCount: 0, read: 2);
      final index = MediaLibraryIndex(
        summarizeSeries([
          unknown,
          _entry('B', pageCount: 0, readOverride: true),
          _entry('C', pageCount: 0, read: 3, readOverride: false),
          _entry('known', seriesId: 'D', read: 1, completed: true),
          _entry('unknown', seriesId: 'D', pageCount: 0, read: 4),
          _entry('E', pageCount: 0),
        ]),
      );
      final items = {
        for (final item in index.select(const MediaLibraryFilter()))
          item.summary.series.id.value: item,
      };
      expect(items['A']!.progress, isNull);
      expect(items['A']!.readingEntry, same(unknown));
      expect(items['A']!.started, isTrue);
      expect(items['A']!.completed, isFalse);
      expect(items['B']!.progress, 1);
      expect(items['B']!.completed, isTrue);
      expect(items['C']!.progress, 0);
      expect(items['C']!.started, isFalse);
      expect(items['D']!.progress, isNull);
      expect(items['D']!.started, isTrue);
      expect(items['E']!.progress, 0);
      expect(items['E']!.started, isFalse);
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(category: MediaLibraryCategory.reading),
          ),
        ),
        ['A', 'D'],
      );
    },
  );

  test(
    'rating and date sorting keep missing values last with stable identities',
    () {
      final data = <String, Map<String, dynamic>>{
        'A': {'id': 1, 'score': 8.5, 'releaseDate': '2004'},
        'B': {'id': 2, 'score': 9.0, 'releaseDate': '2019-05-01'},
        'C': {'id': 3, 'score': double.nan},
        'D': {'score': 11, 'releaseDate': 'not a date'},
      };
      final index = MediaLibraryIndex(
        summarizeSeries([
          for (final id in ['D', 'C', 'B', 'A']) _entry(id),
        ]),
        metadataFor: (id) => data[id],
        personalRatingFor: (id) => id == 1 ? 10 : null,
      );
      expect(
        _ids(
          index.select(const MediaLibraryFilter(sort: MediaLibrarySort.rating)),
        ),
        ['B', 'A', 'C', 'D'],
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(sort: MediaLibrarySort.rating),
            preferPersonalRating: true,
          ),
        ),
        ['A', 'B', 'C', 'D'],
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(sort: MediaLibrarySort.publicationDate),
          ),
        ),
        ['B', 'A', 'C', 'D'],
      );
      expect(
        _ids(
          index.select(
            const MediaLibraryFilter(sort: MediaLibrarySort.recentAdded),
          ),
        ),
        ['A', 'B', 'C', 'D'],
      );
      expect(
        index
            .select(
              const MediaLibraryFilter(sort: MediaLibrarySort.rating),
              preferPersonalRating: true,
            )
            .first
            .usesPersonalRating(true),
        isTrue,
      );
    },
  );

  test(
    'Chinese year and month dates stay filterable while invalid dates remain unknown',
    () {
      final dates = {
        'year': '2004年',
        'month': '2004年5月',
        'spaced': '2004 年 12 月（首版）',
        'valid-day': '2024年2月29日',
        'invalid-day': '2024年2月30日',
        'invalid-month': '2004年13月',
      };
      final index = MediaLibraryIndex(
        summarizeSeries([for (final id in dates.keys) _entry(id)]),
        metadataFor: (id) => {'releaseDate': dates[id]},
      );
      final items = {
        for (final item in index.select(const MediaLibraryFilter()))
          item.summary.series.id.value: item,
      };
      expect(items['year']!.publicationDate, DateTime.utc(2004));
      expect(items['month']!.publicationDate, DateTime.utc(2004, 5));
      expect(items['spaced']!.publicationDate, DateTime.utc(2004, 12));
      expect(items['valid-day']!.publicationDate, DateTime.utc(2024, 2, 29));
      expect(items['invalid-day']!.publicationDate, isNull);
      expect(items['invalid-month']!.publicationDate, isNull);
      expect(index.yearCounts, {2004: 3, 2024: 1});
      expect(index.unlabelledYears, 2);
    },
  );

  test(
    'publication date fallback is the earliest real publication, not a retained file date',
    () {
      final index = MediaLibraryIndex(
        summarizeSeries([
          _entry(
            'recent-edition',
            seriesId: 'A',
            releaseDate: DateTime.utc(2020, 1, 1),
          ),
          _entry(
            'original-edition',
            seriesId: 'A',
            releaseDate: DateTime.utc(1998, 10, 1),
          ),
          _entry('unknown', seriesId: 'B', added: 3),
        ]),
        metadataFor: (_) => {'releaseDate': '2025-13-04'},
      );
      expect(_ids(index.select(const MediaLibraryFilter(year: 1998))), ['A']);
      expect(_ids(index.select(const MediaLibraryFilter(year: 0))), ['B']);
      expect(index.years, [1998]);
    },
  );
}
