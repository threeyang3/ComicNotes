import 'package:comicnotes_core/comicnotes_core.dart';
import 'library_entry.dart';
import 'library_remarks.dart';
import 'remote_import.dart';

typedef PublicationTitleChange = ({String title, String expectedTitle});
typedef PublicationFullTitleChange = ({String? title, String? expectedTitle});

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

  /// Saves all selected titles together, provided their original titles match.
  void savePublicationTitles(
    Map<PublicationId, PublicationTitleChange> changes, {
    Map<PublicationId, PublicationFullTitleChange> fullTitles = const {},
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
  void setDocumentShelves(DocumentId documentId, Set<ShelfId> selected);

  /// Saves series membership atomically across all shelves. Changed memberships
  /// clear document exceptions; unchanged shelves keep their file selections.
  void setSeriesShelves(SeriesId seriesId, Set<ShelfId> selected);
}

/// Catalog implementations can serve list rows without loading page locators.
abstract interface class LibrarySummaryQueries {
  List<LibraryEntry> get summaryEntries;
  LibraryEntry? summaryForDocument(DocumentId id);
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
  void setDocumentShelves(DocumentId documentId, Set<ShelfId> selected) {
    final seriesId = browseDocument(documentId)!.series.id;
    final editable = shelves
        .where(
          (shelf) =>
              !seriesOnShelf(shelf.id).any((s) => s.id == seriesId) ||
              excludedFromShelf(shelf.id).contains(documentId),
        )
        .toList();
    commitShelfChanges(editable.map((s) => s.id), () {
      for (final shelf in editable) {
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
    final changed = shelves
        .where(
          (shelf) =>
              seriesOnShelf(shelf.id).any((s) => s.id == seriesId) !=
              selected.contains(shelf.id),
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
      for (final entry in browseEntries.where(
        (e) => seriesIds.contains(e.series.id),
      )) {
        setShelfExclusion(shelfId, entry.document.id, false);
        if (!included) setDocumentOnShelf(shelfId, entry.document.id, false);
      }
    }
    if (included) {
      for (final id in selectedDocuments) {
        setDocumentOnShelf(shelfId, id, true);
        setShelfExclusion(shelfId, id, false);
      }
    } else if (selectedDocuments.isNotEmpty) {
      final remainingSeries = seriesOnShelf(shelfId).map((s) => s.id).toSet();
      for (final entry in browseEntries.where(
        (e) => selectedDocuments.contains(e.document.id),
      )) {
        setDocumentOnShelf(shelfId, entry.document.id, false);
        setShelfExclusion(
          shelfId,
          entry.document.id,
          remainingSeries.contains(entry.series.id),
        );
      }
    }
  }
}

class MemoryLibraryCatalog
    with ShelfBatchOperations
    implements LibraryCatalog, DocumentChapterCacheStore, LibraryRemarksStore {
  MemoryLibraryCatalog([Iterable<LibraryEntry> seed = const []])
    : _entries = [...seed];

  final List<LibraryEntry> _entries;
  final Map<DocumentReplicaId, DocumentReplica> _extraReplicas = {};
  final List<Shelf> _shelves = [];
  final Map<ShelfId, Set<SeriesId>> _shelfMembers = {};
  final Map<ShelfId, Set<DocumentId>> _shelfDocuments = {};
  final Map<ShelfId, Set<DocumentId>> _shelfExclusions = {};
  final Map<DocumentId, List<DocumentPage>> _documentPages = {};
  final Map<DocumentId, DocumentChapterCacheEntry> _chapterCache = {};
  final Set<SeriesId> _wantToReadSeriesIds = {};
  final Map<LibraryRemarkTarget, String> _remarks = {};

  @override
  String remarkFor(LibraryRemarkTarget target) => _remarks[target] ?? '';

  @override
  void saveRemark(
    LibraryRemarkTarget target,
    String text, {
    String? expectedText,
  }) {
    final value = normalizeLibraryRemark(text);
    if (!_entries.any(
      (entry) => switch (target.kind) {
        LibraryRemarkKind.series => entry.series.id.value == target.id,
        LibraryRemarkKind.publication =>
          entry.publication.id.value == target.id,
      },
    )) {
      throw StateError('此作品已不在书库中。');
    }
    if (expectedText != null && expectedText != remarkFor(target)) {
      throw StateError('备注已在其他位置更新，请重新打开后编辑。');
    }
    _remarks[target] = value;
  }

  @override
  List<LibraryEntry> get entries => List.unmodifiable(_entries);

  @override
  Set<SeriesId> get wantToReadSeriesIds =>
      Set.unmodifiable(_wantToReadSeriesIds);

  @override
  void setWantToRead(SeriesId seriesId, bool included) {
    if (included) {
      if (_entries.any((entry) => entry.series.id == seriesId)) {
        _wantToReadSeriesIds.add(seriesId);
      }
    } else {
      _wantToReadSeriesIds.remove(seriesId);
    }
  }

  @override
  LibraryEntry? findRemote(SourceId sourceId, SourceLocator locator) {
    final ids = {
      for (final replica in [
        ..._entries.map((e) => e.replica).whereType<DocumentReplica>(),
        ..._extraReplicas.values,
      ])
        if (replica.sourceId == sourceId && replica.locator == locator)
          replica.documentId,
    };
    final matches = _entries.where((e) => ids.contains(e.document.id)).toList();
    if (matches.length > 1) throw const RemoteImportException('ambiguous');
    return matches.isEmpty ? null : matches.single;
  }

  @override
  RemoteImportResult importRemote(
    RemoteImport data, {
    required void Function() beforeCommit,
  }) {
    data.validate();
    final existing = findRemote(data.replica.sourceId, data.replica.locator);
    if (existing != null) {
      if (!data.deferred &&
          existing.document.fingerprint != data.document.fingerprint) {
        throw const RemoteImportException('versionChanged');
      }
      beforeCommit();
      final result = RemoteImportResult(existing, created: false);
      data.onRegistered?.call(result);
      return result;
    }
    final series = data.seriesId == null
        ? Series(
            id: data.newSeriesId ?? SeriesId(generateUuidV4()),
            title: data.newSeriesTitle!.trim(),
          )
        : _entries
              .where((e) => e.series.id == data.seriesId)
              .firstOrNull
              ?.series;
    if (series == null) throw const RemoteImportException('seriesMissing');
    final entry = data.entry(series);
    beforeCommit();
    final result = RemoteImportResult(entry, created: true);
    data.onRegistered?.call(result);
    add(entry);
    return result;
  }

  @override
  void completePreparation(Document document, List<DocumentPage> pages) {
    if (document.pageCount < 1 || pages.length != document.pageCount)
      throw const RemoteImportException('invalidImport');
    final index = _entries.indexWhere((e) => e.document.id == document.id);
    if (index < 0 || !_entries[index].document.needsPreparation) return;
    final old = _entries[index];
    final r = old.replica!;
    final replica = DocumentReplica(
      id: r.id,
      documentId: r.documentId,
      sourceId: r.sourceId,
      locator: r.locator,
      kind: r.kind,
      fingerprint: document.fingerprint,
    );
    _extraReplicas[r.id] = replica;
    _entries[index] = LibraryEntry(
      edition: old.edition,
      editionIsManual: old.editionIsManual,
      originLocations: old.originLocations,
      isSyncedOnly: old.isSyncedOnly,
      baiduUpload: old.baiduUpload,
      series: old.series,
      publication: old.publication,
      document: Document(
        id: document.id,
        format: document.format,
        title: old.document.title,
        originalFilename: old.document.originalFilename,
        pageCount: document.pageCount,
        fingerprint: document.fingerprint,
        createdAt: old.document.createdAt,
        pages: pages,
      ),
      documentPages: pages,
      replica: replica,
      progress: old.progress,
      readOverride: old.readOverride,
    );
    saveDocumentPages(document.id, pages);
  }

  @override
  void setPreparationError(DocumentId id, String? message) {
    final index = _entries.indexWhere((e) => e.document.id == id);
    if (index < 0 || !_entries[index].document.needsPreparation) return;
    final old = _entries[index], d = _entries[index].document;
    _entries[index] = LibraryEntry(
      edition: old.edition,
      editionIsManual: old.editionIsManual,
      originLocations: old.originLocations,
      isSyncedOnly: old.isSyncedOnly,
      baiduUpload: old.baiduUpload,
      series: old.series,
      publication: old.publication,
      replica: old.replica,
      progress: old.progress,
      readOverride: old.readOverride,
      document: Document(
        id: d.id,
        format: d.format,
        title: d.title,
        originalFilename: d.originalFilename,
        pageCount: 0,
        createdAt: d.createdAt,
        preparationError: message,
        expectedRemoteSize: d.expectedRemoteSize,
        expectedRemoteRevision: d.expectedRemoteRevision,
      ),
    );
  }

  @override
  DocumentId allocateDocumentId() => DocumentId(generateUuidV4());

  @override
  List<SeriesSummary> get seriesSummaries => summarizeSeries(_entries);

  @override
  Series? findSeries(SeriesId id) =>
      _entries.where((entry) => entry.series.id == id).firstOrNull?.series;

  @override
  List<Shelf> get shelves => List.unmodifiable(
    [..._shelves]..sort((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      return order != 0 ? order : a.title.compareTo(b.title);
    }),
  );

  @override
  void add(LibraryEntry entry) {
    final publication = _entries
        .where((current) => current.publication.id == entry.publication.id)
        .firstOrNull
        ?.publication;
    if (publication != null) {
      entry = _withPublication(
        entry,
        _publicationWithNames(
          entry.publication,
          publication.title,
          publication.fullTitle,
          publication.hasDisplayTitle,
        ),
      );
    }
    final readOverride = _entries
        .where((current) => current.document.id == entry.document.id)
        .firstOrNull
        ?.readOverride;
    if (readOverride != null && entry.readOverride == null) {
      entry = _withReadOverride(entry, readOverride);
    }
    if (entry.replica case final replica?) _extraReplicas[replica.id] = replica;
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
  void saveDocumentEdition(
    DocumentId id,
    String? edition, {
    bool manual = true,
  }) => _saveDocumentEditions({id}, edition, manual: manual);

  @override
  void saveDocumentEditions(Iterable<DocumentId> ids, String? edition) {
    final selected = ids.toSet();
    if (selected.isEmpty) return;
    final available = _entries.map((entry) => entry.document.id).toSet();
    if (!available.containsAll(selected)) throw StateError('所选文件已不在书库中');
    _saveDocumentEditions(selected, edition, manual: true);
  }

  void _saveDocumentEditions(
    Set<DocumentId> ids,
    String? edition, {
    required bool manual,
  }) {
    final value = normalizeDocumentEdition(edition);
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (!ids.contains(e.document.id) || (!manual && e.editionIsManual)) {
        continue;
      }
      _entries[i] = LibraryEntry(
        series: e.series,
        publication: e.publication,
        document: e.document,
        documentPages: e.documentPages,
        replica: e.replica,
        progress: e.progress,
        readOverride: e.readOverride,
        edition: value,
        editionIsManual: manual,
        originLocations: e.originLocations,
        isSyncedOnly: e.isSyncedOnly,
        baiduUpload: e.baiduUpload,
      );
    }
  }

  @override
  void saveSeries(Series series) {
    if (series.title.trim().isEmpty)
      throw ArgumentError('Series title required');
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.series.id == series.id)
        _entries[i] = LibraryEntry(
          edition: e.edition,
          editionIsManual: e.editionIsManual,
          originLocations: e.originLocations,
          isSyncedOnly: e.isSyncedOnly,
          baiduUpload: e.baiduUpload,
          series: series,
          publication: e.publication,
          document: e.document,
          documentPages: e.documentPages,
          progress: e.progress,
          readOverride: e.readOverride,
          replica: e.replica,
        );
    }
  }

  @override
  void savePublicationCover(PublicationId id, Uri? coverUri) {
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      final publication = entry.publication;
      if (publication.id != id) continue;
      _entries[i] = LibraryEntry(
        series: entry.series,
        publication: Publication(
          id: publication.id,
          seriesId: publication.seriesId,
          title: publication.title,
          fullTitle: publication.fullTitle,
          hasDisplayTitle: publication.hasDisplayTitle,
          type: publication.type,
          number: publication.number,
          sortOrder: publication.sortOrder,
          releaseDate: publication.releaseDate,
          coverUri: coverUri,
        ),
        document: entry.document,
        documentPages: entry.documentPages,
        replica: entry.replica,
        progress: entry.progress,
        readOverride: entry.readOverride,
        edition: entry.edition,
        editionIsManual: entry.editionIsManual,
        originLocations: entry.originLocations,
        isSyncedOnly: entry.isSyncedOnly,
        baiduUpload: entry.baiduUpload,
      );
    }
  }

  @override
  void savePublicationTitle(PublicationId id, String title) {
    final value = title.trim();
    if (value.isEmpty) throw ArgumentError('请输入卷名');
    if (!_entries.any((entry) => entry.publication.id == id)) {
      throw StateError('此卷已不在书库中');
    }
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.publication.id == id) {
        _entries[i] = _withPublication(
          entry,
          _publicationWithNames(
            entry.publication,
            value,
            entry.publication.fullTitle,
            false,
          ),
        );
      }
    }
  }

  @override
  void savePublicationTitles(
    Map<PublicationId, PublicationTitleChange> changes, {
    Map<PublicationId, PublicationFullTitleChange> fullTitles = const {},
    bool useAsDisplayTitles = false,
  }) {
    final current = {
      for (final entry in _entries) entry.publication.id: entry.publication,
    };
    final titles = <PublicationId, String>{};
    for (final entry in changes.entries) {
      final title = entry.value.title.trim();
      if (title.isEmpty) throw ArgumentError('请输入卷名');
      if (current[entry.key]?.title != entry.value.expectedTitle) {
        throw StateError('卷名已变化或卷册已移除，请重新打开后再保存。');
      }
      titles[entry.key] = title;
    }
    for (final entry in fullTitles.entries) {
      final publication = current[entry.key];
      if (publication == null ||
          publication.fullTitle != entry.value.expectedTitle) {
        throw StateError('卷名已变化或卷册已移除，请重新打开后再保存。');
      }
    }
    for (var index = 0; index < _entries.length; index++) {
      final entry = _entries[index];
      final publication = entry.publication;
      final title = titles[publication.id];
      final fullTitle = fullTitles[publication.id];
      if (title != null || fullTitle != null) {
        _entries[index] = _withPublication(
          entry,
          _publicationWithNames(
            publication,
            title ?? publication.title,
            fullTitle == null
                ? publication.fullTitle
                : normalizePublicationFullTitle(fullTitle.title),
            title == null ? publication.hasDisplayTitle : useAsDisplayTitles,
          ),
        );
      }
    }
  }

  static Publication _publicationWithNames(
    Publication publication,
    String title,
    String? fullTitle,
    bool hasDisplayTitle,
  ) => Publication(
    id: publication.id,
    seriesId: publication.seriesId,
    title: title,
    fullTitle: fullTitle,
    hasDisplayTitle: hasDisplayTitle,
    type: publication.type,
    number: publication.number,
    sortOrder: publication.sortOrder,
    releaseDate: publication.releaseDate,
    coverUri: publication.coverUri,
  );

  static LibraryEntry _withPublication(
    LibraryEntry entry,
    Publication publication,
  ) => LibraryEntry(
    series: entry.series,
    publication: publication,
    document: entry.document,
    documentPages: entry.documentPages,
    replica: entry.replica,
    progress: entry.progress,
    readOverride: entry.readOverride,
    edition: entry.edition,
    editionIsManual: entry.editionIsManual,
    originLocations: entry.originLocations,
    isSyncedOnly: entry.isSyncedOnly,
    baiduUpload: entry.baiduUpload,
  );

  @override
  void movePublication(PublicationId publicationId, Series target) {
    if (target.title.trim().isEmpty)
      throw ArgumentError('Series title required');
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.publication.id != publicationId) continue;
      final p = e.publication;
      _entries[i] = LibraryEntry(
        edition: e.edition,
        editionIsManual: e.editionIsManual,
        originLocations: e.originLocations,
        isSyncedOnly: e.isSyncedOnly,
        baiduUpload: e.baiduUpload,
        series: target,
        publication: Publication(
          id: p.id,
          seriesId: target.id,
          title: p.title,
          fullTitle: p.fullTitle,
          hasDisplayTitle: p.hasDisplayTitle,
          type: p.type,
          number: p.number,
          sortOrder: p.sortOrder,
          releaseDate: p.releaseDate,
          coverUri: p.coverUri,
        ),
        document: e.document,
        documentPages: e.documentPages,
        progress: e.progress,
        readOverride: e.readOverride,
        replica: e.replica,
      );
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
  DocumentChapterCacheEntry? chapterCache(
    DocumentId id, {
    bool offline = false,
  }) => _chapterCache[id];

  @override
  void saveChapterCache(DocumentId id, DocumentChapterCacheEntry entry) {
    if (_entries.any((book) => book.document.id == id)) {
      _chapterCache[id] = entry;
    }
  }

  @override
  void updateProgress(DocumentProgress progress) {
    final index = _entries.indexWhere(
      (entry) => entry.document.id == progress.documentId,
    );
    if (index < 0) return;
    final entry = _entries[index];
    _entries[index] = LibraryEntry(
      edition: entry.edition,
      editionIsManual: entry.editionIsManual,
      originLocations: entry.originLocations,
      isSyncedOnly: entry.isSyncedOnly,
      baiduUpload: entry.baiduUpload,
      series: entry.series,
      publication: entry.publication,
      document: entry.document,
      documentPages: entry.documentPages,
      replica: entry.replica,
      progress: progress,
      readOverride: entry.readOverride,
    );
  }

  @override
  void setDocumentRead(DocumentId id, bool isRead) {
    for (var index = 0; index < _entries.length; index++) {
      final entry = _entries[index];
      if (entry.document.id == id) {
        _entries[index] = _withReadOverride(entry, isRead);
      }
    }
  }

  LibraryEntry _withReadOverride(LibraryEntry entry, bool isRead) =>
      LibraryEntry(
        series: entry.series,
        publication: entry.publication,
        document: entry.document,
        documentPages: entry.documentPages,
        progress: entry.progress,
        readOverride: isRead,
        replica: entry.replica,
        edition: entry.edition,
        editionIsManual: entry.editionIsManual,
        originLocations: entry.originLocations,
        isSyncedOnly: entry.isSyncedOnly,
        baiduUpload: entry.baiduUpload,
      );

  @override
  void saveShelf(Shelf shelf, {SeriesId? initialSeries}) {
    _shelves.removeWhere((current) => current.id == shelf.id);
    _shelves.add(shelf);
    _shelfMembers.putIfAbsent(asShelfId(shelf.id), () => <SeriesId>{});
    if (initialSeries != null) {
      setSeriesOnShelf(shelf.id, initialSeries, true);
    }
  }

  @override
  void deleteShelf(ShelfId shelfId) {
    _shelves.removeWhere((shelf) => shelf.id == shelfId);
    _shelfMembers.remove(shelfId);
    _shelfDocuments.remove(shelfId);
    _shelfExclusions.remove(shelfId);
  }

  @override
  void commitShelfChanges(Iterable<ShelfId> shelves, void Function() changes) {
    final before = {
      for (final id in shelves)
        id: (
          {...?_shelfMembers[id]},
          {...?_shelfDocuments[id]},
          {...?_shelfExclusions[id]},
        ),
    };
    try {
      changes();
    } catch (_) {
      for (final entry in before.entries) {
        _shelfMembers[entry.key] = entry.value.$1;
        _shelfDocuments[entry.key] = entry.value.$2;
        _shelfExclusions[entry.key] = entry.value.$3;
      }
      rethrow;
    }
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
  void setDocumentOnShelf(
    ShelfId shelfId,
    DocumentId documentId,
    bool included,
  ) {
    final members = _shelfDocuments.putIfAbsent(shelfId, () => <DocumentId>{});
    if (included) {
      if (_entries.any((e) => e.document.id == documentId))
        members.add(documentId);
    } else {
      members.remove(documentId);
    }
  }

  @override
  Set<DocumentId> excludedFromShelf(ShelfId shelfId) =>
      Set.unmodifiable(_shelfExclusions[shelfId] ?? <DocumentId>{});
  @override
  void setShelfExclusion(
    ShelfId shelfId,
    DocumentId documentId,
    bool excluded,
  ) {
    final ids = _shelfExclusions.putIfAbsent(shelfId, () => <DocumentId>{});
    if (excluded) {
      ids.add(documentId);
    } else {
      ids.remove(documentId);
    }
  }

  @override
  Set<DocumentId> documentsOnShelf(ShelfId shelfId) =>
      Set.unmodifiable(_shelfDocuments[shelfId] ?? <DocumentId>{});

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
    if (clean.isEmpty) throw ArgumentError('书架名称不能为空');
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
