import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import '../../platform/library_folder_locations.dart';
import '../discovery/discovery_store.dart';
import '../library/series_related_links_store.dart';
import '../notes/note_attachments.dart';
import '../notes/portable_notes.dart';
import 'library_sync_codec.dart';
import 'portable_file_folder.dart';

/// Writes files that can be kept and read independently of the app.
/// These files do not participate in the database merge protocol.
class PortableLibraryArchive extends ChangeNotifier {
  PortableLibraryArchive({
    required Directory localDirectory,
    required SqliteLibraryCatalog catalog,
    required SqliteAnnotationStore notes,
    required NoteAttachments attachments,
    required SeriesRelatedLinksStore links,
    required DiscoveryStore discovery,
    required LibraryFolderLocations folders,
  }) : _localDirectory = localDirectory,
       _catalog = catalog,
       _notes = notes,
       _attachments = attachments,
       _links = links,
       _discovery = discovery,
       _folders = folders;

  final Directory _localDirectory;
  final SqliteLibraryCatalog _catalog;
  final SqliteAnnotationStore _notes;
  final NoteAttachments _attachments;
  final SeriesRelatedLinksStore _links;
  final DiscoveryStore _discovery;
  final LibraryFolderLocations _folders;
  Timer? _timer;
  Future<void> _pending = Future<void>.value();
  bool _disposed = false;
  String? _localMessage;
  String? _cloudMessage;

  String? get message => _localMessage ?? _cloudMessage;

  void scheduleLocal() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 1), () {
      unawaited(refreshLocal());
    });
  }

  Future<void> refreshLocal() => _queue(() async {
    await _localDirectory.create(recursive: true);
    final folder = PortableFileFolder(_localDirectory.path);
    await _writeLibraryAndReading(folder, '本机.json');
    final selection = _folders.notes;
    if (selection == null) {
      return _writeNotes(folder, folder.replaceIfMatches);
    }
    final selectedPath = selection.path;
    if (selectedPath == null) {
      return '笔记文件夹目前无法访问，请重新授权。';
    }
    final selected = PortableFileFolder(selectedPath);
    return _writeNotes(
      selected,
      (path, expected, replacement) => _folders.replaceNoteIfMatches(
        selection.id,
        path,
        expected,
        replacement,
      ),
    );
  });

  /// Every device owns its readable catalog and progress file, just as it
  /// owns its sync manifest. The shared Markdown writer checks note revisions.
  Future<void> refreshCloud(
    SyncFolderAccess folder,
    PortableNoteReplace replaceNote,
    String deviceId, {
    required bool Function() stillAuthorized,
  }) => _queue(() async {
    await _writeLibraryAndReading(folder, '$deviceId.json');
    return _writeNotes(folder, replaceNote);
  }, stillAuthorized: stillAuthorized);

  Future<void> _queue(
    Future<String?> Function() task, {
    bool Function()? stillAuthorized,
  }) {
    _pending = _pending.then((_) async {
      if (_disposed || stillAuthorized?.call() == false) return;
      String? issue;
      try {
        issue = await task();
      } on Object catch (error) {
        debugPrint(
          'Unable to update portable library files: ${error.runtimeType}',
        );
        issue = '可读资料文件暂未更新。书库和笔记仍可在漫笺中查看。';
      }
      if (_disposed || stillAuthorized?.call() == false) return;
      final previous = message;
      if (stillAuthorized == null) {
        _localMessage = issue;
      } else {
        _cloudMessage = issue;
      }
      if (previous != message) notifyListeners();
    });
    return _pending;
  }

  Future<void> _writeLibraryAndReading(
    SyncFolderAccess folder,
    String filename,
  ) async {
    final entries = _catalog.exportLibraryEntries(includeSynced: true).toList();
    final series = _catalog.readSeriesMetadata(includeCatalogOnly: false);
    final publicationsWithoutDocuments = _catalog
        .readPublicationsWithoutDocuments(includeCatalogOnly: false);
    final progress = _catalog.readDocumentProgress(
      includeCatalogDocuments: false,
    );
    final documents = {for (final entry in entries) entry.document.id: entry};
    final volumes = encodeLibraryEntries(entries);
    for (final row in volumes) {
      row.remove('locations');
      row.remove('baiduUpload');
    }
    final chapters = _catalog.exportChapterDirectories();
    await _writeJson(folder, '书库', filename, {
      'schemaVersion': 1,
      'series': [
        for (final work in series)
          {
            'id': work.id.value,
            'title': work.title,
            'author': work.author,
            'description': work.description,
            if (_discovery.metadata(work.id.value) case final metadata?)
              'publicationMetadata': {
                for (final field in ['publisher', 'tags', 'date', 'name'])
                  if (metadata[field] != null) field: metadata[field],
              },
            'links': [
              for (final link in _links.linksFor(work.id))
                {'id': link.id, 'url': link.url, 'label': link.label},
            ],
          },
      ],
      'volumes': volumes,
      'publicationsWithoutDocuments': [
        for (final publication in publicationsWithoutDocuments)
          {
            'id': publication.id.value,
            'seriesId': publication.seriesId.value,
            'title': publication.title,
            'fullTitle': publication.fullTitle,
            'hasDisplayTitle': publication.hasDisplayTitle,
            'type': publication.type.name,
            'number': publication.number,
            'sortOrder': publication.sortOrder,
            'releaseDate': publication.releaseDate?.toUtc().toIso8601String(),
          },
      ],
      'chapterDirectories': [
        for (final directory in chapters) directory.toJson(),
      ],
    });
    await _writeJson(folder, '阅读', filename, {
      'schemaVersion': 1,
      'progress': [
        for (final item in progress)
          {
            if (documents[item.progress.documentId] case final book?) ...{
              'work': book.series.title,
              'volume': book.publication.title,
            },
            'documentId': item.progress.documentId.value,
            'format': item.format,
            'fingerprint': item.fingerprint,
            'pageCount': item.pageCount,
            'page': item.progress.pageIndex + 1,
            'completed': item.progress.completed,
            'updatedAt': item.progress.updatedAt.toUtc().toIso8601String(),
          },
      ],
    });
  }

  Future<String?> _writeNotes(
    SyncFolderAccess folder,
    PortableNoteReplace replace,
  ) async {
    final writer = PortableNotesWriter(
      folder: folder,
      attachments: _attachments,
      replaceIfMatches: replace,
    );
    var externalEdits = 0;
    var pending = 0;
    for (final state in _notes.readAllForSync()) {
      if (state.note.deletedAt != null) continue;
      final book = _catalog.browseDocument(state.note.documentId);
      final result = await writer.write(
        state.note,
        edition: book?.edition,
        fingerprint: book?.document.fingerprint,
      );
      if (result.status == PortableNoteWriteStatus.externalChange) {
        externalEdits++;
      }
      if (result.status == PortableNoteWriteStatus.awaitingAttachment) {
        pending++;
      }
    }
    if (externalEdits > 0) {
      return '保留了 $externalEdits 份在其他应用里编辑过的 Markdown。';
    }
    return pending > 0 ? '有 $pending 条笔记的原图尚未就绪。' : null;
  }

  Future<void> _writeJson(
    SyncFolderAccess folder,
    String directory,
    String filename,
    Map<String, Object?> value,
  ) async {
    await folder.createDirectory([directory]);
    final path = [directory, filename];
    final bytes = Uint8List.fromList(
      utf8.encode('${const JsonEncoder.withIndent('  ').convert(value)}\n'),
    );
    const maximum = WebDavSyncStorage.maximumManifestBytes;
    if (bytes.length > maximum) {
      throw StateError('Portable data file exceeds supported size');
    }
    final existing = await folder.read(path, maxBytes: maximum);
    if (!listEquals(existing, bytes)) {
      await folder.write(path, bytes, createOnly: false);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
