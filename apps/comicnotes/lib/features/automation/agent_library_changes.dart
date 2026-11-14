part of 'agent_library_service.dart';

extension _AgentLibraryChanges on AgentLibraryService {
  _Json _previewChanges(_Json args) {
    final input = _array(args, 'changes', max: 100);
    if (input.isEmpty) throw _invalid('Provide at least one change.');
    final changes = input.map(_object).map(_normalizeChange).toList();
    final scopes = _changeScopes(changes);
    final before = _capture(scopes);
    late final List<Object?> after;
    try {
      catalog.commitOrganizationChanges(() {
        for (final change in changes) {
          _applyChange(change);
        }
        after = _capture(scopes);
        throw const _PreviewRollback();
      }, notify: false);
    } on _PreviewRollback {
      // Preview executes the same validated patches on a rolled-back savepoint.
    }
    final plan = {'changes': changes, 'before': before};
    final id = _savePlan('metadata', plan);
    return {
      'planId': id,
      'libraryId': _libraryId,
      'changes': changes,
      'revision': _digest(before),
      'changed': _digest(before) != _digest(after),
    };
  }

  _Json _previewVolumeNames(_Json args) {
    _checkLibrary(args);
    final ids = _fileArguments(args, 'documentIds', 100);
    final rule = args['numberFormat'] == null
        ? null
        : _object(args['numberFormat']);
    final prefix = rule == null
        ? null
        : _text(rule, 'prefix', max: 64, allowEmpty: true) ?? '第 ';
    final suffix = rule == null
        ? null
        : _text(rule, 'suffix', max: 64, allowEmpty: true) ?? ' 卷';
    final digits = rule == null
        ? 1
        : _integer(rule, 'digits', min: 1, max: 6) ?? 1;
    final seen = <PublicationId>{};
    final items = <_Json>[];
    final changes = <_Json>[];
    for (final id in ids) {
      final entry = _document({'documentId': id});
      final publication = entry.publication;
      final original = originalVolumeFilename(entry);
      if (!seen.add(publication.id)) {
        items.add({
          'documentId': id,
          'publicationId': publication.id.value,
          'status': 'samePublication',
        });
        continue;
      }
      final hint = volumeNameFromFilename(entry);
      final number = hint?.number?.toString().padLeft(digits, '0');
      final next = rule == null
          ? hint?.publication.trim()
          : number == null
          ? null
          : '$prefix$number$suffix'.trim();
      final current = volumeDisplayName(entry, includeVolumeTitle: true);
      final changed = next != null && next.isNotEmpty && next != current;
      items.add({
        'documentId': id,
        'publicationId': publication.id.value,
        'fileName': original,
        'displayName': current,
        'fullName': publicationFullName(entry),
        'proposedDisplayName': next,
        'status': next == null || next.isEmpty
            ? 'unrecognized'
            : changed
            ? 'proposed'
            : 'unchanged',
      });
      if (changed) {
        changes.add({
          'kind': 'publication',
          'id': publication.id.value,
          'patch': {'title': next},
        });
      }
    }
    return {
      if (changes.isNotEmpty)
        ..._previewChanges({'changes': changes})
      else ...{
        'libraryId': _libraryId,
        'changed': false,
      },
      'items': items,
    };
  }

  _Json _applyChanges(_Json args) {
    final planId = _requiredText(args, 'planId', max: 128);
    final requestId = _requiredText(args, 'requestId', max: 128);
    final plan = _plan(planId, 'metadata');
    return catalog.commitOrganizationChanges(() {
      final prior = _bindRequest(requestId, planId);
      if (prior != null) return _metadataResult(prior);
      final changes = (plan['changes'] as List).map(_object).toList();
      final scopes = _changeScopes(changes);
      final before = _capture(scopes);
      if (_digest(before) != _digest(plan['before'])) {
        throw _stale(
          'Library data changed since preview. Preview again before applying.',
        );
      }
      for (final change in changes) {
        _applyChange(change);
      }
      final id = generateUuidV4();
      _saveOperation(id, planId, 'metadata', {
        'afterRevision': _digest(_capture(scopes)),
        'committedAt': DateTime.now().toUtc().toIso8601String(),
      });
      catalog.organizationDidChange();
      return _metadataResult(id);
    }, notify: false);
  }

  _Json _metadataResult(String id) {
    final row = database.select(
      'SELECT undone,payload FROM agent_operations WHERE id=?',
      [id],
    ).single;
    return {
      'operationId': id,
      'committed': true,
      'undone': row['undone'] == 1,
      'sync': _syncFor(_decode(row['payload'])['committedAt']),
    };
  }

  _Json _undo(_Json args) {
    final id = _requiredText(args, 'operationId', max: 128);
    final row = database.select('SELECT * FROM agent_operations WHERE id=?', [
      id,
    ]).firstOrNull;
    if (row == null) throw _missing('operation');
    if (row['undone'] == 1) return _metadataResult(id);
    return catalog.commitOrganizationChanges(() {
      if (row['kind'] == 'metadata') {
        final plan = _plan(row['plan_id'] as String, 'metadata');
        final scopes = _changeScopes((plan['changes'] as List).map(_object));
        final current = _capture(scopes);
        if (_digest(current) != _decode(row['payload'])['afterRevision']) {
          throw _stale(
            'The affected library data was edited after this operation.',
          );
        }
        final before = (plan['before'] as List).cast<List>();
        for (final (index, scope) in scopes.indexed) {
          _restore(
            scope,
            before[index].map(_object),
            (current[index] as List).map(_object),
          );
        }
      } else {
        _undoImport(id);
      }
      database.execute(
        "UPDATE agent_operations SET undone=1,payload=json_set(payload,'\$.committedAt',?) WHERE id=?",
        [DateTime.now().toUtc().toIso8601String(), id],
      );
      return _metadataResult(id);
    });
  }

  void _undoImport(String jobId) {
    if (_running.containsKey(jobId)) {
      throw _stale('Wait for the import job to finish or cancel it first.');
    }
    final items = database.select(
      'SELECT state,result FROM agent_import_items WHERE job_id=?',
      [jobId],
    );
    if (items.any((item) => item['state'] == 'pending')) {
      throw _stale('Cancel unfinished items before undoing the import.');
    }
    final documents = <DocumentId>[];
    for (final item in items.where((item) => item['state'] == 'registered')) {
      final result = _decode(item['result']);
      final id = DocumentId(result['documentId'] as String);
      final current = catalog.browseDocument(id);
      if (current == null) continue;
      final notes = database.select(
        '''
        SELECT 1 FROM annotations WHERE document_id=?
        UNION ALL SELECT 1 FROM unresolved_annotation_anchors WHERE document_id=? OR publication_id=?
        LIMIT 1''',
        [id.value, id.value, current.publication.id.value],
      );
      if (current.progress != null ||
          notes.isNotEmpty ||
          preparations.isReading ||
          downloadQueue.itemFor(id) != null ||
          _registrationRevision(id) != result['organizationRevision']) {
        throw AgentToolException(
          'dependent_library_data',
          'A registered document has subsequent reading, notes, download activity, or library edits.',
          details: {'documentId': id.value},
          statusCode: 409,
        );
      }
      documents.add(id);
    }
    for (final document in documents) {
      catalog.permanentlyDeleteLibraryDocument(document);
    }
  }

  String _registrationRevision(DocumentId id) {
    final entry = catalog.browseDocument(id);
    if (entry == null) throw _missing('document');
    final series = entry.series.id.value;
    final publication = entry.publication.id.value;
    return _digest([
      _capture([
        _Scope('series', 'id', series),
        _Scope('series_field_locks', 'series_id', series, [
          'series_id',
          'field',
        ]),
        _Scope('publications', 'id', publication),
        _Scope('document_editions', 'document_id', id.value),
        _Scope('shelf_documents', 'document_id', id.value, [
          'shelf_id',
          'document_id',
        ]),
        _Scope('shelf_exclusions', 'document_id', id.value, [
          'shelf_id',
          'document_id',
        ]),
        _Scope('shelf_series', 'series_id', series, ['shelf_id', 'series_id']),
        _Scope('want_to_read_series', 'series_id', series),
        _Scope('series_related_links', 'series_id', series, [
          'series_id',
          'id',
        ]),
      ]),
      for (final row in database.select(
        'SELECT id,source_id,location,kind FROM document_replicas WHERE document_id=? ORDER BY id',
        [id.value],
      ))
        Map<String, Object?>.of(row),
      for (final row in database.select(
        'SELECT publication_id,sort_order FROM publication_documents WHERE document_id=? ORDER BY publication_id',
        [id.value],
      ))
        Map<String, Object?>.of(row),
      for (final row in database.select(
        'SELECT peer_document_id,document_id FROM library_synced_aliases WHERE document_id=? OR peer_document_id=? ORDER BY peer_document_id',
        [id.value, id.value],
      ))
        Map<String, Object?>.of(row),
      entry.originLocations,
    ]);
  }

  _Json _normalizeChange(_Json change) {
    final kind = _requiredText(change, 'kind', max: 32);
    final patch = _object(change['patch']);
    final allowed = switch (kind) {
      'series' => const {
        'title',
        'originalTitle',
        'sortTitle',
        'author',
        'description',
        'publicationStatus',
      },
      'publication' => const {
        'title',
        'type',
        'number',
        'sortOrder',
        'seriesId',
        'releaseDate',
        'fullTitle',
      },
      'edition' => const {'label'},
      'wantToRead' || 'shelfMembership' => const {'included'},
      'shelf' => const {'title', 'sortOrder', 'delete'},
      'bookmark' => const {'url', 'label', 'position', 'delete'},
      _ => throw _invalid('Unsupported change kind.'),
    };
    if (patch.isEmpty || patch.keys.any((key) => !allowed.contains(key))) {
      throw _invalid('Provide supported patch fields for $kind.');
    }
    if (_boolean(patch, 'delete') == true && patch.length != 1) {
      throw _invalid('A deletion cannot be combined with another field edit.');
    }
    final key = switch (kind) {
      'edition' => 'documentId',
      'wantToRead' => 'seriesId',
      'shelf' || 'shelfMembership' => 'shelfId',
      _ => 'id',
    };
    final existing = _text(change, key);
    final creates = existing == null && (kind == 'shelf' || kind == 'bookmark');
    final id =
        existing ??
        (creates ? generateUuidV4() : throw _invalid('$key is required.'));
    final series = _text(change, 'seriesId');
    final document = _text(change, 'documentId');
    if (kind == 'shelfMembership' && (series == null) == (document == null)) {
      throw _invalid('Choose one seriesId or documentId for shelf membership.');
    }
    if (kind == 'bookmark' && series == null) {
      throw _invalid('seriesId is required.');
    }
    return {
      'kind': kind,
      'id': id,
      'patch': patch,
      if (creates) 'create': true,
      if (kind == 'bookmark' || kind == 'shelfMembership') 'seriesId': series,
      if (kind == 'shelfMembership') 'documentId': document,
    };
  }

  List<_Scope> _changeScopes(Iterable<_Json> changes) {
    final targets = <String, _Scope>{};
    for (final change in changes) {
      final id = change['id'] as String;
      final scopes = switch (change['kind']) {
        'series' => [
          _Scope('series', 'id', id),
          _Scope('series_field_locks', 'series_id', id, ['series_id', 'field']),
        ],
        'publication' => [_Scope('publications', 'id', id)],
        'edition' => [_Scope('document_editions', 'document_id', id)],
        'wantToRead' => [_Scope('want_to_read_series', 'series_id', id)],
        'bookmark' => [
          _Scope(
            'series_related_links',
            'series_id',
            change['seriesId'] as String,
            ['series_id', 'id'],
          ),
        ],
        'shelf' || 'shelfMembership' => [
          _Scope('shelves', 'id', id),
          _Scope('shelf_series', 'shelf_id', id, ['shelf_id', 'series_id']),
          _Scope('shelf_documents', 'shelf_id', id, [
            'shelf_id',
            'document_id',
          ]),
          _Scope('shelf_exclusions', 'shelf_id', id, [
            'shelf_id',
            'document_id',
          ]),
        ],
        _ => throw StateError('Unknown normalized patch kind'),
      };
      for (final scope in scopes) {
        targets['${scope.table}:${scope.id}'] = scope;
      }
    }
    return targets.values.toList();
  }

  List<Object?> _capture(Iterable<_Scope> scopes) => [
    for (final scope in scopes)
      [
        for (final row in database.select(
          'SELECT * FROM ${scope.table} WHERE ${scope.column}=? ORDER BY ${scope.keys.join(',')}',
          [scope.id],
        ))
          Map<String, Object?>.of(row),
      ],
  ];

  void _restore(_Scope scope, Iterable<_Json> before, Iterable<_Json> current) {
    String key(_Json row) =>
        jsonEncode(scope.keys.map((key) => row[key]).toList());
    final originals = {for (final row in before) key(row): row};
    final active = {for (final row in current) key(row): row};
    final identity = scope.keys.map((key) => '$key=?').join(' AND ');
    for (final entry in active.entries) {
      if (originals.containsKey(entry.key)) continue;
      database.execute('DELETE FROM ${scope.table} WHERE $identity', [
        for (final key in scope.keys) entry.value[key],
      ]);
    }
    for (final entry in originals.entries) {
      final row = entry.value;
      final latest = active[entry.key];
      if (latest == null) {
        database.execute(
          'INSERT INTO ${scope.table} (${row.keys.join(',')}) VALUES (${List.filled(row.length, '?').join(',')})',
          row.values.toList(),
        );
      } else {
        final changes = row.keys
            .where(
              (key) => !scope.keys.contains(key) && row[key] != latest[key],
            )
            .toList();
        if (changes.isEmpty) continue;
        database.execute(
          'UPDATE ${scope.table} SET ${changes.map((column) => '$column=?').join(',')} WHERE $identity',
          [
            for (final column in changes) row[column],
            for (final key in scope.keys) row[key],
          ],
        );
      }
    }
  }

  void _applyChange(_Json change) {
    final id = change['id'] as String;
    final patch = _object(change['patch']);
    switch (change['kind']) {
      case 'series':
        final old = _series(id);
        catalog.saveSeries(
          Series(
            id: old.id,
            title: patch.containsKey('title')
                ? _requiredText(patch, 'title', max: 300).trim()
                : old.title,
            originalTitle: _patchText(
              patch,
              'originalTitle',
              old.originalTitle,
            ),
            sortTitle: _patchText(patch, 'sortTitle', old.sortTitle),
            author: _patchText(patch, 'author', old.author),
            description: _patchText(
              patch,
              'description',
              old.description,
              max: 12000,
            ),
            coverUri: old.coverUri,
            publicationStatus:
                _enumArg(
                  patch,
                  'publicationStatus',
                  PublicationStatus.values,
                ) ??
                old.publicationStatus,
            createdAt: old.createdAt,
          ),
          lockFields: {
            if (patch.containsKey('title')) 'title',
            if (patch.containsKey('originalTitle')) 'original_title',
            if (patch.containsKey('sortTitle')) 'sort_title',
            if (patch.containsKey('author')) 'author',
            if (patch.containsKey('description')) 'description',
          },
        );
      case 'publication':
        _patchPublication(id, patch);
      case 'edition':
        final document = DocumentId(id);
        if (catalog.browseDocument(document) == null) {
          throw _missing('document');
        }
        catalog.saveDocumentEdition(document, _text(patch, 'label', max: 200));
      case 'wantToRead':
        catalog.setWantToRead(_series(id).id, _included(patch));
      case 'shelf':
        final shelfId = ShelfId(id);
        final old = catalog.shelves
            .where((shelf) => shelf.id == shelfId)
            .firstOrNull;
        if (change['create'] != true && old == null) throw _missing('shelf');
        if (_boolean(patch, 'delete') == true) {
          if (old == null) throw _missing('shelf');
          catalog.deleteShelf(shelfId);
        } else {
          catalog.saveShelf(
            Shelf(
              id: shelfId,
              title: patch.containsKey('title') || old == null
                  ? _requiredText(patch, 'title', max: 300).trim()
                  : old.title,
              sortOrder:
                  _integer(patch, 'sortOrder', min: 0, max: 1000000) ??
                  old?.sortOrder ??
                  0,
              createdAt: old?.createdAt,
            ),
          );
        }
      case 'shelfMembership':
        final shelf = ShelfId(id);
        if (!catalog.shelves.any((item) => item.id == shelf)) {
          throw _missing('shelf');
        }
        final series = change['seriesId'] as String?;
        final documents = <DocumentId>[];
        if (series == null) {
          final document = DocumentId(change['documentId'] as String);
          if (catalog.browseDocument(document) == null) {
            throw _missing('document');
          }
          documents.add(document);
        }
        catalog.updateShelfMembership(
          shelf,
          series: [if (series != null) _series(series).id],
          documents: documents,
          included: _included(patch),
        );
      case 'bookmark':
        _patchBookmark(
          _series(change['seriesId'] as String).id,
          id,
          patch,
          create: change['create'] == true,
        );
    }
  }

  Series _series(String id) =>
      catalog.findSeries(SeriesId(id)) ?? (throw _missing('series'));

  void _patchPublication(String id, _Json patch) {
    final row = database.select('SELECT * FROM publications WHERE id=?', [
      id,
    ]).firstOrNull;
    if (row == null) throw _missing('publication');
    final target = patch.containsKey('seriesId')
        ? _series(_requiredText(patch, 'seriesId'))
        : null;
    final type = patch.containsKey('type')
        ? _requiredText(patch, 'type')
        : row['type'];
    if (!PublicationType.values.any((candidate) => candidate.name == type)) {
      throw _invalid('Unsupported publication type.');
    }
    final release = _text(patch, 'releaseDate', max: 64);
    final parsed = release == null ? null : DateTime.tryParse(release);
    if (release != null && parsed == null) {
      throw _invalid('releaseDate must be ISO 8601.');
    }
    if (target != null) catalog.movePublication(PublicationId(id), target);
    if (patch.containsKey('fullTitle') || patch.containsKey('title')) {
      catalog.savePublicationTitles(
        {
          if (patch.containsKey('title'))
            PublicationId(id): (
              title: _requiredText(patch, 'title', max: 300).trim(),
              expectedTitle: row['title'] as String,
            ),
        },
        fullTitles: {
          if (patch.containsKey('fullTitle'))
            PublicationId(id): (
              title: _text(patch, 'fullTitle', max: 1024, allowEmpty: true),
              expectedTitle: row['full_title'] as String?,
            ),
        },
        useAsDisplayTitles: true,
      );
    }
    database.execute(
      'UPDATE publications SET type=?,number=?,sort_order=?,release_date=? WHERE id=?',
      [
        type,
        patch.containsKey('number')
            ? _integer(patch, 'number', min: 0, max: 1000000)
            : row['number'],
        patch.containsKey('sortOrder')
            ? (_integer(patch, 'sortOrder', min: 0, max: 1000000) ??
                  (throw _invalid('sortOrder cannot be cleared.')))
            : row['sort_order'],
        patch.containsKey('releaseDate')
            ? parsed?.toUtc().toIso8601String()
            : row['release_date'],
        id,
      ],
    );
  }

  void _patchBookmark(
    SeriesId series,
    String id,
    _Json patch, {
    required bool create,
  }) {
    final old = links
        .linksFor(series)
        .where((link) => link.id == id)
        .firstOrNull;
    if (!create && old == null) throw _missing('bookmark');
    if (_boolean(patch, 'delete') == true) {
      if (old == null) throw _missing('bookmark');
      links.remove(series, id);
      return;
    }
    final url = patch.containsKey('url') || old == null
        ? _requiredText(patch, 'url', max: 4096)
        : old.url;
    if (parseSeriesWebUrl(url) == null) {
      throw _invalid(
        'Use an HTTP or HTTPS bookmark URL without user credentials.',
      );
    }
    final label = _patchText(patch, 'label', old?.label, max: 1000);
    if (create) {
      links.add(series, url: url, label: label, linkId: id);
    } else {
      links.edit(series, id, url: url, label: label);
    }
    if (patch.containsKey('position')) {
      final ordered = links.linksFor(series).map((link) => link.id).toList();
      final target =
          _integer(patch, 'position', min: 0, max: ordered.length - 1) ??
          (throw _invalid('position cannot be cleared.'));
      ordered.remove(id);
      ordered.insert(target, id);
      for (final (position, id) in ordered.indexed) {
        database.execute(
          'UPDATE series_related_links SET position=? WHERE series_id=? AND id=?',
          [position, series.value, id],
        );
      }
    }
  }
}

String? _patchText(
  _Json patch,
  String key,
  String? previous, {
  int max = 300,
}) => patch.containsKey(key) ? _text(patch, key, max: max)?.trim() : previous;

bool _included(_Json patch) =>
    _boolean(patch, 'included') ??
    (throw _invalid('included must be specified.'));

String _digest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

class _Scope {
  const _Scope(this.table, this.column, this.id, [List<String>? keys])
    : _keys = keys;

  final String table, column, id;
  final List<String>? _keys;
  List<String> get keys => _keys ?? [column];
}

class _PreviewRollback implements Exception {
  const _PreviewRollback();
}
