part of 'cloud_library.dart';

_Scope _readScope(SqliteLibraryCatalog catalog, Set<SeriesId> hidden) {
  final all = catalog.exportLibraryEntries(includeSynced: true).toList();
  final blocked = {
    for (final e in all)
      if (hidden.contains(e.series.id)) e.document.id,
  };
  final books = all.where((e) => !blocked.contains(e.document.id)).toList();
  return _Scope(
    books,
    {
      for (final s in catalog.readSeriesMetadata(includeCatalogOnly: false))
        if (!hidden.contains(s.id)) s.id.value,
    },
    {
      for (final e in books) e.publication.id.value,
      for (final p in catalog.readPublicationsWithoutDocuments(
        includeCatalogOnly: false,
      ))
        if (!hidden.contains(p.seriesId)) p.id.value,
    },
  );
}

// The worker's disposable catalog owns no accounts, native handles from
// the UI connection or long-lived lock on the device library.
typedef _StageInput = ({
  String writer,
  OrganizationCoverAssets covers,
  LibraryMergeSource? source,
  Set<SeriesId> hidden,
});
typedef _CatalogProjection = ({
  _Scope scope,
  _Chunk prefix,
  Set<String> covers,
  Map<String, String?> files,
});
typedef _StagedImport = ({
  StagedLibrary rows,
  String writer,
  _CatalogProjection projection,
  _Scope previous,
  _Binding binding,
  Set<String> incomingDocs,
  Set<String> incomingSeries,
  Set<String> removed,
});

_StagedImport? _stageIncoming(
  _StageInput? input,
  _Json data,
  List<LibraryEntry> entries,
) {
  if (input == null) return null;
  final docs = entries.map((e) => e.document.id.value).toSet();
  final removed = decodeLibraryDeletions(
    data['removed'],
  ).map((id) => id.value).toSet();
  if (input.source == null) {
    final active = entries.where((e) => !removed.contains(e.document.id.value));
    if (active.take(256).length < 256) return null;
  }
  final history = _readHistory(data, docs);
  final journals = StagedOrganizationJournals();
  late _Binding binding;
  late _Scope previous;
  late Set<String> incomingSeries;

  _CatalogProjection prepare(SqliteLibraryCatalog staged) {
    removed.addAll(
      staged.exportLibraryDeletions().map((e) => e.value).where(docs.contains),
    );
    final books = entries
        .where((e) => !removed.contains(e.document.id.value))
        .toList();
    if (books.any(
      (e) => e.originLocations.isNotEmpty || e.baiduUpload != null,
    )) {
      throw const FormatException('Unexpected source');
    }
    final extra = _Extras(data['extras'] as _Json?, docs, removed);
    // Only deletion processing needs isSyncedOnly and local availability.
    final hidden = {for (final id in input.hidden) id.value};
    final scope = removed.isEmpty
        ? _accountScope(staged.readAccountRows(), hidden, const {})
        : _readScope(staged, input.hidden);
    incomingSeries = {for (final book in books) book.series.id.value};
    previous = scope.compact();
    _checkHidden(staged, input.hidden, books, docs);
    final files = <String, String?>{};
    String? encode(String value) => value.startsWith('file:')
        ? files.putIfAbsent(value, () => input.covers.encode(value))
        : input.covers.encode(value);
    final ids = _Identities(staged);
    binding = ids.bindPeer(scope, books);
    final result = _mergeCatalog(
      catalog: staged,
      journal: staged.organization,
      raw: data,
      books: books,
      scope: scope,
      hidden: input.hidden,
      removed: removed,
      ids: ids,
      extra: extra,
      history: history,
      writer: input.writer,
      encodeCover: encode,
      decodeCover: input.covers.decode,
      journals: journals,
    )!;
    final part = _encodeCatalog((
      path: null,
      writer: input.writer,
      rows: staged.readAccountRows(),
      hidden: hidden,
      removed: removed,
      wire: ids._wire,
    ));
    final project = _ProjectFields(part.scope, ids._wire);
    final organization = project.organization(result.organization);
    final remarks = project.remarks(result.remarks);
    return (
      scope: part.scope,
      prefix: _Chunk.join([part.chunk, organization.chunk, remarks]),
      covers: organization.covers,
      files: files,
    );
  }

  final _CatalogProjection projection;
  final StagedLibrary rows;
  if (input.source case final source?) {
    final plan = source.prepare(prepare, journals: journals);
    if (plan == null) throw const CloudApiException('libraryConflict');
    projection = plan.result;
    rows = plan.changes;
  } else {
    final db = sqlite3.openInMemory();
    SqliteLibraryCatalog? staged;
    try {
      staged = SqliteLibraryCatalog(db);
      projection = prepare(staged);
      rows = StagedLibrary.capture(staged, journals: journals);
    } finally {
      if (staged == null) {
        db.dispose();
      } else {
        staged.close();
      }
    }
  }
  data.remove('history');
  // Configs, chapter directories and page proofs are still needed by the
  // owner. The worker already validated and merged replica references.
  if (data['extras'] case final _Json extra) {
    extra['references'] = const [];
    extra['moves'] = const [];
  }
  return (
    rows: rows,
    writer: input.writer,
    projection: projection,
    previous: previous,
    incomingDocs: docs,
    incomingSeries: incomingSeries,
    binding: binding,
    removed: removed,
  );
}

List<DocumentProgress> _readHistory(_Json raw, Set<String> incomingDocs) {
  final history = <DocumentProgress>[];
  for (final row
      in raw.containsKey('history') ? raw['history'] as List : const []) {
    if (row
        case [
          final String id,
          final int page,
          final bool completed,
          final int date,
        ]
        when page >= 0 &&
            page < 10000000 &&
            date > 0 &&
            date <=
                DateTime.now()
                    .add(const Duration(minutes: 5))
                    .microsecondsSinceEpoch &&
            incomingDocs.contains(id)) {
      history.add(
        DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: page,
          completed: completed,
          updatedAt: DateTime.fromMicrosecondsSinceEpoch(date, isUtc: true),
        ),
      );
    } else {
      throw const FormatException('Invalid history');
    }
  }
  return history;
}

void _mergeProgress(
  SqliteLibraryCatalog catalog,
  List<DocumentProgress> history,
  Set<String> removed,
  Map<String, String> aliases,
) {
  if (history.isEmpty) return;
  ProgressSyncValue value(DocumentProgress row) => (
    pageIndex: row.pageIndex,
    completed: row.completed,
    updatedAt: row.updatedAt,
  );
  final local = {
    for (final row in catalog.readDocumentProgress())
      row.progress.documentId.value: value(row.progress),
  };
  for (final item in history) {
    if (removed.contains(item.documentId.value)) continue;
    final id = aliases[item.documentId.value] ?? item.documentId.value;
    final before = local[id], incoming = value(item);
    if (before != null &&
        compareReadingProgressForSync(incoming, before) <= 0) {
      continue;
    }
    catalog.updateProgress(
      DocumentProgress(
        documentId: DocumentId(id),
        pageIndex: item.pageIndex,
        completed: item.completed,
        updatedAt: item.updatedAt,
      ),
    );
    // Another incoming document can resolve to the same local edition.
    local[id] = incoming;
  }
}

// Use the same ID checks, field filtering and conflict policy when staging
// a fresh library as when merging into an existing one.
({OrganizationSnapshot organization, OrganizationSnapshot remarks})?
_mergeCatalog({
  required SqliteLibraryCatalog catalog,
  required SqliteLibraryOrganization journal,
  required _Json raw,
  required List<LibraryEntry> books,
  required _Scope scope,
  required Set<SeriesId> hidden,
  required Set<String> removed,
  required _Identities ids,
  required _Extras extra,
  required List<DocumentProgress> history,
  required String writer,
  required OrganizationCoverEncoder encodeCover,
  required OrganizationCoverDecoder decodeCover,
  StagedOrganizationJournals? journals,
}) {
  final org = raw.remove('organization') as OrganizationSnapshot;
  final remarks = raw.remove('remarks') as OrganizationSnapshot;
  return catalog.commitOrganizationChanges(() {
    final memos = catalog.remarkOrganization;
    PreparedOrganizationMerge? prepare(SqliteLibraryOrganization store) {
      if (journals != null) {
        return store.prepareMerge(writer, encodeCover: encodeCover);
      }
      store.capture(writer, encodeCover: encodeCover);
      return null;
    }

    final pending = prepare(journal);
    final notesPending = prepare(memos);
    // Only retire cloud mirrors. A peer never removes a local source.
    final mirrors = scope.books.where(
      (b) => b.isSyncedOnly && removed.contains(b.document.id.value),
    );
    catalog.mergeLibraryDeletions(mirrors.map((b) => b.document.id).toList());
    catalog.mergeLibraryEntries(books, portableReferences: extra.byDocument);
    final aliases = catalog.organizationDocumentAliases();
    final excluded = catalog.rejectedOrganizationDocuments(books, aliases);
    final allowed = catalog.accountMembership(hidden, const {});
    if (excluded.isNotEmpty ||
        books.any(
          (b) => !allowed.documents.contains(
            aliases[b.document.id.value] ?? b.document.id.value,
          ),
        )) {
      throw const CloudApiException('libraryConflict');
    }
    final target = _Scope(
      [...scope.books, ...books],
      {
        ...allowed.series,
        ...books.map((e) => e.series.id.value),
        ...org.seriesCreationTimes.keys.where(
          (id) => !hidden.contains(SeriesId(id)),
        ),
      },
      {
        ...allowed.publications,
        ...books.map((e) => e.publication.id.value),
        for (final e in org.publicationSeries.entries)
          if (!hidden.contains(SeriesId(e.value))) e.key,
      },
    );
    final filtered = target.fields(org);
    if (hidden.any(
      (id) =>
          org.seriesCreationTimes.containsKey(id.value) ||
          org.publicationSeries.containsValue(id.value),
    )) {
      throw const CloudApiException('libraryPrivate');
    }

    final fields = [
      catalog.remapOrganizationIdentities(ids.mapFields(filtered)),
    ];
    final notes = [ids.mapFields(target.fields(remarks))];
    final ({OrganizationSnapshot organization, OrganizationSnapshot remarks})?
    result;
    if (journals != null) {
      result = (
        organization: journal.mergeAndCapture(
          fields,
          prepared: pending,
          journals: journals,
          device: writer,
          encodeCover: encodeCover,
          decodeCover: decodeCover,
          documentAliases: aliases,
          retiredDocuments: removed,
        ),
        remarks: memos.mergeAndCapture(
          notes,
          prepared: notesPending,
          journals: journals,
          device: writer,
          encodeCover: encodeCover,
          decodeCover: decodeCover,
        ),
      );
    } else {
      journal.merge(
        fields,
        encodeCover: encodeCover,
        decodeCover: decodeCover,
        documentAliases: aliases,
        retiredDocuments: removed,
        countChanges: false,
      );
      memos.merge(
        notes,
        encodeCover: encodeCover,
        decodeCover: decodeCover,
        countChanges: false,
      );
      result = null;
    }
    catalog.mergeRemoteRelocations(extra.moves);
    catalog.mergeRemoteReferences(extra.references);
    _mergeProgress(catalog, history, removed, aliases);
    return result;
  });
}

void _checkHidden(
  SqliteLibraryCatalog catalog,
  Set<SeriesId> hidden,
  List<LibraryEntry> books,
  Set<String> incomingDocs,
) {
  if (hidden.isEmpty) return;
  final fingerprints = {
    for (final b in books)
      if (b.document.fingerprint != null) b.document.fingerprint,
  };
  if (books.any((e) => hidden.contains(e.series.id)) ||
      catalog
          .exportLibraryEntries(includeSynced: true)
          .any(
            (e) =>
                hidden.contains(e.series.id) &&
                (incomingDocs.contains(e.document.id.value) ||
                    fingerprints.contains(e.document.fingerprint)),
          )) {
    throw const CloudApiException('libraryPrivate');
  }
}
