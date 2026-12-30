import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../discovery/metadata_identity.dart';
import '../settings/app_preferences.dart' show CommunityTagVisibility;
import 'edition_tags.dart' show editionLabelsForEntry;
import 'publication_section.dart';
import 'publication_status.dart';
import 'series_cover.dart';
import 'series_resume_resolver.dart';
import 'volume_display_name.dart';

enum MediaLibraryCategory {
  all('全部'),
  reading('正在读'),
  unread('未读'),
  completed('已读'),
  wanted('欲读');

  const MediaLibraryCategory(this._label);
  final String _label;
  String get label => tr(_label);
}

enum MediaLibrarySort {
  recentAdded('最近加入'),
  recentRead('最近阅读'),
  publicationDate('出版时间'),
  rating('评分'),
  title('名称');

  const MediaLibrarySort(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Null means all values; an empty tag or year 0 means explicitly unlabelled.
class MediaLibraryFilter {
  const MediaLibraryFilter({
    this.category = MediaLibraryCategory.all,
    this.sort = MediaLibrarySort.recentAdded,
    this.query = '',
    this.tag,
    this.status,
    this.year,
  });

  final MediaLibraryCategory category;
  final MediaLibrarySort sort;
  final String query;
  final String? tag;
  final PublicationStatus? status;
  final int? year;

  int get conditionCount =>
      (category == MediaLibraryCategory.all ? 0 : 1) +
      (query.trim().isEmpty ? 0 : 1) +
      (tag == null ? 0 : 1) +
      (status == null ? 0 : 1) +
      (year == null ? 0 : 1);

  MediaLibraryFilter copyWith({
    MediaLibraryCategory? category,
    MediaLibrarySort? sort,
    String? query,
    String? tag,
    bool clearTag = false,
    PublicationStatus? status,
    bool clearStatus = false,
    int? year,
    bool clearYear = false,
  }) => MediaLibraryFilter(
    category: category ?? this.category,
    sort: sort ?? this.sort,
    query: query ?? this.query,
    tag: clearTag ? null : tag ?? this.tag,
    status: clearStatus ? null : status ?? this.status,
    year: clearYear ? null : year ?? this.year,
  );
}

class MediaLibraryItem {
  MediaLibraryItem._(
    this.summary,
    this.tags,
    this.publicationDate,
    this.communityRating,
    this.personalRating,
    this.searchText, {
    this.book,
    String? bookEditionLabel,
    SeriesSummary? selectedReadingScope,
  }) : _bookEditionLabel = bookEditionLabel {
    if (book case final entry?) {
      addedAt = entry.document.createdAt;
      completed = entry.isRead;
      started = completed || entry.isReading;
      progress = completed
          ? 1
          : !started
          ? 0
          : entry.document.pageCount <= 0
          ? null
          : entry.progressFraction;
      return;
    }
    _reading = selectedReadingScope ?? primarySeriesReadingScope(summary);
    var latestAdded = summary.documents.first.document.createdAt;
    for (final entry in summary.documents) {
      if (entry.document.createdAt.isAfter(latestAdded)) {
        latestAdded = entry.document.createdAt;
      }
    }
    addedAt = latestAdded;

    final progressPublications = <PublicationId>{};
    final manuallyReadPublications = <PublicationId>{};
    for (final entry in _reading.documents) {
      if (entry.progress != null) {
        progressPublications.add(entry.publication.id);
      }
      if (entry.readOverride == true) {
        manuallyReadPublications.add(entry.publication.id);
      }
    }
    final publications = _reading.publications;
    var readCount = 0;
    var hasStarted = false;
    var progressUnits = 0.0;
    var unknownProgress = false;
    for (final entry in publications) {
      // Keep the preferred reading version's explicit unread override. Only
      // publications with no reading record use a manual mark from another file.
      final read =
          entry.isRead ||
          (!progressPublications.contains(entry.publication.id) &&
              manuallyReadPublications.contains(entry.publication.id));
      if (read) {
        readCount++;
        hasStarted = true;
        progressUnits++;
      } else if (entry.isReading) {
        hasStarted = true;
        if (entry.document.pageCount <= 0) {
          unknownProgress = true;
        } else {
          progressUnits += entry.progressFraction;
        }
      }
    }
    completed = publications.isNotEmpty && readCount == publications.length;
    started = hasStarted;
    progress = unknownProgress
        ? null
        : publications.isEmpty
        ? 0
        : progressUnits / publications.length;
  }

  final SeriesSummary summary;
  final LibraryEntry? book;
  final String? _bookEditionLabel;
  late final SeriesSummary _reading;
  final Set<String> tags;
  final DateTime? publicationDate;
  final double? communityRating, personalRating;
  final String searchText;
  late final DateTime addedAt;
  late final bool completed, started;
  late final double? progress;
  late final bool hasPublicationStatus =
      book?.hasPublicationStatus ?? summary.hasPublicationStatus;
  late final String editionLabel =
      _bookEditionLabel ??
      switch (book) {
        final entry? => editionLabelsForEntry(entry).join(' · '),
        null => '',
      };
  late final String title = switch (book) {
    final entry? => singleBookDisplayName(entry),
    null when !hasPublicationStatus && summary.publicationCount == 1 =>
      summary.publications.single.publication.title,
    null => summary.series.title,
  };
  late final String sortTitle = japaneseSearchKey(title);
  late final String _bookSearchText = switch (book) {
    final entry? => japaneseSearchKey(
      [
        title,
        entry.publication.title,
        ?entry.document.title,
        editionLabel,
      ].join('\n'),
    ),
    null => '',
  };

  bool matchesSearchTerm(String term) =>
      searchText.contains(term) || _bookSearchText.contains(term);

  late final LibraryEntry coverEntry = book ?? seriesCoverEntry(summary);
  late final Uri? artworkUri =
      book == null &&
          hasPublicationStatus &&
          summary.series.coverUri?.scheme == 'file'
      ? summary.series.coverUri
      : coverEntry.publication.coverUri;
  late final SeriesResume? resume = book == null
      ? resolveSeriesResume(_reading)
      : null;
  late final LibraryEntry readingEntry =
      book ?? resume?.entry ?? firstSeriesEntry(_reading);
  DateTime? get readAt => (book ?? _reading.lastRead)?.progress?.updatedAt;
  int? get year => publicationDate?.year;

  bool usesPersonalRating(bool preferPersonal) =>
      personalRating != null && (preferPersonal || communityRating == null);

  double? rating({bool preferPersonal = false}) =>
      usesPersonalRating(preferPersonal) ? personalRating : communityRating;
}

/// One immutable local projection per catalog/metadata update. Filter changes
/// reuse it and never fetch metadata, open a document, or request a cover.
class MediaLibraryIndex {
  MediaLibraryIndex(
    Iterable<SeriesSummary> series, {
    bool singleBooks = false,
    SeriesSummary? Function(SeriesSummary)? selectedReadingScope,
    Map<DocumentId, String> bookEditionLabels = const {},
    Map<String, dynamic>? Function(String seriesId)? metadataFor,
    num? Function(int subjectId)? personalRatingFor,
    List<String>? Function(int subjectId)? personalTagsFor,
    CommunityTagVisibility communityTagVisibility =
        CommunityTagVisibility.automatic,
  }) {
    final seen = <SeriesId>{};
    for (final summary in series) {
      if (summary.documents.isEmpty ||
          summary.publications.isEmpty ||
          !seen.add(summary.series.id)) {
        continue;
      }
      final metadata = metadataFor?.call(summary.series.id.value);
      final subjectId = bangumiSubjectId(metadata);
      final tags = <String>{
        if (subjectId != null)
          for (final tag
              in personalTagsFor?.call(subjectId) ?? const <String>[])
            if (tag.trim().isNotEmpty) tag.trim(),
      };
      if (communityTagVisibility.shows(hasPersonalTags: tags.isNotEmpty)) {
        if (metadata?['tags'] case final List values) {
          for (final value in values) {
            if (value is String && value.trim().isNotEmpty) {
              tags.add(value.trim());
            }
          }
        }
      }
      final albumDate = summary.hasPublicationStatus
          ? null
          : seriesPublicationDate(null, summary.publications);
      final date =
          albumDate ??
          seriesPublicationDate(metadata?['releaseDate'], summary.publications);
      final communityRating = _rating(metadata?['score']);
      final personalRating = _rating(
        subjectId != null ? personalRatingFor?.call(subjectId) : null,
      );
      final seriesTags = Set<String>.unmodifiable(tags);
      final searchText = japaneseSearchKey(
        [
          summary.series.title,
          summary.series.originalTitle ?? '',
          summary.series.author ?? '',
          if (!singleBooks)
            for (final entry in summary.publications)
              if (!entry.hasPublicationStatus) entry.publication.title,
          if (metadata?['publisher'] case final String value) value,
          if (metadata?['aliases'] case final List aliases)
            ...aliases.whereType<String>(),
          ...tags,
        ].join('\n'),
      );
      // These filters describe series, so keep their order in both views.
      if (tags.isEmpty) unlabelledTags++;
      for (final tag in tags) {
        tagCounts.update(tag, (count) => count + 1, ifAbsent: () => 1);
      }
      if (date?.year case final year?) {
        yearCounts.update(year, (count) => count + 1, ifAbsent: () => 1);
      } else {
        unlabelledYears++;
      }
      for (final book
          in singleBooks ? summary.documents : const <LibraryEntry?>[null]) {
        _items.add(
          MediaLibraryItem._(
            summary,
            seriesTags,
            date,
            communityRating,
            personalRating,
            searchText,
            book: book,
            selectedReadingScope: singleBooks
                ? null
                : selectedReadingScope?.call(summary),
            bookEditionLabel: bookEditionLabels[book?.document.id],
          ),
        );
      }
    }
    tags = tagCounts.keys.toList()
      ..sort((a, b) {
        final compared = tagCounts[b]!.compareTo(tagCounts[a]!);
        return compared != 0 ? compared : a.compareTo(b);
      });
    years = yearCounts.keys.toList()..sort((a, b) => b.compareTo(a));
  }

  final _items = <MediaLibraryItem>[];
  late final bool hasPublicationStatus = _items.any(
    (item) => item.hasPublicationStatus,
  );
  final tagCounts = <String, int>{};
  final yearCounts = <int, int>{};
  late final List<String> tags;
  late final List<int> years;
  int unlabelledTags = 0, unlabelledYears = 0;
  int get length => _items.length;

  List<MediaLibraryItem> select(
    MediaLibraryFilter filter, {
    Set<SeriesId> wantToRead = const {},
    bool preferPersonalRating = false,
  }) {
    final terms = japaneseSearchKey(filter.query.trim()).split(RegExp(r'\s+'));
    final result = _items.where((item) {
      final category = switch (filter.category) {
        MediaLibraryCategory.all => true,
        MediaLibraryCategory.reading => item.started && !item.completed,
        MediaLibraryCategory.unread => !item.started,
        MediaLibraryCategory.completed => item.completed,
        MediaLibraryCategory.wanted => wantToRead.contains(
          item.summary.series.id,
        ),
      };
      return category &&
          (filter.tag == null ||
              (filter.tag!.isEmpty
                  ? item.tags.isEmpty
                  : item.tags.contains(filter.tag))) &&
          (filter.status == null ||
              (item.hasPublicationStatus &&
                  item.summary.series.publicationStatus == filter.status)) &&
          (filter.year == null || (item.year ?? 0) == filter.year) &&
          terms.every(item.matchesSearchTerm);
    }).toList();
    result.sort((a, b) {
      final compared = switch (filter.sort) {
        MediaLibrarySort.recentAdded => b.addedAt.compareTo(a.addedAt),
        MediaLibrarySort.recentRead => _descending(a.readAt, b.readAt),
        MediaLibrarySort.publicationDate => _descending(
          a.publicationDate,
          b.publicationDate,
        ),
        MediaLibrarySort.rating => _descending(
          a.rating(preferPersonal: preferPersonalRating),
          b.rating(preferPersonal: preferPersonalRating),
        ),
        MediaLibrarySort.title => a.sortTitle.compareTo(b.sortTitle),
      };
      if (compared != 0) return compared;
      final series = a.summary.series.id.value.compareTo(
        b.summary.series.id.value,
      );
      final first = a.book, second = b.book;
      if (series != 0 || first == null || second == null) return series;
      final order = first.publication.sortOrder.compareTo(
        second.publication.sortOrder,
      );
      return order != 0
          ? order
          : first.document.id.value.compareTo(second.document.id.value);
    });
    return result;
  }

  static int _descending<T extends Comparable>(T? a, T? b) => a == null
      ? (b == null ? 0 : 1)
      : b == null
      ? -1
      : b.compareTo(a);
}

double? _rating(Object? value) =>
    value is num && value.isFinite && value > 0 && value <= 10
    ? value.toDouble()
    : null;

final _localizedPublicationDate = RegExp(
  r'^(\d{4})\s*年(?:\s*(\d{1,2})\s*月(?:\s*(\d{1,2})\s*日?)?)?(?:$|\s|[（(])', // l10n-ignore
);
final _numericPublicationDate = RegExp(
  r'^(\d{4})(?:-(\d{1,2})(?:-(\d{1,2}))?)?(?:$|\s|[（(])',
);

DateTime? seriesPublicationDate(
  Object? raw,
  Iterable<LibraryEntry> publications,
) {
  if (raw is String) {
    final text = raw.trim();
    final match =
        _localizedPublicationDate.firstMatch(text) ??
        _numericPublicationDate.firstMatch(
          text
              .replaceAll('年', '-')
              .replaceAll('月', '-')
              .replaceAll('日', ''), // l10n-ignore
        );
    if (match != null) {
      final year = int.parse(match[1]!);
      final month = int.parse(match[2] ?? '1');
      final day = int.parse(match[3] ?? '1');
      final date = DateTime.utc(year, month, day);
      if (year >= 1000 &&
          date.year == year &&
          date.month == month &&
          date.day == day) {
        return date;
      }
    }
  }
  DateTime? earliest;
  for (final entry in publications) {
    final date = entry.publication.releaseDate;
    if (date != null && (earliest == null || date.isBefore(earliest))) {
      earliest = date;
    }
  }
  return earliest;
}
