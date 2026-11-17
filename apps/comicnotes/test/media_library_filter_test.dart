import 'package:comicnotes/features/library/media_library_filter.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

LibraryEntry _entry(
  String id, {
  String? seriesId,
  String? publicationId,
  PublicationStatus status = PublicationStatus.unknown,
  DateTime? releaseDate,
  int added = 1,
  int? read,
  bool completed = false,
  bool? readOverride,
}) => LibraryEntry(
  series: Series(
    id: SeriesId(seriesId ?? id),
    title: seriesId ?? id,
    author: '作者 $id',
    publicationStatus: status,
    createdAt: DateTime.utc(2026, 1, 1),
  ),
  publication: Publication(
    id: PublicationId(publicationId ?? id),
    seriesId: SeriesId(seriesId ?? id),
    title: '$id 卷册',
    releaseDate: releaseDate,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 40,
    createdAt: DateTime.utc(2026, 1, added),
  ),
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
