import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../library/edition_tags.dart' show editionDisplayLabel;
import '../library/publication_names.dart';
import '../library/volume_display_name.dart' show publicationDisplayTitle;

typedef BookSearchHit = ({LibraryEntry entry, String? detail});
typedef LibraryMatches = ({
  List<BookSearchHit> books,
  Set<DocumentId> noteSources,
});
const LibraryMatches _empty = (books: [], noteSources: {});

List<LibraryEntry> searchLibraryEntries(
  Iterable<LibraryEntry> entries,
  String text, {
  Map<String, Set<String>> tagsBySeries = const {},
}) => _match(
  entries,
  japaneseSearchKey(text.trim()),
  tagsBySeries,
  books: true,
  noteSources: false,
).books.map((hit) => hit.entry).toList();

/// One visible snapshot, with exactly one entry per document. Retain only
/// the most recent matches, never a history of queries or open documents.
class LibrarySearch {
  LibrarySearch(
    this._entries, {
    Map<String, Set<String>> tagsBySeries = const {},
  }) : _tags = tagsBySeries;

  final Map<DocumentId, LibraryEntry> _entries;
  final Map<String, Set<String>> _tags;
  AppLanguage _language = AppLocale.current;
  String _query = '';
  LibraryMatches _last = _empty;
  bool _hasBooks = false, _hasSources = false;

  void clear() {
    _query = '';
    _last = _empty;
    _hasBooks = _hasSources = false;
  }

  LibraryMatches match(
    String text, {
    required bool books,
    required bool noteSources,
  }) {
    final query = japaneseSearchKey(text.trim());
    if (query.isEmpty) {
      clear();
      return _empty;
    }
    if (!books && !noteSources) return _empty;
    // Reusing a narrower result would miss newly localized volume and
    // edition labels after an in-place language change.
    if (_language != AppLocale.current) {
      clear();
      _language = AppLocale.current;
    }
    if (_query == query &&
        (!books || _hasBooks) &&
        (!noteSources || _hasSources)) {
      return (
        books: books ? _last.books : const [],
        noteSources: noteSources ? _last.noteSources : const {},
      );
    }

    // A longer literal containing the old one cannot match a previously
    // excluded field. Recheck the fields to update the displayed excerpt.
    final narrower = _query.isNotEmpty && query.contains(_query);
    final useSources = !books && narrower && _hasSources;
    final useBooks = narrower && _hasBooks;
    final candidates = useSources
        ? _last.noteSources.map((id) => _entries[id]!)
        : useBooks
        ? _last.books.map((hit) => hit.entry)
        : _entries.values;
    final result = _match(
      candidates,
      query,
      _tags,
      books: books,
      noteSources: noteSources,
      ordered: useBooks,
    );
    _last = result;
    _query = query;
    _hasBooks = books;
    _hasSources = noteSources;
    return result;
  }
}

/// A note inherits matches on the work and volume titles, never its author's
/// name, tags or file metadata.
LibraryMatches _match(
  Iterable<LibraryEntry> entries,
  String query,
  Map<String, Set<String>> tagsBySeries, {
  required bool books,
  required bool noteSources,
  bool ordered = false,
}) {
  if (query.isEmpty) return _empty;
  bool matches(String? value) =>
      value != null && japaneseSearchKey(value).contains(query);

  final sources = <DocumentId>{};
  final found = <DocumentId, ({String title, BookSearchHit hit})>{};
  final hits = <BookSearchHit>[];
  for (final entry in entries) {
    final id = entry.document.id;
    final series = entry.series;
    final title = japaneseSearchKey(series.title);
    final sourceMatch =
        title.contains(query) ||
        matches(entry.publication.title) ||
        (AppLocale.isJapanese &&
            matches(publicationDisplayTitle(entry.publication)));
    if (noteSources && sourceMatch) sources.add(id);
    if (!books || (!ordered && found.containsKey(id))) continue;
    String? detail;
    if (!sourceMatch &&
        !matches(series.author) &&
        !matches(entry.edition) &&
        !(AppLocale.isJapanese &&
            entry.edition != null &&
            matches(editionDisplayLabel(entry)))) {
      detail = _otherMatch(entry, matches, tagsBySeries);
      if (detail == null) continue;
    }
    final hit = (entry: entry, detail: detail);
    if (ordered) {
      // These candidates were already deduplicated and sorted.
      hits.add(hit);
    } else {
      found[id] = (title: title, hit: hit);
    }
  }
  if (found.isNotEmpty) {
    final sorted = found.values.toList();
    sorted.sort((a, b) {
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
    hits.addAll(sorted.map((match) => match.hit));
  }
  return (books: hits, noteSources: sources);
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
  // A stored filename is also the default full name, already checked above.
  if (entry.publication.fullTitle == null &&
      entry.document.originalFilename?.trim().isNotEmpty == true) {
    return null;
  }
  // The fallback can decode multiple paths. Derive it only as a last resort.
  final fullName = publicationFullName(entry);
  return matches(fullName) ? fullName : null;
}
