import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

enum LibraryReadingFilter {
  all('全部状态'),
  unread('未读'),
  reading('阅读中'),
  completed('已读完');

  const LibraryReadingFilter(this.label);
  final String label;

  bool includes(LibraryEntry entry) => switch (this) {
    all => true,
    unread => entry.progress == null,
    reading => entry.progress != null && !entry.progress!.completed,
    completed => entry.progress?.completed == true,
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
}) => entries.where((entry) {
  if (!reading.includes(entry)) return false;
  final progress = entry.progress;
  return switch (filter) {
    '最近阅读' => progress != null,
    '正在阅读' => progress != null && !progress.completed,
    '未读' => progress == null,
    '已读完' => progress?.completed == true,
    '已下载' => downloaded.contains(entry.document.id),
    '本地导入' => imported.contains(entry.document.id),
    '欲读清单' => wantToRead.contains(entry.series.id),
    _ =>
      !filter.startsWith('tag:') ||
          (tagsBySeries[entry.series.id.value]?.contains(filter.substring(4)) ??
              false),
  };
}).toList();
