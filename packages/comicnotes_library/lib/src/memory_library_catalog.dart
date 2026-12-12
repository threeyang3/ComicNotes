import 'package:comicnotes_core/comicnotes_core.dart';

import 'catalog.dart';
import 'library_entry.dart';
import 'library_remarks.dart';
import 'remote_import.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class MemoryLibraryCatalog
    with ShelfBatchOperations
    implements
        LibraryCatalog,
        DocumentChapterCacheStore,
        LibraryRemarksStore,
        LibrarySeriesBatchOperations {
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
      throw StateError(tr('此作品已不在书库中。'));
    }
    if (expectedText != null && expectedText != remarkFor(target)) {
      throw StateError(tr('备注已在其他位置更新，请重新打开后编辑。'));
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
    final seriesId = data.seriesId ?? data.newSeriesId;
    final series =
        (seriesId == null ? null : findSeries(seriesId)) ??
        (data.seriesId == null
            ? Series(
                id: data.newSeriesId ?? SeriesId(generateUuidV4()),
                title: data.newSeriesTitle!.trim(),
              )
            : null);
    if (series == null) throw const RemoteImportException('seriesMissing');
    final publication = data.publicationId == null
        ? null
        : _entries
              .where((entry) => entry.publication.id == data.publicationId)
              .firstOrNull
              ?.publication;
    final entry = data.entry(series, existingPublication: publication);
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
    _entries[index] = old._copyWith(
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
    );
    saveDocumentPages(document.id, pages);
  }

  @override
  void setPreparationError(DocumentId id, String? message) {
    final index = _entries.indexWhere((e) => e.document.id == id);
    if (index < 0 || !_entries[index].document.needsPreparation) return;
    final old = _entries[index];
    final d = old.document;
    _entries[index] = old._copyWith(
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
      documentPages: const [],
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
      entry = entry._copyWith(
        publication: _publicationWithNames(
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
      entry = entry._copyWith(readOverride: readOverride);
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
    if (!available.containsAll(selected)) throw StateError(tr('所选文件已不在书库中'));
    _saveDocumentEditions(selected, edition, manual: true);
  }

  void _saveDocumentEditions(
    Set<DocumentId> ids,
    String? edition, {
    required bool manual,
  }) {
    final update = (label: normalizeDocumentEdition(edition), isManual: manual);
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (!ids.contains(e.document.id) || (!manual && e.editionIsManual)) {
        continue;
      }
      _entries[i] = e._copyWith(edition: update);
    }
  }

  @override
  void saveSeries(Series series) {
    if (series.title.trim().isEmpty) {
      throw ArgumentError('Series title required');
    }
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.series.id == series.id) {
        _entries[i] = e._copyWith(series: series);
      }
    }
  }

  @override
  void savePublicationCover(PublicationId id, Uri? coverUri) {
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      final publication = entry.publication;
      if (publication.id != id) continue;
      _entries[i] = entry._copyWith(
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
      );
    }
  }

  @override
  void savePublicationTitle(PublicationId id, String title) {
    final value = title.trim();
    if (value.isEmpty) throw ArgumentError('请输入卷名');
    if (!_entries.any((entry) => entry.publication.id == id)) {
      throw StateError(tr('此卷已不在书库中'));
    }
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.publication.id == id) {
        _entries[i] = entry._copyWith(
          publication: _publicationWithNames(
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
    Map<PublicationId, PublicationTypeChange> types = const {},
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
        throw StateError(tr('卷名已变化或卷册已移除，请重新打开后再保存。'));
      }
      titles[entry.key] = title;
    }
    for (final entry in fullTitles.entries) {
      final publication = current[entry.key];
      if (publication == null ||
          publication.fullTitle != entry.value.expectedTitle) {
        throw StateError(tr('卷名已变化或卷册已移除，请重新打开后再保存。'));
      }
    }
    for (final entry in types.entries) {
      if (current[entry.key]?.type != entry.value.expectedType) {
        throw StateError(tr('内容类型已变化或卷册已移除，请重新打开后再保存。'));
      }
    }
    for (var index = 0; index < _entries.length; index++) {
      final entry = _entries[index];
      final publication = entry.publication;
      final title = titles[publication.id];
      final fullTitle = fullTitles[publication.id];
      final type = types[publication.id]?.type;
      if (title != null || fullTitle != null || type != null) {
        _entries[index] = entry._copyWith(
          publication: _publicationWithNames(
            publication,
            title ?? publication.title,
            fullTitle == null
                ? publication.fullTitle
                : normalizePublicationFullTitle(fullTitle.title),
            title == null ? publication.hasDisplayTitle : useAsDisplayTitles,
            type: type,
          ),
        );
      }
    }
  }

  static Publication _publicationWithNames(
    Publication publication,
    String title,
    String? fullTitle,
    bool hasDisplayTitle, {
    PublicationType? type,
  }) => Publication(
    id: publication.id,
    seriesId: publication.seriesId,
    title: title,
    fullTitle: fullTitle,
    hasDisplayTitle: hasDisplayTitle,
    type: type ?? publication.type,
    number: publication.number,
    sortOrder: publication.sortOrder,
    releaseDate: publication.releaseDate,
    coverUri: publication.coverUri,
  );

  @override
  void movePublication(PublicationId publicationId, Series target) {
    if (target.title.trim().isEmpty) {
      throw ArgumentError('Series title required');
    }
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.publication.id != publicationId) continue;
      final p = e.publication;
      _entries[i] = e._copyWith(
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
      );
    }
  }

  @override
  void moveSeriesPublications(
    SeriesId source,
    SeriesId target,
    Iterable<PublicationId> publications, {
    bool merge = false,
  }) {
    final ids = publications.toSet();
    if (source == target || ids.isEmpty) {
      throw ArgumentError(tr('请选择另一个系列和至少一卷。'));
    }
    final sourceIds = {
      for (final entry in _entries)
        if (entry.series.id == source) entry.publication.id,
    };
    if (!sourceIds.containsAll(ids) ||
        _entries.any(
          (entry) =>
              entry.series.id != source && ids.contains(entry.publication.id),
        ) ||
        (merge && sourceIds.length != ids.length)) {
      throw StateError(tr('源系列的卷册已变化，请重新选择。'));
    }
    final destination = findSeries(target);
    if (destination == null) throw StateError(tr('目标系列已不在书库，请重新选择。'));
    for (final id in ids) {
      movePublication(id, destination);
    }
    if (merge) {
      for (final members in _shelfMembers.values) {
        if (members.remove(source)) members.add(target);
      }
      if (_wantToReadSeriesIds.remove(source)) _wantToReadSeriesIds.add(target);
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
    _entries[index] = _entries[index]._copyWith(progress: progress);
  }

  @override
  void setDocumentRead(DocumentId id, bool isRead) {
    for (var index = 0; index < _entries.length; index++) {
      final entry = _entries[index];
      if (entry.document.id == id) {
        _entries[index] = entry._copyWith(readOverride: isRead);
      }
    }
  }

  @override
  void setSeriesDocumentsRead(
    SeriesId seriesId,
    Iterable<DocumentId> ids,
    bool isRead,
  ) {
    final selected = ids.toSet();
    final current = {
      for (final entry in _entries)
        if (entry.series.id == seriesId) entry.document.id,
    };
    if (!current.containsAll(selected)) {
      throw StateError(tr('所选文件已离开当前系列，请重新选择。'));
    }
    for (final id in selected) {
      setDocumentRead(id, isRead);
    }
  }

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

  @override
  Set<ShelfId> shelfIdsForSeries(SeriesId seriesId) => {
    for (final shelf in _shelves)
      if (_shelfMembers[shelf.id]?.contains(seriesId) ?? false) shelf.id,
  };

  @override
  DocumentShelfMembership shelfMembershipForDocument(
    DocumentId documentId, {
    Set<SeriesId> excludedSeries = const {},
  }) {
    final series = {
      for (final entry in _entries)
        if (entry.document.id == documentId &&
            !excludedSeries.contains(entry.series.id))
          entry.series.id,
    };
    if (series.isEmpty) return const DocumentShelfMembership.unavailable();
    final direct = <ShelfId>{};
    final inherited = <ShelfId>{};
    for (final shelf in _shelves) {
      final id = shelf.id;
      if (_shelfExclusions[id]?.contains(documentId) ?? false) continue;
      if (_shelfDocuments[id]?.contains(documentId) ?? false) direct.add(id);
      if (_shelfMembers[id]?.any(series.contains) ?? false) inherited.add(id);
    }
    return DocumentShelfMembership(direct: direct, inherited: inherited);
  }
}

extension on LibraryEntry {
  LibraryEntry _copyWith({
    Series? series,
    Publication? publication,
    Document? document,
    List<DocumentPage>? documentPages,
    DocumentReplica? replica,
    DocumentProgress? progress,
    bool? readOverride,
    ({String? label, bool isManual})? edition,
  }) => LibraryEntry(
    series: series ?? this.series,
    publication: publication ?? this.publication,
    document: document ?? this.document,
    documentPages: documentPages ?? this.documentPages,
    replica: replica ?? this.replica,
    progress: progress ?? this.progress,
    readOverride: readOverride ?? this.readOverride,
    edition: edition == null ? this.edition : edition.label,
    editionIsManual: edition?.isManual ?? editionIsManual,
    editionPublisher: editionPublisher,
    originLocations: originLocations,
    isSyncedOnly: isSyncedOnly,
    baiduUpload: baiduUpload,
  );
}
