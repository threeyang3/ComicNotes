import 'package:comicnotes_core/comicnotes_core.dart';
import 'library_entry.dart';

abstract interface class LibraryCatalog {
  List<LibraryEntry> get entries;
  List<SeriesSummary> get seriesSummaries;
  DocumentId allocateDocumentId();
  void add(LibraryEntry entry);
  void saveDocumentPages(DocumentId documentId, Iterable<DocumentPage> pages);
  List<DocumentPage> pagesForDocument(DocumentId documentId);
  void updateProgress(DocumentProgress progress);
  List<Shelf> get shelves;
  void saveShelf(Shelf shelf);
  void deleteShelf(ShelfId shelfId);
  void setSeriesOnShelf(ShelfId shelfId, SeriesId seriesId, bool included);
  List<Series> seriesOnShelf(ShelfId shelfId);
}

class MemoryLibraryCatalog implements LibraryCatalog {
  MemoryLibraryCatalog([Iterable<LibraryEntry> seed = const []])
    : _entries = [...seed];

  final List<LibraryEntry> _entries;
  final List<Shelf> _shelves = [];
  final Map<ShelfId, Set<SeriesId>> _shelfMembers = {};
  final Map<DocumentId, List<DocumentPage>> _documentPages = {};

  @override
  List<LibraryEntry> get entries => List.unmodifiable(_entries);

  @override
  DocumentId allocateDocumentId() => DocumentId(generateUuidV4());

  @override
  List<SeriesSummary> get seriesSummaries => summarizeSeries(_entries);

  @override
  List<Shelf> get shelves => List.unmodifiable(_shelves);

  @override
  void add(LibraryEntry entry) {
    _entries.removeWhere(
      (current) =>
          current.publication.id == entry.publication.id &&
          current.document.id == entry.document.id,
    );
    _entries.add(entry);
    if (entry.documentPages.isNotEmpty) {
      saveDocumentPages(entry.document.id, entry.documentPages);
    }
  }

  @override
  void saveDocumentPages(DocumentId documentId, Iterable<DocumentPage> pages) {
    _documentPages[documentId] = List.unmodifiable(pages);
  }

  @override
  List<DocumentPage> pagesForDocument(DocumentId documentId) =>
      _documentPages[documentId] ?? const [];

  @override
  void updateProgress(DocumentProgress progress) {
    final index = _entries.indexWhere(
      (entry) => entry.document.id == progress.documentId,
    );
    if (index < 0) return;
    final entry = _entries[index];
    _entries[index] = LibraryEntry(
      series: entry.series,
      publication: entry.publication,
      document: entry.document,
      documentPages: entry.documentPages,
      replica: entry.replica,
      progress: progress,
    );
  }

  @override
  void saveShelf(Shelf shelf) {
    _shelves.removeWhere((current) => current.id == shelf.id);
    _shelves.add(shelf);
    _shelfMembers.putIfAbsent(asShelfId(shelf.id), () => <SeriesId>{});
  }

  @override
  void deleteShelf(ShelfId shelfId) {
    _shelves.removeWhere((shelf) => shelf.id == shelfId);
    _shelfMembers.remove(shelfId);
  }

  @override
  void setSeriesOnShelf(ShelfId shelfId, SeriesId seriesId, bool included) {
    final members = _shelfMembers.putIfAbsent(shelfId, () => <SeriesId>{});
    if (included) {
      if (_entries.any((entry) => entry.series.id == seriesId)) {
        members.add(seriesId);
      }
    } else {
      members.remove(seriesId);
    }
  }

  @override
  List<Series> seriesOnShelf(ShelfId shelfId) {
    final ids = _shelfMembers[shelfId] ?? const <SeriesId>{};
    return [
      for (final id in ids)
        _entries.firstWhere((entry) => entry.series.id == id).series,
    ];
  }
}

class SeriesSummary {
  const SeriesSummary({
    required this.series,
    required this.publications,
    required this.documents,
    this.lastRead,
  });
  final Series series;

  /// One preferred entry per publication for poster/detail actions.
  final List<LibraryEntry> publications;

  /// Every document remains available, including alternate editions or parts.
  final List<LibraryEntry> documents;
  final LibraryEntry? lastRead;
  int get publicationCount => publications.length;
  int get documentCount => documents.length;
  int get unreadCount =>
      publications.where((entry) => entry.progress == null).length;
  double get progress => publications.isEmpty
      ? 0
      : publications
                .map((entry) => entry.progressFraction)
                .reduce((a, b) => a + b) /
            publications.length;
}

List<SeriesSummary> summarizeSeries(Iterable<LibraryEntry> entries) {
  final groups = <String, List<LibraryEntry>>{};
  for (final entry in entries) {
    groups.putIfAbsent(entry.series.id.value, () => []).add(entry);
  }
  return [for (final group in groups.values) _summarizeGroup(group)];
}

SeriesSummary _summarizeGroup(List<LibraryEntry> group) {
  final byPublication = <PublicationId, List<LibraryEntry>>{};
  for (final entry in group) {
    byPublication.putIfAbsent(entry.publication.id, () => []).add(entry);
  }
  final publications = [
    for (final candidates in byPublication.values)
      candidates
              .where((entry) => entry.progress != null)
              .fold<LibraryEntry?>(
                null,
                (current, entry) =>
                    current == null ||
                        entry.progress!.updatedAt.isAfter(
                          current.progress!.updatedAt,
                        )
                    ? entry
                    : current,
              ) ??
          candidates.first,
  ];
  final lastRead = group
      .where((entry) => entry.progress != null)
      .fold<LibraryEntry?>(
        null,
        (current, entry) =>
            current == null ||
                entry.progress!.updatedAt.isAfter(current.progress!.updatedAt)
            ? entry
            : current,
      );
  return SeriesSummary(
    series: group.first.series,
    publications: List.unmodifiable(publications),
    documents: List.unmodifiable(group),
    lastRead: lastRead,
  );
}
