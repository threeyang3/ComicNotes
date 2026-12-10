import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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

  const LibraryReadingFilter(this._label);
  final String _label;
  String get label => tr(_label);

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
  if (filter != '画集' && // l10n-ignore
      publication != LibraryPublicationFilter.all &&
      (!entry.hasPublicationStatus || !publication.includes(entry.series))) {
    return false;
  }
  return switch (filter) {
    '最近阅读' => entry.progress != null, // l10n-ignore
    '正在阅读' => entry.hasResumePosition, // l10n-ignore
    '未读' => !entry.isRead && !entry.isReading, // l10n-ignore
    '已读完' => entry.isRead, // l10n-ignore
    '已下载' => downloaded.contains(entry.document.id), // l10n-ignore
    '本地导入' => imported.contains(entry.document.id), // l10n-ignore
    '欲读清单' => wantToRead.contains(entry.series.id), // l10n-ignore
    '画集' => PublicationSection.isArtbookOrReference(entry), // l10n-ignore
    _ =>
      !filter.startsWith('tag:') ||
          (tagsBySeries[entry.series.id.value]?.contains(filter.substring(4)) ??
              false),
  };
}).toList();
