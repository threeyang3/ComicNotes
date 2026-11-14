part of 'agent_library_service.dart';

extension _AgentWorkflows on AgentLibraryService {
  _Json _getPreferences(_Json args) {
    _checkLibrary(args);
    return {
      'libraryId': _libraryId,
      'appearance': appPreferences?.value.toJson(),
      'readerDefaults': readerPreferences?.defaults.toJson(),
    };
  }

  _Json _setPreferences(_Json args) {
    _checkLibrary(args);
    final scope = _requiredText(args, 'scope', max: 16);
    final patch = _object(args['patch']);
    if (patch.isEmpty) throw _invalid('Supply at least one preference.');
    void validate(_Json normalized) {
      final invalid = patch.keys.where(
        (key) =>
            !normalized.containsKey(key) ||
            !_samePreference(patch[key], normalized[key]),
      );
      if (invalid.isNotEmpty) {
        throw _invalid('Unsupported or invalid preference: ${invalid.first}.');
      }
    }

    switch (scope) {
      case 'appearance':
        final store = appPreferences;
        if (store == null) throw _missing('appearance_preferences');
        final next = AppPreferences.fromJson({
          ...store.value.toJson(),
          ...patch,
        });
        validate(next.toJson());
        store.applySettings(next);
      case 'reading':
        final store = readerPreferences;
        if (store == null) throw _missing('reading_preferences');
        final next = ReaderPreferences.fromJson({
          ...store.defaults.toJson(),
          ...patch,
        });
        validate(next.toJson());
        store.setDefaults(next);
      default:
        throw _invalid('Choose appearance or reading.');
    }
    return _getPreferences(args);
  }

  bool _samePreference(Object? expected, Object? actual) {
    if (expected is num && actual is num) return expected == actual;
    if (expected is Map<String, Object?> && actual is Map<String, Object?>) {
      return expected.length == actual.length &&
          expected.keys.every(
            (key) =>
                actual.containsKey(key) &&
                _samePreference(expected[key], actual[key]),
          );
    }
    if (expected is List<Object?> && actual is List<Object?>) {
      return expected.length == actual.length &&
          expected.indexed.every(
            (item) => _samePreference(item.$2, actual[item.$1]),
          );
    }
    return expected == actual;
  }

  Future<_Json> _browseSource(_Json args) async {
    _checkLibrary(args);
    final id = SourceId(_requiredText(args, 'sourceId', max: 256));
    final accountId = _requiredText(args, 'accountId', max: 256);
    final account = accounts.all().where((row) => row.id == id).firstOrNull;
    if (account == null || account.accountId != accountId) {
      throw const AgentToolException(
        'account_mismatch',
        'Choose a matching sourceId and accountId from list_sources.',
        statusCode: 409,
      );
    }
    final description = browseSources
        ?.call()
        .where((source) => source.id == id)
        .firstOrNull;
    if (description == null || !_isConnected(account)) {
      throw const AgentToolException(
        'source_unavailable',
        'Connect this source in Manjian.',
        statusCode: 409,
      );
    }
    final source = registry.require(id);
    if (!source.capabilities.browse) {
      throw _invalid('This source does not list directories.');
    }
    final (offset, limit) = _page(args);
    final raw = _text(args, 'directory', max: 4096);
    final locator = raw == null ? description.root : SourceLocator(raw);
    final token = CancellationController();
    try {
      final entries = await const BrowseDirectory()
          .execute(
            SourceBinding(registry, source),
            locator,
            cancellation: token.token,
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              token.cancel();
              throw const AgentToolException(
                'source_timeout',
                'The source took too long to list the folder.',
                statusCode: 503,
              );
            },
          );
      return {
        'sourceId': id.value,
        'accountId': accountId,
        'provider': account.provider,
        'items': [
          for (final item in entries.skip(offset).take(limit))
            {
              'locator': item.locator.value,
              'name': item.name,
              'kind': item.kind.name,
              'size': item.size,
              'modifiedAt': item.modifiedAt?.toUtc().toIso8601String(),
            },
        ],
        'nextOffset': entries.length > offset + limit ? offset + limit : null,
      };
    } on SourceException catch (error) {
      throw AgentToolException(
        'source_${error.kind.name}',
        'Manjian could not list this folder.',
        details: {'retryable': error.retryable},
        statusCode: 409,
      );
    } on ArgumentError {
      throw _invalid('Use a directory locator from browse_source.');
    }
  }

  Future<_Json> _openWorkflow(_Json args) async {
    _checkLibrary(args);
    final workflow =
        _enumArg(args, 'workflow', AgentWorkflow.values) ??
        (throw _invalid('workflow is required.'));
    final dispatch = openWorkflow;
    if (dispatch == null) {
      throw const AgentToolException(
        'ui_not_ready',
        'The Manjian workflow window is unavailable.',
        statusCode: 503,
      );
    }
    if (!workflow.requiresDocument && args.containsKey('documentId')) {
      throw _invalid('This workflow does not take documentId.');
    }
    final id = workflow.requiresDocument ? _document(args).document.id : null;
    await dispatch(workflow, id);
    return {
      'libraryId': _libraryId,
      'workflow': workflow.name,
      'documentId': id?.value,
      'dispatched': true,
    };
  }

  LibraryEntry _document(_Json args) {
    final id = DocumentId(_requiredText(args, 'documentId', max: 256));
    return catalog.browseDocument(id) ?? (throw _missing('document'));
  }

  (int, int) _page(_Json args) => (
    _integer(args, 'offset', min: 0, max: 1000000) ?? 0,
    _integer(args, 'limit', min: 1, max: 100) ?? 30,
  );

  _Json _listShelves(_Json args) {
    _checkLibrary(args);
    return {
      'libraryId': _libraryId,
      'items': [
        for (final shelf in catalog.shelves)
          {
            'shelfId': shelf.id.value,
            'title': shelf.title,
            'sortOrder': shelf.sortOrder,
          },
      ],
    };
  }

  _Json _getDocument(_Json args) {
    _checkLibrary(args);
    final entry = _document(args);
    return {
      'libraryId': _libraryId,
      ..._describe(entry),
      'pageCount': entry.document.pageCount,
      'originalFilename': entry.document.originalFilename,
      'isRead': entry.isRead,
      'progress': _progress(entry.progress),
    };
  }

  _Json? _progress(DocumentProgress? progress) => progress == null
      ? null
      : {
          'pageIndex': progress.pageIndex,
          'pageId': progress.pageId?.value,
          'completed': progress.completed,
          'updatedAt': progress.updatedAt.toUtc().toIso8601String(),
        };

  _Json _listPages(_Json args) {
    _checkLibrary(args);
    final entry = _document(args);
    final (offset, limit) = _page(args);
    final pages = catalog.pagesForDocument(entry.document.id);
    return {
      'libraryId': _libraryId,
      'documentId': entry.document.id.value,
      'pageCount': entry.document.pageCount,
      'items': [
        for (final page in pages.skip(offset).take(limit))
          {'pageId': page.id.value, 'pageIndex': page.pageIndex},
      ],
      'nextOffset': pages.length > offset + limit ? offset + limit : null,
    };
  }

  _Json _setProgress(_Json args) {
    _checkLibrary(args);
    final entry = _document(args);
    final id = entry.document.id;
    final page = _integer(
      args,
      'pageIndex',
      min: 0,
      max: entry.document.pageCount - 1,
    );
    final read = _boolean(args, 'isRead');
    final completed = _boolean(args, 'completed');
    if (page == null && read == null && completed == null) {
      throw _invalid('Supply pageIndex, completed or isRead.');
    }
    if (page != null || completed != null) {
      final previous = entry.progress;
      final index = page ?? previous?.pageIndex;
      if (index == null) {
        throw _invalid('Supply pageIndex for the first progress record.');
      }
      if (!args.containsKey('expectedUpdatedAt') ||
          _text(args, 'expectedUpdatedAt', max: 64) !=
              _progress(previous)?['updatedAt']) {
        throw _stale('Read the current progress before changing it.');
      }
      final pageId = catalog
          .pagesForDocument(id)
          .where((item) => item.pageIndex == index)
          .firstOrNull
          ?.id;
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageIndex: index,
          pageId:
              pageId ??
              (index == previous?.pageIndex ? previous?.pageId : null),
          completed: completed ?? previous?.completed ?? false,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    }
    if (read != null) {
      catalog.setDocumentRead(id, read);
      catalog.organizationDidChange();
    }
    return _getDocument(args);
  }

  _Json _searchNotes(_Json args) {
    _checkLibrary(args);
    final (offset, limit) = _page(args);
    final documentId = _text(args, 'documentId', max: 256);
    final notes = annotations.query(
      AnnotationQuery(
        text: _text(args, 'query', max: 300, allowEmpty: true) ?? '',
        documentIds: documentId == null ? null : [DocumentId(documentId)],
        deletion:
            _enumArg(args, 'deletion', AnnotationDeletion.values) ??
            AnnotationDeletion.active,
        reviewStatus: _enumArg(
          args,
          'reviewStatus',
          AnnotationReviewStatus.values,
        ),
        kinds: [?_enumArg(args, 'kind', AnnotationKind.values)],
        tags: _noteTags(args) ?? const [],
        tagMatch:
            _enumArg(args, 'tagMatch', AnnotationTagMatch.values) ??
            AnnotationTagMatch.all,
        sort:
            _enumArg(args, 'sort', AnnotationSort.values) ??
            AnnotationSort.updatedAt,
        offset: offset,
        limit: limit + 1,
      ),
    );
    return {
      'libraryId': _libraryId,
      'items': [
        for (final note in notes.take(limit))
          {
            ..._describeAnnotation(note),
            'tags': note.tags,
            'reviewStatus': note.reviewStatus.name,
            'deletedAt': note.deletedAt?.toUtc().toIso8601String(),
          },
      ],
      'nextOffset': notes.length > limit ? offset + limit : null,
    };
  }

  Annotation _noteById(AnnotationId id) =>
      annotations
          .query(
            AnnotationQuery(
              annotationIds: [id],
              deletion: AnnotationDeletion.all,
              limit: 1,
            ),
          )
          .firstOrNull ??
      (throw _missing('annotation'));

  String _noteRevision(Annotation note) =>
      sha256.convert(utf8.encode(jsonEncode(note.toJson()))).toString();

  _Json _noteResult(Annotation note) => {
    'libraryId': _libraryId,
    'revision': _noteRevision(note),
    'link': NoteSourceLink.fromAnnotation(note).uri.toString(),
    'annotation': note.toJson(),
  };

  _Json _getNote(_Json args) {
    _checkLibrary(args);
    return _noteResult(
      _noteById(AnnotationId(_requiredText(args, 'annotationId', max: 256))),
    );
  }

  List<String>? _noteTags(_Json args) {
    if (!args.containsKey('tags')) return null;
    return _array(args, 'tags', max: 32).map((tag) {
      if (tag is! String ||
          tag.trim().isEmpty ||
          tag.runes.length > 64 ||
          tag.contains('\u0000')) {
        throw _invalid('Use non-empty tags of at most 64 characters.');
      }
      return tag;
    }).toList();
  }

  _Json _createNote(_Json args) {
    _checkLibrary(args);
    final entry = _document(args);
    final pageId = PageId(_requiredText(args, 'pageId', max: 256));
    final page = catalog
        .pagesForDocument(entry.document.id)
        .where((page) => page.id == pageId)
        .firstOrNull;
    if (page == null) throw _missing('page');
    final kind =
        _enumArg(args, 'kind', AnnotationKind.values) ??
        AnnotationKind.pageNote;
    if (kind == AnnotationKind.region) {
      throw _invalid('Capture images in the reader.');
    }
    final now = DateTime.now().toUtc();
    final note = Annotation(
      id: generateUuidV4(),
      documentId: entry.document.id,
      publicationId: entry.publication.id,
      pageId: pageId,
      pageIndex: page.pageIndex,
      kind: kind,
      title: (_text(args, 'title', max: 300, allowEmpty: true) ?? '').trim(),
      body: (_text(args, 'body', max: 20000, allowEmpty: true) ?? '').trim(),
      tags: _noteTags(args) ?? const [],
      reviewStatus:
          _enumArg(args, 'reviewStatus', AnnotationReviewStatus.values) ??
          AnnotationReviewStatus.inbox,
      source: AnnotationSourceSnapshot(
        seriesId: entry.series.id,
        seriesTitle: entry.series.title,
        publicationTitle: entry.publication.title,
        fingerprint: entry.document.fingerprint,
        format: entry.document.format.name,
      ),
      createdAt: now,
      updatedAt: now,
    );
    annotations.save(note);
    onAnnotationsChanged?.call();
    return _noteResult(note);
  }

  _Json _changeNote(_Json args) {
    _checkLibrary(args);
    final note = _noteById(
      AnnotationId(_requiredText(args, 'annotationId', max: 256)),
    );
    if (_requiredText(args, 'expectedRevision', max: 64) !=
        _noteRevision(note)) {
      throw _stale('The note changed. Read it again before editing.');
    }
    final service = NoteService(annotations);
    final action = _requiredText(args, 'action', max: 16);
    try {
      switch (action) {
        case 'edit':
          if (note.deletedAt != null) {
            throw _stale('Restore the note before editing.');
          }
          service.update(
            note,
            title: _text(args, 'title', max: 300, allowEmpty: true),
            body:
                _text(args, 'body', max: 20000, allowEmpty: true) ?? note.body,
            tags: _noteTags(args) ?? note.tags,
            reviewStatus: _enumArg(
              args,
              'reviewStatus',
              AnnotationReviewStatus.values,
            ),
          );
        case 'trash':
          service.delete(note);
        case 'restore':
          service.restore(note);
        default:
          throw _invalid('Unknown annotation action.');
      }
    } on ArgumentError {
      throw _invalid('Invalid annotation fields.');
    }
    onAnnotationsChanged?.call();
    return _noteResult(_noteById(note.id));
  }

  _Json _saveReview(_Json args) {
    _checkLibrary(args);
    final target = _reviewTarget(args);
    final revision =
        _integer(args, 'expectedRevision', min: 0) ??
        (throw _invalid('expectedRevision is required.'));
    final current = personalReviews.get(target);
    if (current == null) _requireWork(target.kind.name, target.id);
    try {
      if (_boolean(args, 'clear') ?? false) {
        if (args.containsKey('rating') || args.containsKey('comment')) {
          throw _invalid('Supply clear or the updated review fields.');
        }
        personalReviews.clear(target, expectedRevision: revision);
      } else {
        final rawRating = args['rating'];
        if (rawRating != null && rawRating is! num) {
          throw _invalid('Invalid rating.');
        }
        personalReviews.save(
          target,
          rating: args.containsKey('rating')
              ? (rawRating as num?)?.toDouble()
              : current?.rating,
          comment:
              _text(args, 'comment', max: 10000, allowEmpty: true) ??
              current?.comment ??
              '',
          expectedRevision: revision,
        );
      }
    } on ReviewConflictException catch (error) {
      throw _stale(error.message);
    } on FormatException catch (error) {
      throw _invalid(error.message);
    }
    return _getPersonalReview(args);
  }

  void _requireWork(String kind, String id) {
    final table = kind == 'series' ? 'series' : 'publications';
    if (database.select('SELECT 1 FROM $table WHERE id=?', [id]).isEmpty) {
      throw _missing(kind);
    }
  }

  _Json _libraryRemark(_Json args, {required bool write}) {
    _checkLibrary(args);
    final kind = _requiredText(args, 'targetType', max: 32);
    final id = _requiredText(args, 'targetId', max: 256);
    final target = switch (kind) {
      'series' => LibraryRemarkTarget.series(SeriesId(id)),
      'publication' => LibraryRemarkTarget.publication(PublicationId(id)),
      _ => throw _invalid('targetType must be series or publication.'),
    };
    _requireWork(kind, id);
    if (write) {
      try {
        catalog.saveRemark(
          target,
          _text(args, 'text', max: 10000, allowEmpty: true) ??
              (throw _invalid('text is required.')),
          expectedText:
              _text(args, 'expectedText', max: 10000, allowEmpty: true) ??
              (throw _invalid('expectedText is required.')),
        );
      } on StateError catch (error) {
        throw _stale(error.message);
      } on FormatException catch (error) {
        throw _invalid(error.message);
      }
    }
    return {
      'libraryId': _libraryId,
      'targetType': kind,
      'targetId': id,
      'text': catalog.remarkFor(target),
    };
  }

  _Json _fillMangaTagMetadata(_Json args) {
    _checkLibrary(args);
    final series = _series(_requiredText(args, 'seriesId', max: 256));
    final ids = catalog.browseEntries
        .where((entry) => entry.series.id == series.id)
        .map((entry) => entry.document.id)
        .toSet();
    return _startFileJob('fill_mangatag_metadata', (job) async {
      job.total = ids.length;
      job.completed = 0;
      final result = await preparations.fillMangaTagMetadata(
        ids,
        cancellation: job.cancellation.token,
        onProgress: (completed) => job.completed = completed,
      );
      return {
        'updated': result.updated,
        'unchanged': result.unchanged,
        'missing': result.missing,
        'failed': result.failed,
        'cancelled': job.cancellation.token.isCancelled,
      };
    });
  }

  Future<_Json> _getEditorialWithSource(_Json args) async {
    final saved = _getEditorial(args);
    if (_boolean(args, 'includeSourceMetadata') != true) return saved;
    final id = DocumentId(saved['documentId'] as String);
    final fingerprint = (saved['state'] as _Json)['fingerprint'];
    final cancellation = CancellationController();
    final timer = Timer(const Duration(seconds: 35), cancellation.cancel);
    try {
      final open = preparations.openRawCancellable;
      final document = await (open == null
          ? preparations.openRaw(id)
          : open(id, cancellation: cancellation.token));
      try {
        if (document.fingerprint != fingerprint ||
            _getEditorial(args)['revision'] != saved['revision']) {
          throw _stale('The file or editorial data changed during the read.');
        }
        return {
          ...saved,
          'sourceMetadata': {
            for (final field in documentEditorialFields(document).entries)
              if (field.value != null) field.key.name: field.value,
          },
        };
      } finally {
        await document.close();
      }
    } on SourceException {
      throw const AgentToolException(
        'source_metadata_unavailable',
        'Manjian could not open the file or its metadata.',
        statusCode: 409,
      );
    } on ComicDocumentException {
      throw const AgentToolException(
        'source_metadata_unavailable',
        'Manjian could not verify the file and read its metadata.',
        statusCode: 409,
      );
    } finally {
      timer.cancel();
    }
  }

  _Json _getEditorial(_Json args) {
    _checkLibrary(args);
    final id = _document(args).document.id;
    try {
      final state = catalog.editorialState(id);
      final draft = catalog.editorialDraft(id);
      return {
        'libraryId': _libraryId,
        'documentId': id.value,
        'revision': state.revision,
        'state': state.toJson(),
        'content': catalog.editorialContent(id)?.toJson(),
        'draft': draft == null
            ? null
            : {
                'baseRevision': draft.baseRevision,
                'content': draft.content.toJson(),
              },
        'libraryFields': {
          for (final entry in catalog.libraryEditorialFields(id).entries)
            entry.key.name: entry.value,
        },
      };
    } on StateError {
      throw const AgentToolException(
        'unverified_document',
        'Open and verify the document before editing it.',
        statusCode: 409,
      );
    }
  }

  Future<_Json> _searchVolumeMetadata(_Json args) async {
    _checkLibrary(args);
    final entry = _document(args);
    final source =
        _enumArg(args, 'source', OnlineMetadataSource.values) ??
        (throw _invalid('source is required.'));
    final scope =
        _enumArg(args, 'scope', OnlineEditionScope.values) ??
        OnlineEditionScope.current;
    final saved = _getEditorial(args);
    final fields = {
      ...catalog.libraryEditorialFields(entry.document.id),
      if (saved['content'] case final Map<String, Object?> value)
        ...EditorialContent.fromJson(value).metadata,
    };
    final isbn =
        fields[scope == OnlineEditionScope.japanese
            ? EditorialField.japaneseIsbn
            : EditorialField.isbn] ??
        '';
    final title =
        (source == OnlineMetadataSource.taiwanIsbn
            ? null
            : fields[EditorialField.originalTitle]) ??
        entry.series.title;
    final query =
        _text(args, 'query', max: 160) ?? normalizeOnlineIsbn(isbn) ?? title;
    final volume = entry.publication.number;
    final hints = OnlineMetadataHints(
      title: normalizeOnlineIsbn(query) == null ? query : title,
      isbn: isbn,
      searchedIsbn: normalizeOnlineIsbn(query) ?? '',
      volume: volume?.toString() ?? '',
      edition: entry.edition ?? '',
      language: fields[EditorialField.language] ?? '',
      publisher:
          fields[scope == OnlineEditionScope.japanese
              ? EditorialField.japanesePublisher
              : EditorialField.publisher] ??
          '',
    );
    final supplementId = _text(args, 'supplementCandidateId', max: 256);
    final searcher = createMetadataSearcher();
    try {
      final candidates = await searcher.search(source, query, volume: volume);
      final matches = rankOnlineMetadata(candidates, hints, scope: scope);
      return {
        'libraryId': _libraryId,
        'documentId': entry.document.id.value,
        'source': source.name,
        'scope': scope.name,
        'matches': [
          for (final match in matches.take(30))
            await _metadataMatch(searcher, match, scope, supplementId),
        ],
      };
    } on FormatException catch (error) {
      throw _invalid(error.message);
    } on Exception {
      throw const AgentToolException(
        'metadata_unavailable',
        'Could not query this catalogue.',
        statusCode: 503,
      );
    } on StateError {
      throw const AgentToolException(
        'metadata_unavailable',
        'Could not query this catalogue.',
        statusCode: 503,
      );
    } finally {
      searcher.close();
    }
  }

  Future<_Json> _metadataMatch(
    OnlineMetadataSearcher searcher,
    OnlineMetadataMatch match,
    OnlineEditionScope scope,
    String? supplementId,
  ) async {
    final candidate = match.candidate;
    if (candidate.id == supplementId &&
        !match.blocked &&
        searcher is OnlinePublisherLookup) {
      final lookup = searcher as OnlinePublisherLookup;
      if (lookup.supportsPublisher(candidate)) {
        match = match.withPublisherVolume(
          await lookup.supplementPublisher(candidate),
        );
      }
    }
    return {
      'candidateId': candidate.id,
      'title': candidate.title,
      'originalTitle': candidate.originalTitle,
      'author': candidate.author,
      'publisher': candidate.publisher,
      'volume': candidate.volume,
      'isbn': candidate.isbn,
      'language': candidate.language,
      'publicationDate': candidate.publicationDate,
      'url': candidate.url,
      'score': match.score,
      'blocked': match.blocked,
      'exactIsbn': match.exactIsbn,
      'evidence': match.evidence,
      'warnings': match.warnings,
      'proposedFields': {
        if (!match.blocked)
          for (final field in match.proposals(scope).entries)
            field.key.name: field.value,
      },
    };
  }

  _Json _saveEditorial(_Json args) {
    _checkLibrary(args);
    final id = _document(args).document.id;
    final expected = _requiredText(args, 'expectedRevision', max: 64);
    try {
      final draft = catalog.editorialDraft(id);
      if (draft != null) {
        throw _stale(
          'Review the existing editorial draft in Manjian before replacing it.',
        );
      }
      final content = EditorialContent.fromJson(args['content']);
      catalog.saveEditorial(
        id,
        content,
        actor: 'manjian-agent-$_libraryId',
        expectedRevision: expected,
        libraryChanges: _editorialFields(args['libraryChanges']),
        expectedLibraryFields: _editorialFields(args['expectedLibraryFields']),
        resolveConflicts: _boolean(args, 'resolveConflicts') ?? false,
      );
    } on FormatException catch (error) {
      throw _invalid(error.message);
    } on StateError catch (error) {
      throw _stale(error.message);
    }
    return _getEditorial(args);
  }

  Map<EditorialField, String?> _editorialFields(Object? value) => {
    if (value != null)
      for (final entry in _object(value).entries)
        _enumArg({'field': entry.key}, 'field', EditorialField.values)!: _text(
          {entry.key: entry.value},
          entry.key,
          max: 12000,
          allowEmpty: true,
        ),
  };

  _Json _downloads(_Json args) {
    _checkLibrary(args);
    final (offset, limit) = _page(args);
    final items = downloadQueue.items;
    return {
      'libraryId': _libraryId,
      'running': downloadQueue.running,
      'problem': downloadQueue.problem,
      'blockedByReading': downloadQueue.blockedByReading,
      'blockedByAccounts': downloadQueue.blockedByAccounts,
      'items': [
        for (final item in items.skip(offset).take(limit))
          {
            'documentId': item.documentId.value,
            'sourceId': item.sourceId?.value,
            'replicaId': item.sourceReplicaId?.value,
            'position': item.position,
            'state': item.state.name,
            'reason': item.reason,
          },
      ],
      'nextOffset': items.length > offset + limit ? offset + limit : null,
    };
  }

  _Json _manageDownloads(_Json args) {
    _checkLibrary(args);
    final action = _requiredText(args, 'action', max: 32);
    final requested = _text(args, 'replicaId', max: 256);
    final replica = requested == null ? null : DocumentReplicaId(requested);
    try {
      switch (action) {
        case 'enqueue':
          final start = _boolean(args, 'start') ?? true;
          final result = downloadQueue.enqueue(
            _document(args).document.id,
            sourceReplica: replica,
          );
          if (result == DownloadEnqueueResult.added && start) {
            downloadQueue.start();
          }
          return {..._downloads(args), 'result': result.name};
        case 'start':
          downloadQueue.start();
        case 'stop':
          downloadQueue.stop();
        case 'cancelCurrent':
          downloadQueue.cancelCurrent();
        case 'clearFinished':
          downloadQueue.clearFinished();
        case 'retry':
          downloadQueue.retry(_queueDocument(args), sourceReplica: replica);
        case 'remove':
          downloadQueue.remove(_queueDocument(args));
        case 'moveUp':
          downloadQueue.move(_queueDocument(args), -1);
        case 'moveDown':
          downloadQueue.move(_queueDocument(args), 1);
        default:
          throw _invalid('Unknown download action.');
      }
    } on OfflineException catch (error) {
      throw AgentToolException('download_failed', error.code, statusCode: 409);
    }
    return _downloads(args);
  }

  DocumentId _queueDocument(_Json args) {
    final id = DocumentId(_requiredText(args, 'documentId', max: 256));
    if (downloadQueue.itemFor(id) == null) throw _missing('download');
    return id;
  }

  _Json _syncStatus(_Json args) {
    _checkLibrary(args);
    final sync = nutstoreSync;
    return {
      'libraryId': _libraryId,
      'available': sync != null,
      'enabled': sync?.target != null,
      'mode': switch (sync?.target?.incremental) {
        true => 'incremental',
        false => 'compatible',
        null => null,
      },
      'busy': sync?.busy ?? false,
      'lastSuccessfulSyncAt': sync?.lastSuccessfulSyncAt
          ?.toUtc()
          .toIso8601String(),
      'message': sync?.message,
      'noteConflicts': sync?.notes.conflicts.length ?? 0,
      'libraryConflicts': sync?.organizationConflicts.length ?? 0,
    };
  }

  Future<_Json> _syncNow(_Json args) async {
    _checkLibrary(args);
    final sync = nutstoreSync;
    if (sync == null || sync.target == null || sync.busy) {
      throw const AgentToolException(
        'sync_unavailable',
        'Configure Nutstore sync in Manjian and wait for the current operation.',
        statusCode: 409,
      );
    }
    await sync.syncNow();
    return _syncStatus(args);
  }
}

T? _enumArg<T extends Enum>(_Json args, String key, List<T> values) {
  final name = _text(args, key, max: 64);
  if (name == null) return null;
  return values.where((value) => value.name == name).firstOrNull ??
      (throw _invalid('Invalid $key.'));
}
