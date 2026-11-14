part of 'agent_library_service.dart';

/// Application-managed ingress and output. Sandboxed imports can also use the
/// normal file picker to grant access to files outside this inbox.
class AgentFileWorkflows {
  const AgentFileWorkflows({
    required this.inbox,
    required this.output,
    required this.attachments,
    required this.libraryBackup,
    required this.localImporter,
  });

  final Directory inbox, output;
  final NoteAttachments attachments;
  final LibraryBackup libraryBackup;
  final LocalComicImporter Function() localImporter;

  Future<Directory> directory(Directory target) async {
    final type = await FileSystemEntity.type(target.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await target.create(recursive: true);
    }
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const AgentToolException(
        'directory_unavailable',
        'The Manjian Agent directory is unavailable.',
        statusCode: 409,
      );
    }
    return target;
  }
}

class _AgentFileJob {
  _AgentFileJob(this.kind, this.cancellable);

  final id = generateUuidV4();
  final String kind;
  final bool cancellable;
  final cancellation = CancellationController();
  String state = 'running';
  _Json? result;
  _Json? error;
  String? kindleSendId;
  int? completed, total;

  _Json describe() => {
    'jobId': id,
    'kind': kind,
    'state': state,
    'cancellable': state == 'running' && cancellable,
    'cancellationRequested': cancellation.token.isCancelled,
    if (completed != null) 'completed': completed,
    if (total != null) 'total': total,
    if (result != null) 'result': result,
    if (error != null) 'error': error,
  };

  Future<void> run(Future<_Json> Function() action) async {
    try {
      result = await action();
      state = result?['cancelled'] == true ? 'cancelled' : 'finished';
    } catch (failure) {
      if (cancellation.token.isCancelled) {
        state = 'cancelled';
      } else {
        state = 'failed';
        error = {
          'code': failure is AgentToolException
              ? failure.code
              : 'file_workflow_failed',
          'message': switch (failure) {
            AgentToolException(:final message) => message,
            KindleEpubException(:final message) => message,
            KindleMailException(:final message) => message,
            FormatException(:final message) => message,
            StateError(:final message) => message,
            PlatformException(:final message) =>
              message ?? 'The native Manjian operation failed.',
            _ => 'Manjian could not complete this file operation.',
          },
        };
      }
    }
  }
}

enum _AnnotationExportFormat { markdown, html }

enum _VolumeExportFormat { editorialJson, mangaTag, nativeCopy, kindleEpub }

enum _BackupScope { notes, library }

extension _AgentFileOperations on AgentLibraryService {
  AgentFileWorkflows get _fileWorkflows =>
      fileWorkflows ?? (throw _missing('file_workflows'));

  _Json _anyJob(_Json args) {
    final id = _requiredText(args, 'jobId', max: 128);
    return _fileJobs[id]?.describe() ?? _job(id);
  }

  _Json _cancelAnyJob(_Json args) {
    final id = _requiredText(args, 'jobId', max: 128);
    final job = _fileJobs[id];
    if (job == null) return _cancelJob(args);
    if (job.state == 'running') {
      if (!job.cancellable) {
        throw const AgentToolException(
          'job_not_cancellable',
          'This file operation cannot be cancelled once started.',
          statusCode: 409,
        );
      }
      job.cancellation.cancel();
    }
    return job.describe();
  }

  _Json _startFileJob(
    String kind,
    Future<_Json> Function(_AgentFileJob) action, {
    bool cancellable = true,
  }) {
    if (_fileJobs.values.any((job) => job.state == 'running')) {
      throw const AgentToolException(
        'file_workflow_busy',
        'Another Manjian file operation is still running.',
        statusCode: 409,
      );
    }
    if (_fileJobs.length >= 50) _fileJobs.remove(_fileJobs.keys.first);
    final job = _AgentFileJob(kind, cancellable);
    _fileJobs[job.id] = job;
    unawaited(job.run(() => action(job)));
    return job.describe();
  }

  List<String> _fileArguments(_Json args, String key, int limit) {
    final items = _array(args, key, max: limit);
    final result = [
      for (final item in items) _requiredText({key: item}, key, max: 256),
    ];
    if (result.isEmpty || result.toSet().length != result.length) {
      throw _invalid('$key must contain distinct values.');
    }
    return result;
  }

  _Json _exportAnnotations(_Json args) {
    _checkLibrary(args);
    final files = _fileWorkflows;
    final format =
        _enumArg(args, 'format', _AnnotationExportFormat.values) ??
        (throw _invalid('format is required.'));
    final ids = _fileArguments(args, 'annotationIds', 100);
    final notes = [for (final id in ids) _noteById(AnnotationId(id))];
    if (notes.any((note) => note.deletedAt != null)) {
      throw _invalid('Restore recycled annotations before exporting them.');
    }
    final title = _text(args, 'title', max: 300) ?? '漫画笔记';
    return _startFileJob('export_annotations', (job) async {
      final output = await files.directory(files.output);
      final sourceTitles = <String, String>{
        for (final id in notes.map((note) => note.documentId).toSet())
          if (catalog.browseDocument(id) case final entry?)
            id.value: volumeDisplayName(entry, includeSeries: true),
      };
      Future<ResolvedAnnotationImage> resolve(Annotation note) =>
          resolveNoteExportImage(
            note,
            attachments: files.attachments,
            lookup: catalog.browseDocument,
            openDocument: (id) => _openFileDocument(id, job),
          );

      final (directory, path, count, warnings) = switch (format) {
        _AnnotationExportFormat.markdown =>
          switch (await AnnotationExportService(resolveImage: resolve).export(
            destination: output.path,
            title: title,
            annotations: notes,
            sourceTitles: sourceTitles,
            isCancelled: () => job.cancellation.token.isCancelled,
          )) {
            final value => (
              value.directory,
              value.markdownPath,
              value.annotationCount,
              value.warnings,
            ),
          },
        _AnnotationExportFormat.html => switch (await NoteHtmlExportService(
          resolveImage: resolve,
        ).export(
          destination: output.path,
          title: title,
          annotations: notes,
          sourceTitles: sourceTitles,
          isCancelled: () => job.cancellation.token.isCancelled,
        )) {
          final value => (
            value.directory,
            value.htmlPath,
            value.annotationCount,
            value.warnings,
          ),
        },
      };
      return {
        'directory': directory,
        'path': path,
        'annotationCount': count,
        'warnings': warnings,
      };
    });
  }

  Future<ComicDocument> _openFileDocument(DocumentId id, _AgentFileJob job) {
    job.cancellation.token.throwIfCancelled();
    final open = preparations.openRawCancellable;
    return open == null
        ? preparations.openRaw(id)
        : open(id, cancellation: job.cancellation.token);
  }

  _Json _exportVolume(_Json args) {
    _checkLibrary(args);
    final files = _fileWorkflows;
    final entry = _document(args);
    final format =
        _enumArg(args, 'format', _VolumeExportFormat.values) ??
        (throw _invalid('format is required.'));
    final expectedRevision = _text(args, 'expectedRevision', max: 64);
    final title =
        _text(args, 'title', max: 300) ??
        volumeDisplayName(entry, includeSeries: true, includeVolumeTitle: true);
    final byteLimit =
        _integer(args, 'byteLimit', min: 1, max: kindleAttachmentLimit - 1) ??
        kindleAttachmentLimit - 1;
    const defaults = KindleOptions();
    final options = KindleOptions(
      size: _enumArg(args, 'size', KindleSize.values) ?? defaults.size,
      spread: _enumArg(args, 'spread', KindleSpread.values) ?? defaults.spread,
      cover: _enumArg(args, 'cover', KindleCover.values) ?? defaults.cover,
    );
    return _startFileJob('export_volume', (job) async {
      final output = await files.directory(files.output);
      final destination = await output.createTemp('volume-');
      try {
        return await _writeVolume(
          entry,
          format,
          destination,
          title,
          expectedRevision,
          options,
          byteLimit,
          job,
        );
      } catch (_) {
        await destination.delete(recursive: true);
        rethrow;
      }
    });
  }

  Future<_Json> _writeVolume(
    LibraryEntry entry,
    _VolumeExportFormat format,
    Directory destination,
    String title,
    String? expectedRevision,
    KindleOptions options,
    int byteLimit,
    _AgentFileJob job,
  ) async {
    final id = entry.document.id;
    final snapshotsOnly = format == _VolumeExportFormat.editorialJson;
    final requiresLocal =
        !snapshotsOnly && format != _VolumeExportFormat.kindleEpub;
    if (requiresLocal && await editorialLocalPath(entry) == null) {
      throw const AgentToolException(
        'local_copy_required',
        'Download or import this volume before exporting a native copy or a MangaTag sidecar.',
        statusCode: 409,
      );
    }
    final document = snapshotsOnly
        ? editorialCatalogSnapshot(catalog, id)
        : await _openFileDocument(id, job);
    try {
      if (format == _VolumeExportFormat.kindleEpub) {
        final path = File(
          p.join(
            destination.path,
            '${AnnotationExportService.filename(title)}.epub',
          ),
        );
        final coverUri = entry.publication.coverUri;
        Uint8List? cover;
        if (coverUri?.scheme == 'file') {
          try {
            cover = await File.fromUri(coverUri!).readAsBytes();
          } on FileSystemException {
            // Match the Kindle window's fallback to the file's own cover.
          }
        }
        final bytes = await writeKindleEpub(
          document: document,
          output: path,
          title: title,
          author: entry.series.author,
          byteLimit: byteLimit,
          cancellation: job.cancellation.token,
          options: options,
          coverOverride: cover,
          onPage: (completed, total) {
            job.completed = completed;
            job.total = total;
          },
        );
        return {
          'format': format.name,
          'documentId': id.value,
          'title': title,
          'path': path.path,
          'bytes': bytes,
          'sha256': (await sha256.bind(path.openRead()).first).toString(),
        };
      }

      final current =
          catalog.browseDocument(id) ?? (throw _missing('document'));
      final localPath = snapshotsOnly
          ? null
          : await editorialLocalPath(current);
      if (!snapshotsOnly && localPath == null) {
        throw const AgentToolException(
          'local_copy_required',
          'Download or import this volume before exporting a native copy or a MangaTag sidecar.',
          statusCode: 409,
        );
      }
      final session = EditorialSession(
        catalog: catalog,
        document: document,
        native: NativeEditorial(),
        localPath: localPath,
        readable: !snapshotsOnly,
      );
      if (expectedRevision != null &&
          session.state.revision != expectedRevision) {
        throw _stale('The saved editorial revision has changed.');
      }
      bool isCurrent() => !job.cancellation.token.isCancelled;
      job.cancellation.token.throwIfCancelled();
      final String path;
      switch (format) {
        case _VolumeExportFormat.editorialJson:
          path = p.join(destination.path, 'comic-editorial.json');
          await File(path).writeAsString(session.exportJSON(), flush: true);
        case _VolumeExportFormat.mangaTag:
          final data = await session.mangaTagJSON(isCurrent: isCurrent);
          job.cancellation.token.throwIfCancelled();
          path = p.join(destination.path, 'comic.mangatag.json');
          await File(path).writeAsString(data, flush: true);
        case _VolumeExportFormat.nativeCopy:
          path = await session.publishCopyPair(
            destination.path,
            isCurrent: isCurrent,
          );
        default:
          throw StateError('Unsupported editorial export.');
      }
      return {
        'documentId': id.value,
        'revision': session.state.revision,
        'path': path,
        if (format == _VolumeExportFormat.nativeCopy)
          'sidecarPath': '$path.mangatag.json',
      };
    } finally {
      await document.close();
    }
  }

  _Json _sendKindleEpub(_Json args) {
    _checkLibrary(args);
    final sourceId = _requiredText(args, 'exportJobId', max: 128);
    final source = _fileJobs[sourceId];
    final result = source?.result;
    if (source?.state != 'finished' || result?['format'] != 'kindleEpub') {
      throw _invalid('Use the job ID of a finished Kindle EPUB export.');
    }
    final export = source!;
    if (export.kindleSendId case final sendId?) {
      return _fileJobs[sendId]?.describe() ??
          {'jobId': sendId, 'state': 'expired'};
    }
    final send = _startFileJob('send_kindle_epub', (_) async {
      const mail = KindleMail();
      final settings = await mail.read();
      if (settings == null) {
        throw const AgentToolException(
          'kindle_not_configured',
          'Configure Kindle delivery and QQ email in Manjian settings first.',
          statusCode: 409,
        );
      }
      final file = File(result!['path'] as String);
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.file ||
          await file.length() != result['bytes']) {
        throw _stale('The EPUB has changed or been removed. Export it again.');
      }
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-agent-kindle-',
      );
      try {
        final attachment = await file.copy(
          p.join(workspace.path, p.basename(file.path)),
        );
        if ((await sha256.bind(attachment.openRead()).first).toString() !=
            result['sha256']) {
          throw _stale('The EPUB has changed. Export it again before sending.');
        }
        await mail.send(settings, attachment, result['title'] as String);
        return {'state': 'smtpAccepted', 'documentId': result['documentId']};
      } finally {
        await workspace.delete(recursive: true);
      }
    }, cancellable: false);
    export.kindleSendId = send['jobId'] as String;
    return send;
  }

  _Json _scanVolumeChapters(_Json args) {
    _checkLibrary(args);
    final ids = _fileArguments(
      args,
      'documentIds',
      20,
    ).map(DocumentId.new).toList();
    final language = _text(args, 'ocrLanguage', max: 32);
    final tocIndex = _integer(args, 'tocPageIndex', min: 0, max: 1000000);
    if (tocIndex != null && (ids.length != 1 || language == null)) {
      throw _invalid(
        'Selecting an OCR page requires one volume and ocrLanguage.',
      );
    }
    for (final id in ids) {
      if (catalog.browseDocument(id) == null) throw _missing('document');
    }
    return _startFileJob('scan_volume_chapters', (job) async {
      final native = NativeEditorial();
      if (language != null &&
          !(await native.capabilities()).languages.contains(language)) {
        throw _invalid('The requested OCR language is unavailable.');
      }
      final items = <_Json>[];
      job.total = ids.length;
      job.completed = 0;
      for (final id in ids) {
        if (job.cancellation.token.isCancelled) break;
        try {
          items.add(await _scanChapters(id, native, language, tocIndex, job));
        } on AgentToolException catch (error) {
          items.add({
            'documentId': id.value,
            'error': {'code': error.code, 'message': error.message},
          });
        } catch (_) {
          if (job.cancellation.token.isCancelled) break;
          items.add({
            'documentId': id.value,
            'error': {
              'code': 'chapter_scan_failed',
              'message': 'Manjian could not scan this volume.',
            },
          });
        }
        job.completed = items.length;
      }
      return {
        'items': items,
        'cancelled':
            job.cancellation.token.isCancelled && items.length < ids.length,
      };
    });
  }

  Future<_Json> _scanChapters(
    DocumentId id,
    NativeEditorial native,
    String? language,
    int? tocIndex,
    _AgentFileJob job,
  ) async {
    final entry = catalog.browseDocument(id) ?? (throw _missing('document'));
    final path = await editorialLocalPath(entry);
    if (path == null) {
      throw const AgentToolException(
        'local_copy_required',
        'Download or import this volume before scanning the table of contents.',
        statusCode: 409,
      );
    }
    final document = await _openFileDocument(id, job);
    try {
      final session = EditorialSession(
        catalog: catalog,
        document: document,
        native: native,
        localPath: path,
      );
      if (tocIndex != null && tocIndex >= document.pageCount) {
        throw _invalid('tocPageIndex is outside the document.');
      }
      final embedded = tocIndex == null
          ? await session.readEmbeddedEpubChapters()
          : const <ComicChapter>[];
      final scan = embedded.isEmpty && language != null
          ? await scanChapterToc(
              document: document,
              native: native,
              language: language,
              tocIndex: tocIndex,
              isCancelled: () => job.cancellation.token.isCancelled,
            )
          : null;
      final items = <_Json>[
        for (final chapter in embedded)
          {
            'title': chapter.title,
            'pageIndex': chapter.pageIndex,
            'evidence': 'EPUB 原生目录',
          },
        for (final chapter in scan?.chapters ?? const <AlignedChapter>[])
          {
            'title': chapter.toc.title,
            'printedPage': chapter.toc.printedPage,
            'pageIndex': chapter.pageIndex,
            'evidence': chapter.evidence,
          },
      ];
      return {
        'documentId': id.value,
        'fingerprint': document.fingerprint,
        'revision': session.state.revision,
        'tocPageIndex': scan?.pageIndex,
        'requiresReview': true,
        'items': items,
      };
    } finally {
      await document.close();
    }
  }

  _Json _createBackup(_Json args) {
    _checkLibrary(args);
    final files = _fileWorkflows;
    final scope =
        _enumArg(args, 'scope', _BackupScope.values) ??
        (throw _invalid('scope is required.'));
    return _startFileJob('create_backup', (job) async {
      final output = await files.directory(files.output);
      if (scope == _BackupScope.library) {
        if (downloadQueue.offline.active != null ||
            downloadQueue.active != null ||
            (downloadQueue.running &&
                downloadQueue.items.any(
                  (item) => item.state == DownloadQueueState.waiting,
                ))) {
          throw const AgentToolException(
            'downloads_active',
            'Wait for the download queue to finish before backing up the library.',
            statusCode: 409,
          );
        }
        final path = await files.libraryBackup.create(output.path);
        return {'directory': path, 'manifestPath': p.join(path, 'backup.json')};
      }
      final backup = await NoteBackup(
        store: annotations,
        attachments: files.attachments,
        catalog: catalog,
      ).create(output.path);
      return {
        'directory': backup.directory,
        'manifestPath': p.join(backup.directory, 'notes-backup.json'),
        'annotationCount': backup.noteCount,
        'warnings': backup.warnings,
      };
    }, cancellable: false);
  }

  Future<_Json> _storageUsage(_Json args) async {
    _checkLibrary(args);
    final storage = localStorage ?? (throw _missing('local_storage'));
    final usage = await storage.measure();
    return {
      'installationBytes': usage.installationBytes,
      'libraryBytes': usage.libraryBytes,
      'importedBytes': usage.importedBytes,
      'offlineBytes': usage.offlineBytes,
      'notesBytes': usage.notesBytes,
      'cacheBytes': {
        for (final item in usage.cacheBytes.entries) item.key.name: item.value,
      },
      'totalBytes': usage.totalBytes,
      'incomplete': usage.incomplete,
    };
  }

  Future<_Json> _clearCache(_Json args) async {
    _checkLibrary(args);
    final storage = localStorage ?? (throw _missing('local_storage'));
    final kind =
        _enumArg(args, 'kind', StorageCacheKind.values) ??
        (throw _invalid('kind is required.'));
    final result = await storage.clearCache(kind);
    return {'kind': kind.name, 'state': result.name};
  }

  Future<_Json> _getLocalImportInbox(_Json args) async {
    _checkLibrary(args);
    final files = _fileWorkflows;
    final inbox = await files.directory(files.inbox);
    final (offset, limit) = _page(args);
    final names = [
      await for (final entry in inbox.list(followLinks: false))
        if (entry is File && isLocalComicPath(entry.path))
          p.basename(entry.path),
    ]..sort();
    return {
      'directory': inbox.path,
      'fileNames': names.skip(offset).take(limit).toList(),
      'nextOffset': names.length > offset + limit ? offset + limit : null,
    };
  }

  Future<_Json> _importLocalFiles(_Json args) async {
    _checkLibrary(args);
    final files = _fileWorkflows;
    final names = _fileArguments(args, 'fileNames', 100);
    for (final name in names) {
      if (p.basename(name) != name ||
          name.contains(RegExp(r'[\\\x00-\x1F\x7F]')) ||
          !isLocalComicPath(name)) {
        throw _invalid('Supply comic basenames from the Manjian import inbox.');
      }
    }
    final inbox = await files.directory(files.inbox);
    for (final name in names) {
      if (await FileSystemEntity.type(
            p.join(inbox.path, name),
            followLinks: false,
          ) !=
          FileSystemEntityType.file) {
        throw _missing('inbox_file');
      }
    }
    return _startFileJob('import_local_files', (job) async {
      final importer = files.localImporter();
      final results = <_Json>[];
      final token = job.cancellation.token;
      job.total = names.length;
      job.completed = 0;
      for (final name in names) {
        if (token.isCancelled) break;
        final path = p.join(inbox.path, name);
        try {
          if (await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file) {
            throw _missing('inbox_file');
          }
          final imported = await importer.importFile(path, cancellation: token);
          results.add({
            'fileName': name,
            'state': imported.existing ? 'already_registered' : 'registered',
            'documentId': imported.entry.document.id.value,
            'resource': _describe(imported.entry),
          });
        } catch (_) {
          if (token.isCancelled) break;
          results.add({'fileName': name, 'state': 'failed'});
        }
        job.completed = results.length;
      }
      var folderPreferencesSaved = true;
      try {
        readerPreferences?.rememberDocumentFolders({
          for (final entry in importer.importedOrigins.entries)
            entry.key: FolderLocation.local(inbox.path),
        });
      } catch (_) {
        folderPreferencesSaved = false;
      }
      return {
        'items': results,
        'folderPreferencesSaved': folderPreferencesSaved,
        'cancelled': token.isCancelled && results.length < names.length,
      };
    });
  }

  _Json _listAnnotationTags(_Json args) {
    _checkLibrary(args);
    final (offset, limit) = _page(args);
    final counts = NoteService(
      annotations,
    ).tagCounts(kinds: [?_enumArg(args, 'kind', AnnotationKind.values)]);
    final names = counts.keys.toList()..sort();
    return {
      'items': [
        for (final name in names.skip(offset).take(limit))
          {'name': name, 'annotationCount': counts[name]},
      ],
      'nextOffset': names.length > offset + limit ? offset + limit : null,
    };
  }

  _Json _mergeAnnotationTags(_Json args) {
    _checkLibrary(args);
    final sources = _fileArguments(
      args,
      'sources',
      50,
    ).map((tag) => tag.trim()).toList();
    final target = _requiredText(args, 'target', max: 128).trim();
    if ([...sources, target].any((tag) => tag.runes.length > 64)) {
      throw _invalid('Tags must be at most 64 characters.');
    }
    final notes = NoteService(annotations).mergeTags(
      sources,
      target,
      kinds: [?_enumArg(args, 'kind', AnnotationKind.values)],
    );
    if (notes.isNotEmpty) onAnnotationsChanged?.call();
    return {'target': target, 'changedCount': notes.length};
  }
}
