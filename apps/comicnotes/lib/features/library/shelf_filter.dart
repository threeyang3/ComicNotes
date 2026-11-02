import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

/// Filters files first; series presentation is derived afterwards so an unread
/// or individually collected volume cannot pull in unrelated volumes.
List<LibraryEntry> filterLibraryEntries(
  Iterable<LibraryEntry> entries,
  String filter, {
  Map<String, Set<String>> tagsBySeries = const {},
  Set<DocumentId> downloaded = const {},
  Set<DocumentId> imported = const {},
}) => entries.where((entry) {
  final progress = entry.progress;
  return switch (filter) {
    '最近阅读' => progress != null,
    '正在阅读' => progress != null && !progress.completed,
    '未读' => progress == null,
    '已读完' => progress?.completed == true,
    '已下载' => downloaded.contains(entry.document.id),
    '本地导入' => imported.contains(entry.document.id),
    _ =>
      !filter.startsWith('tag:') ||
          (tagsBySeries[entry.series.id.value]?.contains(filter.substring(4)) ??
              false),
  };
}).toList();
