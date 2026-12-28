part of 'cloud_library.dart';

typedef _Peer = ({int revision, String payload, bool canPatch});
typedef _Stamp = ({
  LibrarySyncRevision database,
  Object study,
  String scope,
  String web,
  String settings,
});
typedef _Base = ({
  _Chunk prefix,
  _Scope scope,
  _Identities ids,
  Set<String> covers,
  Map<String, String?> files,
  Set<String> removed,
});
typedef _Proofs = Map<String, List<List<Object>>>;
typedef _PreparedLibrary = ({
  _Base base,
  _Frame frame,
  LibraryPatch? splice,
  _Stamp stamp,
  _Proofs proofs,
});

// The checkpoint is tied to this open catalog, service and login session.
// Never use it after a restart or a failed compare-and-swap.
final class _Checkpoint {
  _Checkpoint(
    this.api,
    this.session,
    this.revision,
    this.base,
    this.frame,
    this.proofs,
    this.stamp,
  );
  final CloudApi api;
  final String session;
  final int revision;
  final _Base base;
  final _Frame frame;
  final _Proofs proofs;
  final _Stamp stamp;
}

Future<_Peer> _readPeer(CloudApi api, String token, _Checkpoint? last) async {
  if (api is IncrementalLibraryApi) {
    final frame = last?.frame;
    final remote = await api.readLibrarySince(
      token,
      last?.revision,
      basePayload: frame?.payload,
      prefixLength: frame == null || frame.prefixDigest == null
          ? null
          : last!.base.prefix.bytes.length ~/ 3 * 4,
      prefixDigest: frame?.prefixDigest,
    );
    if (remote.payload == null &&
        (last == null ||
            remote.revision != last.revision ||
            !remote.canPatch)) {
      throw const CloudApiException('libraryConflict');
    }
    return (
      revision: remote.revision,
      payload: remote.payload ?? last!.frame.payload,
      canPatch: remote.canPatch,
    );
  }
  final remote = await api.readLibrary(token);
  return (revision: remote.revision, payload: remote.payload, canPatch: false);
}

bool _filesUnchanged(
  ({OrganizationCoverAssets covers, Map<String, String?> files}) input,
) => input.files.entries.every((e) => input.covers.encode(e.key) == e.value);

extension _LibraryDelta on CloudLibrary {
  LibrarySyncRevision get _revision =>
      catalog.librarySyncRevision ??
      (throw const CloudApiException('libraryUnavailable'));

  String _scopeDigest() => _digest([
    privacy.hiddenSeriesIds.map((id) => id.value).toList()..sort(),
    if (accounts case final store?) ...[
      exportSourceSyncConfigs(store),
      for (final account in store.all())
        [
          account.id.value,
          account.provider,
          account.accountId,
          registry?.contains(account.id),
        ],
    ],
  ]);

  _Stamp _stamp(_Scope scope, Object webRows, EpubStudySyncData data) {
    final version = _revision;
    final inputs = _scopeDigest();
    final settings = _digest(_settings(scope.series));
    if (version != _revision) throw const CloudApiException('libraryConflict');
    return (
      database: version,
      scope: inputs,
      study: data.syncVersionToken,
      web: _digest(webRows),
      settings: settings,
    );
  }

  Set<String>? _dirty(_Stamp stamp, _Stamp prior) {
    final changes = stamp.database.changesSince(prior.database);
    if (changes == null || stamp.scope != prior.scope) return null;
    return {
      for (final section in changes) section.name,
      if (stamp.study != prior.study) 'reading',
      if (stamp.settings != prior.settings) 'settings',
      if (stamp.web != prior.web) 'web',
    };
  }

  // Never hold a transaction across an await. A structural change invalidates
  // both the selected library and the IDs used to translate annotations.
  void _checkStructure(LibrarySyncRevision version) {
    if (_revision.changesSince(version) == null) {
      throw const CloudApiException('libraryConflict');
    }
  }

  Future<_CatalogProjection> _projectCatalog(
    _Identities ids,
    Set<String> removed,
    VoidCallback guard,
  ) async {
    final version = _revision;
    final path = catalog.librarySyncFile;
    final writer = personal.store.writerId;
    final books = await compute(_encodeCatalog, (
      path: path,
      writer: writer,
      rows: path == null ? catalog.readAccountRows() : null,
      hidden: {for (final id in privacy.hiddenSeriesIds) id.value},
      removed: removed,
      wire: ids._wire,
    ), debugLabel: 'Encode account catalog');
    guard();
    _checkStructure(version);
    final projection = _ProjectFields(books.scope, ids._wire);
    final [organization, remarks] = await Future.wait([
      catalog.organization.prepareCapture(
        writer,
        encodeCover: covers.encode,
        project: projection.organization,
      ),
      catalog.remarkOrganization.prepareCapture(
        writer,
        encodeCover: covers.encode,
        project: projection.remarks,
      ),
    ]);
    guard();
    _checkStructure(version);
    final projected =
        organization.projection as ({_Chunk chunk, Set<String> covers});
    catalog.commitOrganizationChanges(() {
      catalog.organization.commitCapture(organization);
      catalog.remarkOrganization.commitCapture(remarks);
    }, notify: false);

    return (
      scope: books.scope,
      prefix: _Chunk.join([
        books.chunk,
        projected.chunk,
        remarks.projection as _Chunk,
      ]),
      covers: projected.covers,
      files: {...organization.files, ...remarks.files},
    );
  }

  Future<_Base> _captureBase(
    _Identities ids,
    Set<String> removed,
    VoidCallback guard,
    _CatalogProjection? staged,
  ) async {
    final version = _revision;
    final source = staged ?? await _projectCatalog(ids, removed, guard);
    guard();
    final scopeDigest = _scopeDigest();
    final extra = _extras(source.scope);
    ids.translateExtras(extra);
    final now = _revision;
    if (now.external != version.external) {
      throw const CloudApiException('libraryConflict');
    }
    final extraChunk = await compute(_extraPrefix, extra);
    guard();
    _checkStructure(now);
    if (scopeDigest != _scopeDigest()) {
      throw const CloudApiException('libraryConflict');
    }
    return (
      scope: source.scope,
      ids: ids,
      removed: removed,
      prefix: _Chunk.join([source.prefix, extraChunk]),
      covers: source.covers,
      files: source.files,
    );
  }

  Future<_Json?> _opdsSection(OpdsSync opds, VoidCallback guard) async {
    final version = _revision;
    final snapshot = await opds.snapshot(account: true);
    guard();
    if (version != _revision) {
      throw const CloudApiException('libraryConflict');
    }
    return snapshot;
  }

  bool _changedOpdsJournals(Set<String> dirty) =>
      dirty.any(const {'history', 'notes', 'personal'}.contains);

  Future<_PreparedLibrary> _prepareExchange(
    _Checkpoint? last,
    _Peer peer,
    WebComicStore web,
    EpubStudySyncData data,
    VoidCallback guard, {
    required bool useLocalSettings,
    required String? previousSettings,
  }) async {
    lastEncodedSections = const {};
    final same =
        last != null &&
        last.revision == peer.revision &&
        last.frame.payload == peer.payload;
    var reuse =
        last != null &&
        (last.base.files.isEmpty ||
            await compute(_filesUnchanged, (
              covers: covers,
              files: last.base.files,
            )));
    guard();
    final opds = OpdsSync(
      catalog,
      notes,
      personal,
      hidden: privacy.hiddenSeriesIds,
    );
    final hasOpds =
        opds.hasData || (last?.frame.sections.containsKey('opds') ?? false);
    if (reuse) {
      final rows = web.accountRows();
      final stamp = _stamp(last.base.scope, rows, data);
      final dirty = _dirty(stamp, last.stamp);
      if (same && dirty != null && dirty.isEmpty) {
        return (
          base: last.base,
          stamp: stamp,
          frame: last.frame,
          proofs: last.proofs,
          splice: null,
        );
      }
      reuse = dirty != null;
      if (same && dirty != null) {
        // OPDS shares these journals with local books. Check the last
        // acknowledged OPDS records too, without rebuilding the book prefix.
        final checkOpds = hasOpds && _changedOpdsJournals(dirty);
        final parts = <String, _Chunk>{
          if (checkOpds) 'opds': ?last.frame.sections['opds'],
          for (final key in dirty) key: last.frame.sections[key]!,
          if (dirty.contains('personal') || dirty.contains('notes'))
            'pages': last.frame.sections['pages']!,
        };
        final cached = await compute(_cachedSections, parts);
        guard();
        _checkStructure(stamp.database);
        _checkpoint = null;
        await _merge(
          cached,
          web,
          data,
          useLocalSettings ||
              (previousSettings != null &&
                  previousSettings !=
                      _digest(_settings(last.base.scope.series))),
          guard,
          last.base.removed,
          last.base.ids,
          const [],
          last.base.scope,
          delta: true,
          partial: true,
        );
        guard();
        if (cached['opds'] case final _Json section) {
          await opds.merge(section, account: true, guard: guard);
          guard();
          if (_revision.changesSince(stamp.database) == null) {
            throw const _StaleProjection();
          }
        }
        final outgoingOpds = checkOpds ? await _opdsSection(opds, guard) : null;
        guard();
        final currentRows = web.accountRows();
        final current = _stamp(last.base.scope, currentRows, data);
        final changed = _dirty(current, last.stamp);
        if (changed == null || !dirty.containsAll(changed)) {
          throw const CloudApiException('libraryConflict');
        }
        return _publishSections(
          last.base,
          peer,
          currentRows,
          data,
          current,
          dirty,
          guard,
          last,
          opds: outgoingOpds,
          legacyDigest: last.frame.legacyDigest,
        );
      }
    }

    _StageInput? stage;
    if (peer.payload.isNotEmpty) {
      final writer = personal.store.writerId;
      final hidden = privacy.hiddenSeriesIds;
      final source = LibraryMergeSource.forCatalog(catalog, writer);
      if (source != null ||
          (!reuse && hidden.isEmpty && StagedLibrary.canApply(catalog))) {
        stage = (
          writer: writer,
          covers: covers,
          source: source,
          hidden: hidden.toSet(),
        );
      }
    }
    final candidate = stage == null ? null : _revision;
    final incoming = peer.payload.isEmpty
        ? null
        : await compute(_decodeIncoming, (
            payload: peer.payload,
            stage: stage,
            prefix: reuse ? last?.base.prefix : null,
            previous: reuse ? last?.frame.sections : null,
          ), debugLabel: 'Decode account library');
    guard();
    if (incoming?.staged != null) _checkStructure(candidate!);
    _CatalogProjection? projected;
    final delta = incoming != null && incoming.books == null;
    final base = delta ? last!.base : null;
    final changing = incoming?.changes;
    final startingVersion = _revision;
    final ids = base?.ids ?? _Identities(catalog, incoming?.staged?.binding);
    final allBooks = incoming?.books ?? const <LibraryEntry>[];
    final removed =
        base?.removed ??
        incoming?.staged?.removed ??
        <String>{
          if (incoming != null)
            ...decodeLibraryDeletions(
              incoming.raw['removed'],
            ).map((id) => id.value),
          if (incoming != null)
            ...catalog
                .exportLibraryDeletions()
                .map((id) => id.value)
                .toSet()
                .intersection(allBooks.map((e) => e.document.id.value).toSet()),
        };
    // From here on the previous bindings may be mutated during a merge.
    _checkpoint = null;
    if (base == null) fullExchanges++;
    if (incoming != null) {
      // The ordinary merge discards unchanged delta sections. A local edit
      // on an older clock still has to compete with these OPDS records.
      var section = incoming.raw.remove('opds') as _Json?;
      final scope =
          base?.scope ??
          incoming.staged?.previous ??
          _readScope(catalog, privacy.hiddenSeriesIds);
      if (base != null) {
        final local = _dirty(
          _stamp(scope, web.accountRows(), data),
          last!.stamp,
        );
        if (local == null) throw const CloudApiException('libraryConflict');
        changing!.addAll(local);
        if (!_changedOpdsJournals(changing)) section = null;
      }
      final edited =
          previousSettings != null &&
          _digest(_settings(scope.series)) != previousSettings;
      projected = await _merge(
        incoming.raw,
        web,
        data,
        useLocalSettings || edited,
        guard,
        removed,
        ids,
        allBooks,
        scope,
        delta: delta,
        staged: incoming.staged,
        before: startingVersion,
        changing: changing,
      );
      guard();
      if (section != null) {
        if (await opds.merge(section, account: true, guard: guard)) {
          projected = null;
        }
        guard();
        if (base != null && _revision.changesSince(startingVersion) == null) {
          throw const _StaleProjection();
        }
      }
    }
    final prepared = base ?? await _captureBase(ids, removed, guard, projected);
    final outgoingOpds = opds.hasData ? await _opdsSection(opds, guard) : null;
    guard();
    final rows = web.accountRows();
    final stamp = _stamp(prepared.scope, rows, data);
    if (base != null) {
      final local = _dirty(stamp, last!.stamp);
      if (local == null || !changing!.containsAll(local)) {
        throw const CloudApiException('libraryConflict');
      }
    }
    return _publishSections(
      prepared,
      peer,
      rows,
      data,
      stamp,
      changing ?? _sections.toSet(),
      guard,
      delta ? last : null,
      opds: outgoingOpds,
      // When re-reading our own last acknowledged frame we know whether
      // the peer used an alternative encoding. Its digest is still valid.
      compareLegacy: !same && incoming?.compareLegacy == true,
      legacyDigest: same ? last.frame.legacyDigest : null,
    );
  }

  Future<_PreparedLibrary> _publishSections(
    _Base base,
    _Peer peer,
    List webRows,
    EpubStudySyncData data,
    _Stamp stamp,
    Set<String> dirty,
    VoidCallback guard,
    _Checkpoint? last, {
    _Json? opds,
    bool compareLegacy = false,
    String? legacyDigest,
  }) async {
    final scope = base.scope;
    final wire = <String, dynamic>{'opds': ?opds};
    final proofs = <String, List<List<Object>>>{...?last?.proofs};
    final ids = base.ids;
    ids.clearLookups();
    for (final key in dirty) {
      final row = <String, dynamic>{
        key: switch (key) {
          'history' => [
            for (final row in catalog.readDocumentProgress(
              includeCatalogDocuments: false,
            ))
              if (scope.documents.contains(row.progress.documentId.value))
                [
                  row.progress.documentId.value,
                  row.progress.pageIndex,
                  row.progress.completed,
                  row.progress.updatedAt.microsecondsSinceEpoch,
                ],
          ],
          'personal' => {
            'format': 'manjian-personal-data',
            'version': 1,
            'records': [
              for (final v in personal.store.exportVersions().where(
                scope.personal,
              ))
                v.toJson(),
            ],
          },
          'notes' =>
            notes
                .textSnapshot(
                  documents: scope.documents,
                  publications: scope.publications,
                  series: scope.series,
                )
                .toJson(),
          'reading' => _readingRows(data, scope),
          'settings' => _settings(scope.series),
          'web' => webRows,
          _ => throw StateError('Unknown section'),
        },
      };
      final pages = ids.translateOutgoing(row, scope);
      if (key == 'notes' || key == 'personal') proofs[key] = pages;
      wire.addAll(row);
    }

    if (dirty.contains('notes') || dirty.contains('personal')) {
      final all = {
        for (final list in proofs.values)
          for (final row in list) (row[0], row[1]): row,
      };
      wire['pages'] = all.values.toList()
        ..sort((a, b) => _compare(a[0], a[1], b[0], b[1]));
    }
    if (stamp.database != _revision) {
      throw const CloudApiException('libraryConflict');
    }
    lastEncodedSections = Set.unmodifiable({
      ...dirty,
      if (opds != null) 'opds',
    });
    if (last != null) incrementalExchanges++;
    ids.clearLookups();
    final encoded = await compute(_encodeChanges, (
      prefixDigest: last?.frame.prefixDigest,
      compareLegacy: compareLegacy,
      legacyDigest: legacyDigest,
      prefix: base.prefix,
      previous: last?.frame.sections ?? <String, _Chunk>{},
      changes: wire,
      peer: peer.payload,
      canPatch: peer.canPatch,
    ), debugLabel: 'Encode library changes');
    guard();
    _checkStructure(stamp.database);
    if (stamp.scope != _scopeDigest()) {
      throw const CloudApiException('libraryConflict');
    }
    return (
      base: base,
      frame: encoded.frame,
      proofs: proofs,
      stamp: stamp,
      splice: encoded.splice,
    );
  }

  _Json _readingRows(EpubStudySyncData data, _Scope scope) {
    final reading = jsonDecode(data.encode()) as _Json;
    (reading['records'] as List).removeWhere(
      (r) => !scope.documents.contains(
        ReadingDataVersion.fromJson(r).identity.documentId,
      ),
    );
    return reading;
  }
}
