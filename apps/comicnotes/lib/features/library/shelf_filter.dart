import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'publication_status.dart';
import 'publication_section.dart';
import 'author_filter.dart';

enum LibraryReadingFilter {
  all('全部状态'),
  unread('未读'),
  reading('阅读中'),
  completed('已读完');

  const LibraryReadingFilter(this.label);
  final String label;

  bool includes(LibraryEntry entry) => switch (this) {
    all => true,
    unread => !entry.isRead && !entry.isReading,
    reading => entry.hasResumePosition,
    completed => entry.isRead,
  };
}

/// Filters files first; series presentation is derived afterwards so an unread
/// or individually collected volume cannot pull in unrelated volumes.
List<LibraryEntry> filterLibraryEntries(
  Iterable<LibraryEntry> entries,
  String filter, {
  Map<String, Set<String>> tagsBySeries = const {},
  Set<DocumentId> downloaded = const {},
  Set<DocumentId> imported = const {},
  Set<SeriesId> wantToRead = const {},
  LibraryReadingFilter reading = LibraryReadingFilter.all,
  LibraryPublicationFilter publication = LibraryPublicationFilter.all,
  LibraryAuthorFilter author = const LibraryAuthorFilter.all(),
}) => entries.where((entry) {
  if (!reading.includes(entry) || !author.includes(entry.series)) {
    return false;
  }
  if (filter != '画集' &&
      publication != LibraryPublicationFilter.all &&
      (!entry.hasPublicationStatus || !publication.includes(entry.series))) {
    return false;
  }
  return switch (filter) {
    '最近阅读' => entry.progress != null,
    '正在阅读' => entry.hasResumePosition,
    '未读' => !entry.isRead && !entry.isReading,
    '已读完' => entry.isRead,
    '已下载' => downloaded.contains(entry.document.id),
    '本地导入' => imported.contains(entry.document.id),
    '欲读清单' => wantToRead.contains(entry.series.id),
    '画集' => PublicationSection.isArtbookOrReference(entry),
    _ =>
      !filter.startsWith('tag:') ||
          (tagsBySeries[entry.series.id.value]?.contains(filter.substring(4)) ??
              false),
  };
}).toList();
