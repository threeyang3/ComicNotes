part of 'agent_library_service.dart';

extension _AgentImports on AgentLibraryService {
  SourceAccount _account(
    String sourceId,
    String accountId, {
    String? provider,
  }) {
    final row = accounts
        .all()
        .where((row) => row.id.value == sourceId)
        .firstOrNull;
    if (row == null ||
        row.accountId != accountId ||
        (provider != null && row.provider != provider) ||
        !_agentCloudProviders.contains(row.provider)) {
      throw const AgentToolException(
        'account_mismatch',
        'Choose a connected source and its matching accountId from list_sources.',
        statusCode: 409,
      );
    }
    if (!_isConnected(row)) {
      throw const AgentToolException(
        'source_unavailable',
        'Connect the selected cloud account in Manjian.',
        statusCode: 409,
      );
    }
    return row;
  }

  Future<_Json> _previewImports(_Json args) async {
    final provider = _text(args, 'provider');
    final sourceId = _requiredText(args, 'sourceId');
    final accountId = _requiredText(args, 'accountId');
    final account = _account(sourceId, accountId, provider: provider);
    final baidu = account.provider == 'baidu';
    final binding = SourceBinding(registry, registry.require(account.id));
    final cancellation = CancellationController().token;
    final defaults = args['defaults'] == null
        ? const <String, Object?>{}
        : _object(args['defaults']);
    if (defaults.containsKey('publicationGroup')) {
      throw _invalid(
        'publicationGroup must be specified on each explicit file.',
      );
    }
    final directory = _text(args, 'directory', max: 4096);
    final filesProvided = args.containsKey('files');
    if ((directory != null) == filesProvided) {
      throw _invalid('Specify either files or directory.');
    }
    final files = <_Json>[];
    final discoveryErrors = <_Json>[];
    var complete = true;
    if (directory != null) {
      final recursive =
          _boolean(args, 'recursive') ??
          (throw _invalid('Declare whether the directory scan is recursive.'));
      final visited = <String>{};
      final pending = [baidu ? _remotePath(directory) : directory];
      while (pending.isNotEmpty) {
        final path = pending.removeLast();
        if (!visited.add(path)) continue;
        if (visited.length > 500 || files.length >= 500) {
          complete = false;
          discoveryErrors.add({'code': 'scan_limit'});
          break;
        }
        try {
          final entries = await const BrowseDirectory().execute(
            binding,
            baidu ? BaiduLocator.directory(path) : SourceLocator(path),
            cancellation: cancellation,
          );
          for (final item in entries) {
            if (item.kind == SourceEntryKind.directory) {
              if (recursive) {
                pending.add(
                  baidu ? _remotePath(item.locator.value) : item.locator.value,
                );
              }
            } else if (remoteDocumentFormat(item.name) != null) {
              if (files.length == 500) {
                complete = false;
                discoveryErrors.add({'code': 'scan_limit'});
                break;
              }
              files.add({
                'name': item.name,
                if (baidu) ...{
                  'fsid': BaiduLocator.fsid(item.locator),
                  'path':
                      item.path ??
                      (path == '/' ? '/${item.name}' : '$path/${item.name}'),
                } else
                  'locator': item.locator.value,
              });
            }
          }
          if (!complete) break;
        } on SourceException catch (error) {
          complete = false;
          discoveryErrors.add({'code': error.kind.name, 'path': path});
          if (error.kind == SourceErrorKind.cancelled) break;
        }
      }
    } else {
      files.addAll(_array(args, 'files').map(_object));
      if (files.isEmpty) throw _invalid('Specify at least one file.');
    }

    final newSeries = <String, String>{};
    final seen = <String>{};
    final items = <_Json>[];
    final listings = <String, List<SourceEntry>>{};
    for (final (index, file) in files.indexed) {
      final position = <String, Object?>{'index': index};
      try {
        final group = _text(file, 'publicationGroup', max: 128)?.trim();
        if (group != null) position['publicationGroup'] = group;
        final evidence = baidu
            ? await _verifyFile(binding, file, cancellation, listings)
            : await _verifyCloudFile(binding, file, cancellation);
        final locator = _importLocator(evidence);
        if (!seen.add(locator.value)) {
          items.add({
            ...position,
            'state': 'skipped',
            'code': 'duplicate_in_plan',
            'source': evidence,
          });
          continue;
        }
        final existing = _findImportDocument(account, evidence);
        final organization = _importOrganization(
          {...defaults, ...file},
          evidence,
          newSeries,
          existing,
        );
        final candidates = existing == null
            ? _importCandidates(organization)
            : const <_Json>[];
        items.add({
          ...position,
          'state': 'ready',
          'source': evidence,
          'organization': organization,
          'existingDocumentId': existing?.document.id.value,
          'candidates': candidates,
        });
      } on AgentToolException catch (error) {
        items.add({
          ...position,
          'state': 'blocked',
          'code': error.code,
          'message': error.message,
        });
      } on SourceException catch (error) {
        items.add({
          ...position,
          'state': 'blocked',
          'code': error.kind.name,
          'retryable': error.retryable,
        });
      } on RemoteImportException catch (error) {
        items.add({...position, 'state': 'blocked', 'code': error.code});
      } on ArgumentError {
        items.add({...position, 'state': 'blocked', 'code': 'invalid_locator'});
      }
    }
    _freezePublicationGroups(items);
    final payload = <String, Object?>{
      'sourceId': sourceId,
      'accountId': accountId,
      'provider': account.provider,
      'scope': directory == null ? 'explicit_files' : 'directory',
      'complete': complete,
      'discoveryErrors': discoveryErrors,
      'download': _boolean(args, 'download') ?? false,
      'items': items,
    };
    final planId = _savePlan('import', payload);
    return {'planId': planId, 'libraryId': _libraryId, ...payload};
  }

  void _freezePublicationGroups(List<_Json> items) {
    final groups = <String, List<_Json>>{};
    final locations = <String, int>{};
    for (final item in items) {
      if (item['publicationGroup'] case final String group) {
        groups.putIfAbsent(group, () => []).add(item);
      }
      if (item['source'] case final _Json source) {
        locations.update(
          _importLocator(source).value,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }
    for (final members in groups.values) {
      final shape = _publicationGroupShape(members.first);
      if (members.length < 2 ||
          shape == null ||
          members.any(
            (member) =>
                _publicationGroupShape(member) != shape ||
                locations[_importLocator(_object(member['source'])).value] != 1,
          )) {
        for (final item in members) {
          if (item['state'] != 'ready') continue;
          item.addAll({
            'state': 'blocked',
            'code': 'publication_group_conflict',
            'message':
                'Group at least two distinct, unregistered files with the same explicit title, series, type, volume number and sort order.',
          });
        }
        continue;
      }
      final id = generateUuidV4();
      for (final item in members) {
        _object(item['organization'])['publicationId'] = id;
      }
    }
  }

  (Object?, Object?, Object?, Object?, Object?, Object?)?
  _publicationGroupShape(_Json item) {
    if (item['state'] != 'ready' || item['existingDocumentId'] != null) {
      return null;
    }
    final organization = _object(item['organization']);
    if (organization['manualTitle'] != true) return null;
    return (
      organization['seriesId'],
      organization['newSeriesId'],
      organization['title'],
      organization['publicationType'] ?? PublicationType.volume.name,
      organization['volumeNumber'],
      organization['sortOrder'] ?? organization['volumeNumber'] ?? 0,
    );
  }

  SourceLocator _importLocator(_Json evidence) => switch (evidence['fsid']) {
    final String fsid => BaiduLocator.file(fsid),
    _ => SourceLocator(evidence['locator'] as String),
  };

  LibraryEntry? _findImportDocument(SourceAccount account, _Json evidence) =>
      switch (evidence['fsid']) {
        final String fsid => _findAccountDocument(account, fsid),
        _ => catalog.findRemoteSummary(account.id, _importLocator(evidence)),
      };

  Future<_Json> _verifyCloudFile(
    SourceBinding binding,
    _Json file,
    CancellationToken cancellation,
  ) async {
    final locator = SourceLocator(_requiredText(file, 'locator', max: 4096));
    if (file.containsKey('path') || file.containsKey('fsid')) {
      throw _invalid('Use a cloud locator from browse_source.');
    }
    binding.check(cancellation);
    final stat = await binding.source.stat(locator, cancellation: cancellation);
    binding.check(cancellation);
    final name = stat.name ?? _text(file, 'name', max: 4096);
    final format = name == null ? null : remoteDocumentFormat(name);
    if (stat.kind != SourceEntryKind.file ||
        stat.locator != locator ||
        format == null ||
        stat.size == null ||
        stat.size! <= 0) {
      throw const AgentToolException(
        'unsupported_file',
        'The source did not return a supported comic for this file.',
      );
    }
    final revision = stat.revision;
    if (revision == null || revision.isEmpty) {
      throw const AgentToolException(
        'version_unavailable',
        'The source did not return a file revision. Use the import window to review the file.',
      );
    }
    final size = _integer(file, 'size', min: 1);
    final expected = _text(file, 'revision', max: 1024);
    final modified = stat.modifiedAt?.toUtc().toIso8601String();
    final expectedTime = _text(file, 'modifiedAt', max: 64);
    if ((size != null && size != stat.size) ||
        (expected != null && revision != expected) ||
        (expectedTime != null &&
            DateTime.tryParse(expectedTime)?.toUtc().toIso8601String() !=
                modified)) {
      throw const AgentToolException(
        'version_changed',
        'The cloud file differs from the selected version.',
        statusCode: 409,
      );
    }
    return {
      'locator': locator.value,
      'name': name,
      'size': stat.size,
      'format': format.name,
      'revision': revision,
      'modifiedAt': modified,
    };
  }

  Future<_Json> _verifyFile(
    SourceBinding binding,
    _Json file,
    CancellationToken cancellation,
    Map<String, List<SourceEntry>> listings,
  ) async {
    if (file.containsKey('locator')) {
      throw _invalid('Use a Baidu fsid or exact path.');
    }
    var fsid = _text(file, 'fsid', max: 20);
    final path = _text(file, 'path', max: 4096);
    if (path != null) _remotePath(path);
    SourceEntry? selected;
    if (fsid == null) {
      if (path == null || path == '/') {
        throw _invalid(
          'A Baidu fsid string or an exact account file path is required.',
        );
      }
      final slash = path.lastIndexOf('/');
      final parent = slash == 0 ? '/' : path.substring(0, slash);
      final children = listings[parent] ??= await const BrowseDirectory()
          .execute(
            binding,
            BaiduLocator.directory(parent),
            cancellation: cancellation,
          );
      final matches = children
          .where(
            (entry) => entry.kind == SourceEntryKind.file && entry.path == path,
          )
          .toList();
      if (matches.length != 1) {
        throw const AgentToolException(
          'path_unresolved',
          'The path did not resolve to a single file in this account.',
        );
      }
      selected = matches.single;
      fsid = BaiduLocator.fsid(selected.locator);
    }
    if (!LibraryRemoteReference.isFile('baidu', fsid)) {
      throw _invalid('fsid must be a positive decimal string.');
    }
    final locator = BaiduLocator.file(fsid);
    binding.check(cancellation);
    final stat = await binding.source.stat(locator, cancellation: cancellation);
    binding.check(cancellation);
    final name = stat.name?.trim().isNotEmpty == true
        ? stat.name!
        : selected?.name;
    final verifiedPath = stat.path?.isNotEmpty == true
        ? stat.path
        : selected?.path;
    if (stat.kind != SourceEntryKind.file ||
        stat.locator != locator ||
        name == null ||
        remoteDocumentFormat(name) == null ||
        stat.size == null ||
        stat.size! <= 0) {
      throw const AgentToolException(
        'unsupported_file',
        'Manjian could not verify a supported file for this fsid.',
      );
    }
    final revision = stat.revision?.isNotEmpty == true ? stat.revision : null;
    final modifiedAt = stat.modifiedAt?.toUtc().toIso8601String();
    if (revision == null) {
      throw const AgentToolException(
        'version_unavailable',
        'Baidu did not return enough metadata to freeze a file version.',
      );
    }
    final suppliedSize = _integer(file, 'size', min: 1);
    final suppliedRevision = _text(file, 'revision', max: 256);
    final suppliedTime = _text(file, 'modifiedAt', max: 64);
    if ((suppliedSize != null && suppliedSize != stat.size) ||
        (suppliedRevision != null && suppliedRevision != revision) ||
        (suppliedTime != null &&
            DateTime.tryParse(suppliedTime)?.toUtc().toIso8601String() !=
                modifiedAt) ||
        (path != null && verifiedPath != null && path != verifiedPath)) {
      throw const AgentToolException(
        'version_changed',
        'The Baidu file differs from the supplied reference.',
        statusCode: 409,
      );
    }
    return {
      'fsid': fsid,
      'name': name,
      'path': verifiedPath,
      'size': stat.size,
      'format': remoteDocumentFormat(name)!.name,
      'revision': revision,
      'modifiedAt': modifiedAt,
    };
  }

  _Json _importOrganization(
    _Json input,
    _Json evidence,
    Map<String, String> newSeries,
    LibraryEntry? existing,
  ) {
    final selected = _text(input, 'seriesId');
    final newTitle = _text(input, 'newSeriesTitle', max: 300)?.trim();
    if (selected != null && newTitle != null) {
      throw _invalid('Choose an existing series or name a new series.');
    }
    if (existing == null && selected == null && newTitle == null) {
      throw const AgentToolException(
        'series_choice_required',
        'Select seriesId or explicitly provide newSeriesTitle.',
      );
    }
    if (selected != null && catalog.findSeries(SeriesId(selected)) == null) {
      throw _missing('series');
    }
    final type = _enumArg(input, 'publicationType', PublicationType.values);
    final volumeNumber = _integer(input, 'volumeNumber', min: 0, max: 1000000);
    if (type != null &&
        !localImportTypeUsesNumber(type) &&
        volumeNumber != null) {
      throw _invalid('volumeNumber is only allowed for volume and chapter.');
    }
    final sortOrder = _integer(input, 'sortOrder', min: 0, max: 1000000);
    final shelves = {
      if (input.containsKey('shelfIds'))
        for (final item in _array(input, 'shelfIds', max: 50))
          _requiredText({'shelfId': item}, 'shelfId'),
    }.toList();
    final available = catalog.shelves.map((shelf) => shelf.id.value).toSet();
    if (shelves.any((id) => !available.contains(id))) throw _missing('shelf');
    final name = evidence['name'] as String;
    final dot = name.lastIndexOf('.');
    return {
      'title':
          _text(input, 'title', max: 300)?.trim() ??
          (dot > 0 ? name.substring(0, dot) : name),
      'seriesId': selected,
      'newSeriesTitle': newTitle,
      'newSeriesId': newTitle == null
          ? null
          : newSeries.putIfAbsent(newTitle, generateUuidV4),
      if (type != null) 'publicationType': type.name,
      'volumeNumber': volumeNumber,
      'sortOrder': ?sortOrder,
      if (input.containsKey('title')) 'manualTitle': true,
      if (input.containsKey('edition'))
        'edition': _text(input, 'edition', max: 200),
      'shelfIds': shelves,
    };
  }

  List<_Json> _importCandidates(_Json organization) {
    final title =
        (organization['newSeriesTitle'] ?? organization['title']) as String;
    final target = organization['seriesId'] as String?;
    final number = organization['volumeNumber'] as int?;
    final type = organization['publicationType'] as String?;
    final rows = target == null
        ? catalog.searchSummaries(title, 12, 0)
        : catalog
              .summariesForSeries(SeriesId(target))
              .where(
                (entry) =>
                    (type == null || entry.publication.type.name == type) &&
                    (number == null
                        ? entry.publication.title == organization['title']
                        : entry.publication.number == number),
              )
              .take(12);
    return [for (final entry in rows) _describe(entry)];
  }

  LibraryEntry? _findAccountDocument(SourceAccount account, String fsid) {
    final locator = BaiduLocator.file(fsid);
    final ids = <DocumentId, LibraryEntry>{};
    final prior = database.select(
      'SELECT document_id FROM agent_import_versions WHERE account_id=? AND fsid=?',
      [account.accountId, fsid],
    ).firstOrNull;
    if (prior != null) {
      final document = catalog.browseDocument(
        DocumentId(prior['document_id'] as String),
      );
      if (document != null) ids[document.document.id] = document;
    }
    for (final row in database.select(
      "SELECT document_id FROM library_remote_replicas WHERE provider='baidu' AND account_id=? AND file_id=?",
      [account.accountId, fsid],
    )) {
      final entry = catalog.browseDocument(
        DocumentId(row['document_id'] as String),
      );
      if (entry != null) ids[entry.document.id] = entry;
    }
    for (final row in accounts.all()) {
      if (row.provider != 'baidu' || row.accountId != account.accountId) {
        continue;
      }
      final entry = catalog.findRemoteSummary(row.id, locator);
      if (entry != null) ids[entry.document.id] = entry;
    }
    if (ids.length > 1) throw const RemoteImportException('ambiguous');
    return ids.values.firstOrNull;
  }

  _Json _commitImports(_Json args) {
    final planId = _requiredText(args, 'planId', max: 128);
    final requestId = _requiredText(args, 'requestId', max: 128);
    final plan = _plan(planId, 'import');
    if (plan['complete'] != true && _boolean(args, 'allowPartial') != true) {
      throw const AgentToolException(
        'incomplete_discovery',
        'Review the discovered subset and set allowPartial to authorize it.',
        statusCode: 409,
      );
    }
    final (id, start) = catalog.commitOrganizationChanges(() {
      final prior = _bindRequest(requestId, planId);
      if (prior != null) return (prior, false);
      _account(
        plan['sourceId'] as String,
        plan['accountId'] as String,
        provider: plan['provider'] as String?,
      );
      final id = generateUuidV4();
      _saveOperation(id, planId, 'import', const {});
      for (final raw in plan['items'] as List) {
        final item = _object(raw);
        final ready = item['state'] == 'ready';
        database.execute('INSERT INTO agent_import_items VALUES (?,?,?,?)', [
          id,
          item['index'],
          ready ? 'pending' : item['state'],
          ready ? null : jsonEncode(item),
        ]);
      }
      return (id, true);
    }, notify: false);
    if (start) _startJob(id, plan);
    return _job(id);
  }

  _Json _job(String id) {
    final row = _importOperation(id);
    final items = <_Json>[];
    for (final item in database.select(
      'SELECT * FROM agent_import_items WHERE job_id=? ORDER BY position',
      [id],
    )) {
      final result = item['result'] == null
          ? <String, Object?>{}
          : _decode(item['result']);
      final document = result['documentId'] == null
          ? null
          : catalog.browseDocument(DocumentId(result['documentId'] as String));
      items.add({
        ...result,
        'index': item['position'],
        'state': item['state'],
        if (result['registered'] == true)
          'sync': _syncFor(result['committedAt']),
        if (document != null) ...{
          'resource': _describe(document),
          'downloadQueueState': downloadQueue
              .itemFor(document.document.id)
              ?.state
              .name,
        },
      });
    }
    return {
      'jobId': id,
      'planId': row['plan_id'],
      'state': row['undone'] == 1
          ? 'undone'
          : _running.containsKey(id)
          ? 'running'
          : items.any((item) => item['state'] == 'pending')
          ? 'interrupted'
          : 'finished',
      'items': items,
    };
  }

  Row _importOperation(String id) {
    final row = database.select(
      "SELECT * FROM agent_operations WHERE id=? AND kind='import'",
      [id],
    ).firstOrNull;
    if (row == null) throw _missing('job');
    return row;
  }

  _Json _cancelJob(_Json args) {
    final id = _requiredText(args, 'jobId', max: 128);
    _importOperation(id);
    _running[id]?.cancel();
    database.execute(
      "UPDATE agent_import_items SET state='cancelled' WHERE job_id=? AND state='pending'",
      [id],
    );
    return _job(id);
  }

  _Json _retryJob(_Json args) {
    final id = _requiredText(args, 'jobId', max: 128);
    final row = _importOperation(id);
    if (_running.containsKey(id) || row['undone'] == 1) return _job(id);
    database.execute(
      '''UPDATE agent_import_items SET state='pending', result=NULL
      WHERE job_id=? AND state='failed' AND json_extract(result,'\$.retryable')=1''',
      [id],
    );
    for (final item in database.select(
      '''SELECT position,result FROM agent_import_items
        WHERE job_id=? AND state IN ('registered','already_registered')
          AND json_extract(result,'\$.downloadRequested')=1
          AND COALESCE(json_extract(result,'\$.downloadEnqueue'),'queue_failed')='queue_failed' ''',
      [id],
    )) {
      final result = _decode(item['result']);
      _scheduleDownload(
        id,
        item['position'] as int,
        DocumentId(result['documentId'] as String),
        true,
      );
    }
    _startJob(id, _plan(row['plan_id'] as String, 'import'));
    return _job(id);
  }

  void _startJob(String id, _Json plan) {
    if (_running.containsKey(id) ||
        database.select(
          "SELECT 1 FROM agent_import_items WHERE job_id=? AND state='pending' LIMIT 1",
          [id],
        ).isEmpty) {
      return;
    }
    final controller = _running[id] = CancellationController();
    unawaited(_runJob(id, plan, controller));
  }

  Future<void> _runJob(
    String id,
    _Json plan,
    CancellationController controller,
  ) async {
    final groupConflicts = <String, bool>{};
    try {
      for (final raw in plan['items'] as List) {
        if (controller.token.isCancelled) break;
        final item = _object(raw);
        final index = item['index'] as int;
        final row = database.select(
          'SELECT state FROM agent_import_items WHERE job_id=? AND position=?',
          [id, index],
        ).single;
        if (row['state'] != 'pending') continue;
        try {
          await _registerItem(
            id,
            index,
            plan,
            item,
            controller.token,
            groupConflicts,
          );
        } on AgentToolException catch (error) {
          _itemFailed(
            id,
            index,
            error.code,
            retryable: error.code == 'source_unavailable',
          );
        } on SourceException catch (error) {
          _itemFailed(
            id,
            index,
            error.kind.name,
            retryable:
                error.retryable || error.kind == SourceErrorKind.cancelled,
          );
        } on RemoteImportException catch (error) {
          _itemFailed(id, index, error.code);
        } catch (_) {
          _itemFailed(id, index, 'registration_failed', retryable: true);
        }
      }
    } finally {
      _running.remove(id);
    }
  }

  void _itemFailed(
    String id,
    int index,
    String code, {
    bool retryable = false,
  }) {
    database.execute(
      "UPDATE agent_import_items SET state='failed', result=? WHERE job_id=? AND position=? AND state='pending'",
      [
        jsonEncode({'code': code, 'retryable': retryable}),
        id,
        index,
      ],
    );
  }

  Future<void> _registerItem(
    String id,
    int index,
    _Json plan,
    _Json item,
    CancellationToken cancellation,
    Map<String, bool> groupConflicts,
  ) async {
    final sourceId = plan['sourceId'] as String;
    final accountId = plan['accountId'] as String;
    final provider = plan['provider'] as String? ?? 'baidu';
    final account = _account(sourceId, accountId, provider: provider);
    final binding = SourceBinding(registry, registry.require(account.id));
    final evidence = _object(item['source']);
    final fsid = evidence['fsid'] as String?;
    final actual = fsid == null
        ? await _verifyCloudFile(binding, evidence, cancellation)
        : await _verifyFile(
            binding,
            {
              'fsid': fsid,
              'size': evidence['size'],
              'revision': evidence['revision'],
              'modifiedAt': evidence['modifiedAt'],
            },
            cancellation,
            {},
          );
    if (actual['format'] != evidence['format']) {
      throw const RemoteImportException('versionChanged');
    }
    _account(sourceId, accountId, provider: provider);
    binding.check(cancellation);
    final organization = _object(item['organization']);
    final locator = _importLocator(evidence);
    final existing = _findImportDocument(account, evidence);
    final publicationId = organization['publicationId'] as String?;
    if (publicationId != null &&
        (groupConflicts.putIfAbsent(
              publicationId,
              () => _groupHasExternalRegistration(plan, account, publicationId),
            ) ||
            (existing != null &&
                existing.publication.id.value != publicationId))) {
      groupConflicts[publicationId] = true;
      throw const RemoteImportException('publication_group_conflict');
    }
    if (item['existingDocumentId'] != null &&
        item['existingDocumentId'] != existing?.document.id.value) {
      throw _stale('The matched document changed after preview.');
    }
    if (existing != null) {
      if (fsid != null) {
        _checkExistingVersion(accountId, fsid, evidence, existing);
      } else if (existing.document.expectedRemoteRevision !=
              evidence['revision'] ||
          existing.document.expectedRemoteSize != evidence['size']) {
        throw const AgentToolException(
          'existing_version_unverified',
          'Existing comic has different version evidence.',
          statusCode: 409,
        );
      }
      catalog.commitOrganizationChanges(() {
        _recordRegistration(
          id,
          index,
          existing,
          created: false,
          download: plan['download'] == true,
        );
      }, notify: false);
      _scheduleDownload(
        id,
        index,
        existing.document.id,
        plan['download'] == true,
      );
      return;
    }

    final shelves = (organization['shelfIds'] as List).cast<String>();
    final current = catalog.shelves.map((shelf) => shelf.id.value).toSet();
    if (shelves.any((shelf) => !current.contains(shelf))) {
      throw _missing('shelf');
    }
    final series = organization['seriesId'] as String?;
    final newSeriesId = organization['newSeriesId'] as String?;
    final registration = await importer.register(
      binding: binding,
      entry: SourceEntry(
        locator: locator,
        name: evidence['name'] as String,
        kind: SourceEntryKind.file,
        size: evidence['size'] as int,
        revision: evidence['revision'] as String?,
      ),
      title: organization['title'] as String,
      originalTitle: evidence['name'] as String,
      publicationId: publicationId == null
          ? null
          : PublicationId(publicationId),
      publicationType:
          _enumArg(organization, 'publicationType', PublicationType.values) ??
          PublicationType.volume,
      volumeNumber: organization['volumeNumber'] as int?,
      sortOrder: organization['sortOrder'] as int?,
      manualTitle: organization['manualTitle'] == true,
      seriesId: series == null ? null : SeriesId(series),
      newSeriesTitle: organization['newSeriesTitle'] as String?,
      newSeriesId: newSeriesId == null ? null : SeriesId(newSeriesId),
      cancellation: cancellation,
      onRegistered: (registration) {
        final entry = registration.entry;
        if (!registration.created) {
          throw _stale('The registration changed after version verification.');
        }
        if (organization.containsKey('edition')) {
          catalog.saveDocumentEdition(
            entry.document.id,
            organization['edition'] as String?,
          );
        }
        for (final shelf in shelves) {
          catalog.setDocumentOnShelf(ShelfId(shelf), entry.document.id, true);
        }
        if (fsid != null) {
          database.execute(
            '''INSERT INTO agent_import_versions(account_id,fsid,document_id,evidence)
            VALUES (?,?,?,?) ON CONFLICT(account_id,fsid) DO UPDATE SET
              document_id=excluded.document_id, evidence=excluded.evidence''',
            [accountId, fsid, entry.document.id.value, jsonEncode(evidence)],
          );
        }
        _recordRegistration(
          id,
          index,
          entry,
          created: true,
          download: plan['download'] == true,
        );
      },
    );
    preparations.schedule();
    _scheduleDownload(
      id,
      index,
      registration.entry.document.id,
      plan['download'] == true,
    );
  }

  bool _groupHasExternalRegistration(
    _Json plan,
    SourceAccount account,
    String publicationId,
  ) {
    for (final raw in plan['items'] as List) {
      final item = _object(raw);
      if (item['state'] != 'ready' ||
          _object(item['organization'])['publicationId'] != publicationId) {
        continue;
      }
      try {
        final existing = _findImportDocument(account, _object(item['source']));
        if (existing != null &&
            existing.publication.id.value != publicationId) {
          return true;
        }
      } on RemoteImportException {
        // Ambiguous source identity cannot be joined to a publication group.
        return true;
      }
    }
    return false;
  }

  void _checkExistingVersion(
    String accountId,
    String fsid,
    _Json evidence,
    LibraryEntry existing,
  ) {
    final row = database.select(
      'SELECT evidence FROM agent_import_versions WHERE account_id=? AND fsid=? AND document_id=?',
      [accountId, fsid, existing.document.id.value],
    ).firstOrNull;
    final portable = database.select(
      "SELECT size,revision FROM library_remote_replicas WHERE provider='baidu' AND account_id=? AND file_id=? AND document_id=?",
      [accountId, fsid, existing.document.id.value],
    ).firstOrNull;
    final prior = row == null
        ? <String, Object?>{
            'revision':
                portable?['revision'] ??
                existing.document.expectedRemoteRevision,
            'size': portable?['size'] ?? existing.document.expectedRemoteSize,
          }
        : _decode(row['evidence']);
    if (prior['revision'] == null && prior['modifiedAt'] == null) {
      throw const AgentToolException(
        'existing_version_unverified',
        'The existing registration lacks matching Baidu version evidence. Its reading data was preserved.',
        statusCode: 409,
      );
    }
    if ((prior['size'] != null && prior['size'] != evidence['size']) ||
        (prior['revision'] != null &&
            prior['revision'] != evidence['revision']) ||
        (prior['revision'] == null &&
            prior['modifiedAt'] != evidence['modifiedAt'])) {
      throw const RemoteImportException('versionChanged');
    }
  }

  void _recordRegistration(
    String id,
    int index,
    LibraryEntry entry, {
    required bool created,
    required bool download,
  }) {
    final result = {
      'documentId': entry.document.id.value,
      'seriesId': entry.series.id.value,
      'publicationId': entry.publication.id.value,
      'created': created,
      'registered': true,
      'committedAt': DateTime.now().toUtc().toIso8601String(),
      'downloadRequested': download,
      if (created)
        'organizationRevision': _registrationRevision(entry.document.id),
      'link': DocumentResourceLink(entry.document.id).uri.toString(),
    };
    database.execute(
      "UPDATE agent_import_items SET state=?,result=? WHERE job_id=? AND position=? AND state='pending'",
      [
        created ? 'registered' : 'already_registered',
        jsonEncode(result),
        id,
        index,
      ],
    );
    if (database.updatedRows != 1) {
      throw _stale('The pending import item changed.');
    }
  }

  void _scheduleDownload(
    String id,
    int index,
    DocumentId documentId,
    bool download,
  ) {
    if (!download) return;
    String status;
    try {
      status = downloadQueue.enqueue(documentId).name;
    } catch (_) {
      status = 'queue_failed';
    }
    database.execute(
      "UPDATE agent_import_items SET result=json_set(result,'\$.downloadEnqueue',?) WHERE job_id=? AND position=?",
      [status, id, index],
    );
  }
}

String _remotePath(String path) {
  if (!path.startsWith('/') ||
      path.length > 4096 ||
      path.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
      (path != '/' &&
          path
              .split('/')
              .skip(1)
              .any((part) => part.isEmpty || part == '.' || part == '..'))) {
    throw _invalid(
      'Use an absolute Baidu account path without traversal segments.',
    );
  }
  return path;
}
