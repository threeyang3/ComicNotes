import 'package:comicnotes_core/comicnotes_core.dart';
import 'library_entry.dart';
import 'remote_import.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef PublicationTitleChange = ({String title, String expectedTitle});
typedef PublicationFullTitleChange = ({String? title, String? expectedTitle});
typedef PublicationTypeChange = ({
  PublicationType type,
  PublicationType expectedType,
});

/// Membership of one file, without disclosing the other linked publications.
/// Exclusions take precedence over both explicit and inherited membership.
final class DocumentShelfMembership {
  DocumentShelfMembership({
    required Iterable<ShelfId> direct,
    required Iterable<ShelfId> inherited,
  }) : direct = Set.unmodifiable(direct),
       inherited = Set.unmodifiable(inherited),
       available = true;

  const DocumentShelfMembership.unavailable()
    : direct = const {},
      inherited = const {},
      available = false;

  final Set<ShelfId> direct;
  final Set<ShelfId> inherited;
  final bool available;
}

abstract interface class LibraryCatalog {
  List<LibraryEntry> get entries;
  LibraryEntry? findRemote(SourceId sourceId, SourceLocator locator);
  RemoteImportResult importRemote(
    RemoteImport data, {
    required void Function() beforeCommit,
  });
  void completePreparation(Document document, List<DocumentPage> pages);
  void setPreparationError(DocumentId id, String? message);
  List<SeriesSummary> get seriesSummaries;
  Series? findSeries(SeriesId id);
  DocumentId allocateDocumentId();
  void add(LibraryEntry entry);
  void saveSeries(Series series);
  void savePublicationCover(PublicationId id, Uri? coverUri);

  /// Changes the library title shared by every edition of the publication.
  void savePublicationTitle(PublicationId id, String title);

  /// Saves names and optional types together, provided the prior values match.
  void savePublicationTitles(
    Map<PublicationId, PublicationTitleChange> changes, {
    Map<PublicationId, PublicationFullTitleChange> fullTitles = const {},
    Map<PublicationId, PublicationTypeChange> types = const {},
    bool useAsDisplayTitles = false,
  });
  void saveDocumentEdition(
    DocumentId id,
    String? edition, {
    bool manual = true,
  });

  /// Applies one manual edition to all selected library files atomically.
  void saveDocumentEditions(Iterable<DocumentId> ids, String? edition);
  void movePublication(PublicationId publicationId, Series target);
  void saveDocumentPages(DocumentId documentId, Iterable<DocumentPage> pages);
  List<DocumentPage> pagesForDocument(DocumentId documentId);
  void updateProgress(DocumentProgress progress);

  /// Sets a document's reading status independently of its saved page.
  void setDocumentRead(DocumentId id, bool isRead);

  /// Manually selected series, independent of reading progress and shelves.
  Set<SeriesId> get wantToReadSeriesIds;
  void setWantToRead(SeriesId seriesId, bool included);

  List<Shelf> get shelves;

  /// Saves the shelf and optionally adds its initial series in the same write.
  void saveShelf(Shelf shelf, {SeriesId? initialSeries});
  void deleteShelf(ShelfId shelfId);
  void setSeriesOnShelf(ShelfId shelfId, SeriesId seriesId, bool included);
  List<Series> seriesOnShelf(ShelfId shelfId);

  /// Shelves that contain the whole series, regardless of file exceptions.
  Set<ShelfId> shelfIdsForSeries(SeriesId seriesId);

  /// A missing document and a document with only hidden links are equivalent.
  DocumentShelfMembership shelfMembershipForDocument(
    DocumentId documentId, {
    Set<SeriesId> excludedSeries = const {},
  });

  void setDocumentOnShelf(
    ShelfId shelfId,
    DocumentId documentId,
    bool included,
  );
  Set<DocumentId> documentsOnShelf(ShelfId shelfId);
  Set<DocumentId> excludedFromShelf(ShelfId shelfId);
  void setShelfExclusion(ShelfId shelfId, DocumentId documentId, bool excluded);

  /// Applies the whole selection atomically, including document exceptions.
  /// Series selections affect every current document and future volumes.
  void updateShelfMembership(
    ShelfId shelfId, {
    Iterable<SeriesId> series = const [],
    Iterable<DocumentId> documents = const [],
    required bool included,
  });

  /// Saves the single-file editor atomically across all shelves. Non-excluded
  /// whole-series memberships remain inherited and are not changed here.
  void setDocumentShelves(
    DocumentId documentId,
    Set<ShelfId> selected, {
    Set<SeriesId> excludedSeries = const {},
  });

  /// Saves series membership atomically across all shelves. Changed memberships
  /// clear document exceptions; unchanged shelves keep their file selections.
  void setSeriesShelves(SeriesId seriesId, Set<ShelfId> selected);
}

/// Catalog implementations can serve list rows without loading page locators.
abstract interface class LibrarySummaryQueries {
  List<LibraryEntry> get summaryEntries;
  LibraryEntry? summaryForDocument(DocumentId id);
}

/// Organization actions that must validate the whole selection before writing.
abstract interface class LibrarySeriesBatchOperations {
  void setSeriesDocumentsRead(
    SeriesId seriesId,
    Iterable<DocumentId> ids,
    bool isRead,
  );

  /// Moves the existing publications and all their files together. A merge
  /// also requires that [publications] still covers the entire source series.
  void moveSeriesPublications(
    SeriesId source,
    SeriesId target,
    Iterable<PublicationId> publications, {
    bool merge = false,
  });
}

/// Existing cross-device identities backed by verified content evidence.
abstract interface class LibraryDocumentAliases {
  DocumentId? lookupDocumentAlias(DocumentId peerDocument);
}

/// Device-local derived chapter metadata for the last observed file version.
abstract interface class DocumentChapterCacheStore {
  DocumentChapterCacheEntry? chapterCache(
    DocumentId id, {
    bool offline = false,
  });
  void saveChapterCache(DocumentId id, DocumentChapterCacheEntry entry);
}

final class DocumentChapterCacheEntry {
  DocumentChapterCacheEntry({
    required this.sourceVersion,
    required Iterable<({String title, int pageIndex})> chapters,
    this.fingerprint,
    this.pageCount,
  }) : chapters = List.unmodifiable(chapters);

  final String sourceVersion;
  final String? fingerprint;
  final int? pageCount;

  /// An empty list records a successful read of a file with no chapters.
  final List<({String title, int pageIndex})> chapters;
}

extension LibraryBrowsing on LibraryCatalog {
  List<LibraryEntry> get browseEntries {
    final catalog = this;
    return catalog is LibrarySummaryQueries
        ? (catalog as LibrarySummaryQueries).summaryEntries
        : entries;
  }

  LibraryEntry? browseDocument(DocumentId id) {
    final catalog = this;
    return catalog is LibrarySummaryQueries
        ? (catalog as LibrarySummaryQueries).summaryForDocument(id)
        : entries.where((entry) => entry.document.id == id).firstOrNull;
  }

  DocumentId? resolveDocumentAlias(DocumentId id) {
    final catalog = this;
    return catalog is LibraryDocumentAliases
        ? (catalog as LibraryDocumentAliases).lookupDocumentAlias(id)
        : null;
  }
}

/// Shared shelf semantics; storage implementations supply the atomic boundary.
mixin ShelfBatchOperations implements LibraryCatalog {
  void commitShelfChanges(Iterable<ShelfId> shelves, void Function() changes);

  @override
  void updateShelfMembership(
    ShelfId shelfId, {
    Iterable<SeriesId> series = const [],
    Iterable<DocumentId> documents = const [],
    required bool included,
  }) {
    commitShelfChanges([shelfId], () {
      _updateShelfMembership(
        shelfId,
        series: series,
        documents: documents,
        included: included,
      );
    });
  }

  @override
  void setDocumentShelves(
    DocumentId documentId,
    Set<ShelfId> selected, {
    Set<SeriesId> excludedSeries = const {},
  }) {
    final membership = shelfMembershipForDocument(
      documentId,
      excludedSeries: excludedSeries,
    );
    if (!membership.available) throw StateError(tr('所选文件已不在书库中'));
    final changed = shelves
        .where(
          (shelf) =>
              !membership.inherited.contains(shelf.id) &&
              membership.direct.contains(shelf.id) !=
                  selected.contains(shelf.id),
        )
        .toList();
    commitShelfChanges(changed.map((s) => s.id), () {
      for (final shelf in changed) {
        if (selected.contains(shelf.id)) {
          _updateShelfMembership(
            shelf.id,
            documents: [documentId],
            included: true,
          );
        } else {
          setDocumentOnShelf(shelf.id, documentId, false);
        }
      }
    });
  }

  @override
  void setSeriesShelves(SeriesId seriesId, Set<ShelfId> selected) {
    final current = shelfIdsForSeries(seriesId);
    final changed = shelves
        .where(
          (shelf) => current.contains(shelf.id) != selected.contains(shelf.id),
        )
        .toList();
    commitShelfChanges(changed.map((s) => s.id), () {
      for (final shelf in changed) {
        _updateShelfMembership(
          shelf.id,
          series: [seriesId],
          included: selected.contains(shelf.id),
        );
      }
    });
  }

  void _updateShelfMembership(
    ShelfId shelfId, {
    Iterable<SeriesId> series = const [],
    Iterable<DocumentId> documents = const [],
    required bool included,
  }) {
    final seriesIds = series.toSet();
    final selectedDocuments = documents.toSet();
    for (final id in seriesIds) {
      setSeriesOnShelf(shelfId, id, included);
    }
    if (seriesIds.isNotEmpty) {
      clearSeriesShelfOverrides(shelfId, seriesIds, removeExplicit: !included);
    }
    if (included) {
      for (final id in selectedDocuments) {
        setDocumentOnShelf(shelfId, id, true);
        setShelfExclusion(shelfId, id, false);
      }
    } else if (selectedDocuments.isNotEmpty) {
      final inherited = shelfDocumentInheritance(shelfId, selectedDocuments);
      for (final entry in inherited.entries) {
        setDocumentOnShelf(shelfId, entry.key, false);
        setShelfExclusion(shelfId, entry.key, entry.value);
      }
    }
  }

  /// Called within the shelf transaction. Removing a whole series also
  /// clears explicit file selections, while adding it only clears exclusions.
  void clearSeriesShelfOverrides(
    ShelfId shelfId,
    Set<SeriesId> series, {
    required bool removeExplicit,
  }) {
    for (final entry in browseEntries) {
      if (!series.contains(entry.series.id)) continue;
      setShelfExclusion(shelfId, entry.document.id, false);
      if (removeExplicit) setDocumentOnShelf(shelfId, entry.document.id, false);
    }
  }

  /// A file may belong to several publications. It needs an exclusion if
  /// any of their series remain on the shelf, regardless of browse order.
  Map<DocumentId, bool> shelfDocumentInheritance(
    ShelfId shelfId,
    Set<DocumentId> documents,
  ) {
    final series = seriesOnShelf(shelfId).map((s) => s.id).toSet();
    final inherited = <DocumentId, bool>{};
    for (final entry in browseEntries) {
      final id = entry.document.id;
      if (documents.contains(id)) {
        inherited[id] =
            inherited[id] == true || series.contains(entry.series.id);
      }
    }
    return inherited;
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
      publications.where((entry) => !entry.isRead && !entry.isReading).length;
  double get progress => publications.isEmpty
      ? 0
      : publications
                .map(
                  (entry) => entry.isRead
                      ? 1.0
                      : entry.isReading
                      ? entry.progressFraction
                      : 0.0,
                )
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

extension ShelfContents on LibraryCatalog {
  /// Whole-series membership includes future volumes; explicit documents are a
  /// union, so adding both never duplicates a file.
  List<LibraryEntry> entriesOnShelf(
    ShelfId shelfId, {
    Iterable<LibraryEntry>? candidates,
  }) {
    final seriesIds = seriesOnShelf(shelfId).map((s) => s.id).toSet();
    final documentIds = documentsOnShelf(shelfId);
    final exclusions = excludedFromShelf(shelfId);
    return (candidates ?? browseEntries)
        .where(
          (e) =>
              (seriesIds.contains(e.series.id) ||
                  documentIds.contains(e.document.id)) &&
              !exclusions.contains(e.document.id),
        )
        .toList();
  }
}

extension ShelfManagement on LibraryCatalog {
  void addBooksToShelf(ShelfId shelf, Iterable<DocumentId> documents) {
    updateShelfMembership(shelf, documents: documents, included: true);
  }

  void removeBooksFromShelf(ShelfId shelf, Iterable<DocumentId> documents) {
    updateShelfMembership(shelf, documents: documents, included: false);
  }

  void renameShelf(Shelf shelf, String title) {
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError(tr('书架名称不能为空'));
    saveShelf(
      Shelf(
        id: shelf.id,
        title: clean,
        sortOrder: shelf.sortOrder,
        createdAt: shelf.createdAt,
      ),
    );
  }

  void moveShelf(ShelfId id, int offset) {
    final ordered = shelves.toList();
    final from = ordered.indexWhere((s) => s.id == id);
    if (from < 0) return;
    final to = (from + offset).clamp(0, ordered.length - 1);
    ordered.insert(to, ordered.removeAt(from));
    for (var i = 0; i < ordered.length; i++) {
      final shelf = ordered[i];
      saveShelf(
        Shelf(
          id: shelf.id,
          title: shelf.title,
          sortOrder: i,
          createdAt: shelf.createdAt,
        ),
      );
    }
  }
}
