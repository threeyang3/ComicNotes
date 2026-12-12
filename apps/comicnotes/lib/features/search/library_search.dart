import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../library/publication_names.dart';

typedef BookSearchHit = ({LibraryEntry entry, String? detail});

List<LibraryEntry> searchLibraryEntries(
  Iterable<LibraryEntry> entries,
  String text, {
  Map<String, Set<String>> tagsBySeries = const {},
}) => matchLibrary(
  entries,
  text,
  tagsBySeries: tagsBySeries,
  books: true,
  noteSources: false,
).books.map((hit) => hit.entry).toList();

/// Search only the caller's visible snapshot. A note inherits matches on the
/// work and volume titles, never its author's name, tags or file metadata.
({List<BookSearchHit> books, Set<DocumentId> noteSources}) matchLibrary(
  Iterable<LibraryEntry> entries,
  String text, {
  required Map<String, Set<String>> tagsBySeries,
  required bool books,
  required bool noteSources,
}) {
  final query = text.trim().toLowerCase();
  if (query.isEmpty || (!books && !noteSources)) {
    return (books: const [], noteSources: const {});
  }
  bool matches(String? value) => value?.toLowerCase().contains(query) ?? false;

  final sources = <DocumentId>{};
  final found = <DocumentId, ({String title, BookSearchHit hit})>{};
  for (final entry in entries) {
    final id = entry.document.id;
    final series = entry.series;
    final title = series.title.toLowerCase();
    final sourceMatch =
        title.contains(query) || matches(entry.publication.title);
    if (noteSources && sourceMatch) sources.add(id);
    if (!books || found.containsKey(id)) continue;
    // Retain the matching field when it isn't already visible in the row.
    String? detail;
    if (!sourceMatch && !matches(series.author) && !matches(entry.edition)) {
      detail = _otherMatch(entry, matches, tagsBySeries);
      if (detail == null) continue;
    }
    found[id] = (title: title, hit: (entry: entry, detail: detail));
  }

  final sorted = found.values.toList()
    ..sort((a, b) {
      final series = a.title.compareTo(b.title);
      if (series != 0) return series;
      final left = a.hit.entry.publication, right = b.hit.entry.publication;
      final order = left.sortOrder.compareTo(right.sortOrder);
      if (order != 0) return order;
      final title = left.title.compareTo(right.title);
      return title != 0
          ? title
          : a.hit.entry.document.id.value.compareTo(
              b.hit.entry.document.id.value,
            );
    });
  return (books: [for (final match in sorted) match.hit], noteSources: sources);
}

String? _otherMatch(
  LibraryEntry entry,
  bool Function(String?) matches,
  Map<String, Set<String>> tagsBySeries,
) {
  if (matches(entry.series.originalTitle)) return entry.series.originalTitle;
  if (matches(entry.document.originalFilename)) {
    return entry.document.originalFilename;
  }
  if (matches(entry.document.title)) return entry.document.title;
  final tag = tagsBySeries[entry.series.id.value]?.where(matches).firstOrNull;
  if (tag != null) return tag;
  // The fallback can decode multiple paths. Derive it only as a last resort.
  final fullName = publicationFullName(entry);
  return matches(fullName) ? fullName : null;
}
