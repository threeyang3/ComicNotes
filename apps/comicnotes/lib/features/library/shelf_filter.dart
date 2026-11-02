import 'package:comicnotes_library/comicnotes_library.dart';

/// Filters files first; series presentation is derived afterwards so an unread
/// or individually collected volume cannot pull in unrelated volumes.
List<LibraryEntry> filterLibraryEntries(
  Iterable<LibraryEntry> entries,
  String filter, {
  Map<String, Set<String>> tagsBySeries = const {},
}) => entries.where((entry) {
  final progress = entry.progress;
  return switch (filter) {
    '最近阅读' => progress != null,
    '正在阅读' => progress != null && !progress.completed,
    '未读' => progress == null,
    '已读完' => progress?.completed == true,
    _ =>
      !filter.startsWith('tag:') ||
          (tagsBySeries[entry.series.id.value]?.contains(filter.substring(4)) ??
              false),
  };
}).toList();
