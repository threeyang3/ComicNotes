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
import '../notes/note_workspace_sources.dart';
import '../notes/portable_notes.dart';
import '../privacy/privacy_space_controller.dart';
import 'library_sync_codec.dart';
import 'portable_file_folder.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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
    PrivacySpaceController? privacy,
  }) : _localDirectory = localDirectory,
       _catalog = catalog,
       _notes = notes,
       _attachments = attachments,
       _links = links,
       _discovery = discovery,
       _folders = folders,
       _privacy = privacy;

  final Directory _localDirectory;
  final SqliteLibraryCatalog _catalog;
  final SqliteAnnotationStore _notes;
  final NoteAttachments _attachments;
  final SeriesRelatedLinksStore _links;
  final DiscoveryStore _discovery;
  final LibraryFolderLocations _folders;
  final PrivacySpaceController? _privacy;
  Timer? _timer;
  bool _fullRefreshPending = false;
  Future<void> _pending = Future<void>.value();
  bool _disposed = false;
  String? _localMessage;
  String? _localReadingMessage;
  String? _cloudMessage;

  String? get message => _localMessage ?? _localReadingMessage ?? _cloudMessage;

  void scheduleLocal({bool readingOnly = false}) {
    if (_disposed) return;
    _fullRefreshPending |= !readingOnly;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 1), () {
      final refreshReadingOnly = !_fullRefreshPending;
      _fullRefreshPending = false;
      unawaited(_refreshLocal(readingOnly: refreshReadingOnly));
    });
  }

  Future<void> refreshLocal() => _refreshLocal(readingOnly: false);

  Future<void> _refreshLocal({required bool readingOnly}) => _queue(() async {
    await _localDirectory.create(recursive: true);
    final folder = PortableFileFolder(_localDirectory.path);
    if (readingOnly) {
      await _writeReading(folder, tr('本机.json'));
      return null;
    }
    await _writeLibraryAndReading(folder, tr('本机.json'));
    final selection = _folders.notes;
    if (selection == null) {
      return _writeNotes(folder, folder.replaceIfMatches);
    }
    final selectedPath = selection.path;
    if (selectedPath == null) {
      return tr('笔记文件夹目前无法访问，请重新授权。');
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
  }, readingOnly: readingOnly);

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
    bool readingOnly = false,
  }) {
    _pending = _pending.then((_) async {
      if (_disposed || stillAuthorized?.call() == false) return;
      String? issue;
      try {
        issue = _privacy?.unavailable == true
            ? tr('隐私设置暂不可用，可读资料文件未更新。')
            : await task();
      } on Object catch (error) {
        debugPrint(
          'Unable to update portable library files: ${error.runtimeType}',
        );
        issue = tr('可读资料文件暂未更新。书库和笔记仍可在漫笺中查看。');
      }
      if (_disposed || stillAuthorized?.call() == false) return;
      final previous = message;
      if (stillAuthorized != null) {
        _cloudMessage = issue;
      } else if (readingOnly) {
        _localReadingMessage = issue;
      } else {
        _localMessage = issue;
        _localReadingMessage = null;
      }
      if (previous != message) notifyListeners();
    });
    return _pending;
  }

  Future<void> _writeLibraryAndReading(
    SyncFolderAccess folder,
    String filename,
  ) async {
    final allEntries = _catalog
        .exportLibraryEntries(includeSynced: true)
        .toList();
    final entries = [
      for (final entry in allEntries)
        if (_privacy?.isPrivate(entry.series.id) != true) entry,
    ];
    final privateDocuments = {
      for (final entry in allEntries)
        if (_privacy?.isPrivate(entry.series.id) == true) entry.document.id,
    };
    final series = _catalog
        .readSeriesMetadata(includeCatalogOnly: false)
        .where((work) => _privacy?.isPrivate(work.id) != true);
    final publicationsWithoutDocuments = _catalog
        .readPublicationsWithoutDocuments(includeCatalogOnly: false)
        .where(
          (publication) => _privacy?.isPrivate(publication.seriesId) != true,
        );
    final volumes = encodeLibraryEntries(entries);
    for (final row in volumes) {
      row.remove('locations');
      row.remove('baiduUpload');
    }
    final chapters = _catalog.exportChapterDirectories().where(
      (chapter) => !privateDocuments.contains(chapter.documentId),
    );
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
    await _writeReading(folder, filename);
  }

  Future<void> _writeReading(SyncFolderAccess folder, String filename) async {
    final titles = _catalog.readProgressTitles();
    final documents = {for (final title in titles) title.documentId: title};
    final privateDocuments = {
      for (final title in titles)
        if (_privacy?.isPrivate(title.seriesId) == true) title.documentId,
    };
    final progress = _catalog.readDocumentProgress(
      includeCatalogDocuments: false,
    );
    await _writeJson(folder, '阅读', filename, {
      'schemaVersion': 1,
      'progress': [
        for (final item in progress)
          if (!privateDocuments.contains(item.progress.documentId))
            {
              if (documents[item.progress.documentId] case final book?) ...{
                'work': book.work,
                'volume': book.volume,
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
    final states = _notes.readAllForSync().toList();
    final visibility = annotationVisibilityFor(
      _privacy,
      _catalog,
      _notes,
      sourceNotes: states.map((state) => state.note),
    );
    for (final state in states) {
      if (state.note.deletedAt != null || !visibility.includes(state.note)) {
        continue;
      }
      final book = _catalog.browseDocument(state.note.documentId);
      if (book != null && _privacy?.isPrivate(book.series.id) == true) continue;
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
      return trf('保留了 {externalEdits} 份在其他应用里编辑过的 Markdown。', {
        'externalEdits': externalEdits,
      });
    }
    return pending > 0
        ? trf('有 {pending} 条笔记的原图尚未就绪。', {'pending': pending})
        : null;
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
