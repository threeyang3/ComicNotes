import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicChapter, ComicDocument, ComicDocumentException;
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart'
    show ReaderLineEnhancement, ReaderPreferences;
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../backup/library_backup.dart';
import '../editorial/chapter_alignment.dart';
import '../editorial/editorial_catalog_document.dart';
import '../editorial/editorial_entry.dart' show editorialLocalPath;
import '../editorial/editorial_session.dart';
import '../editorial/online_metadata_client.dart';
import '../editorial/online_metadata_match.dart';
import '../folders/folder_settings.dart';
import '../kindle/kindle_epub.dart';
import '../kindle/kindle_mail.dart';
import '../kindle/kindle_options.dart';
import '../library/library_resource_link.dart';
import '../library/library_storage.dart';
import '../library/local_comic_import.dart';
import '../library/publication_names.dart';
import '../library/series_related_links_store.dart';
import '../library/series_resource_overview.dart';
import '../library/volume_display_name.dart';
import '../notes/note_attachments.dart';
import '../notes/note_backup.dart';
import '../notes/note_export_service.dart';
import '../notes/note_html_export_service.dart';
import '../notes/note_previews.dart' show resolveNoteExportImage;
import '../notes/note_source_link.dart';
import '../notes/note_workspace_sources.dart' show annotationVisibilityFor;
import '../offline/download_queue.dart';
import '../privacy/privacy_space_controller.dart';
import '../reading_stats/reading_statistics_store.dart';
import '../reader/reader_preferences_store.dart';
import '../reviews/personal_review.dart';
import '../reviews/personal_review_store.dart';
import '../settings/app_preferences.dart';
import '../settings/local_storage_service.dart';
import '../sources/remote_preparation_controller.dart';
import '../sources/sources_controller.dart' show BrowseSourceInfo;
import '../sync/nutstore_sync.dart';
import 'agent_server.dart';

part 'agent_annotations.dart';
part 'agent_file_workflows.dart';
part 'agent_imports.dart';
part 'agent_library_changes.dart';
part 'agent_workflows.dart';

typedef _Json = Map<String, Object?>;
const _agentCloudProviders = {
  'baidu',
  'nutstore',
  'webdav',
  'onedrive',
  'quark',
  '115',
};

enum AgentWorkflow {
  home,
  library,
  wantToRead,
  downloaded,
  localImports,
  tags,
  notes,
  statistics,
  sources,
  search,
  importFiles,
  importFolder,
  downloadQueue,
  settings,
  readingSettings,
  accountSettings,
  dataSettings,
  cloudAccounts,
  bangumi,
  kindleSettings,
  nutstoreSync,
  icloudSync,
  uploadSettings,
  backup,
  localStorage,
  fileAssociations,
  agentSettings,
  editorial,
  matchMetadata,
  reviewSeriesChapters,
  kindleSend,
  cropCover,
  renameVolume,
  renameSeriesVolumes,
  cropSeriesVolumes,
  removeDownload,
  removeLocalImport,
  attachLocalFile,
  fileLocations,
  editSeries,
  readVolume,
  folderSettings,
  reviewVolume,
  remarkVolume,
  uploadVolume,
  deleteVolume,
  exportNotesMarkdown,
  exportNotesHtml,
  exportNotesEagle,
  publishNotes,
  backupNotes,
  restoreNotes,
  noteTags,
  noteTrash;

  bool get requiresDocument => switch (this) {
    editorial ||
    matchMetadata ||
    reviewSeriesChapters ||
    kindleSend ||
    cropCover ||
    renameVolume ||
    renameSeriesVolumes ||
    cropSeriesVolumes ||
    removeDownload ||
    removeLocalImport ||
    attachLocalFile ||
    fileLocations ||
    editSeries ||
    readVolume ||
    folderSettings ||
    reviewVolume ||
    remarkVolume ||
    uploadVolume ||
    deleteVolume => true,
    _ => false,
  };
}

class AgentLibraryService {
  AgentLibraryService({
    required this.catalog,
    required this.annotations,
    required this.database,
    required this.registry,
    required this.accounts,
    required this.importer,
    required this.preparations,
    required this.downloadQueue,
    required this.links,
    required this.syncConfigured,
    required this.openResource,
    this.lastSyncSnapshotAt,
    this.nutstoreSync,
    this.openWorkflow,
    this.browseSources,
    this.createMetadataSearcher = OnlineMetadataClient.new,
    this.appPreferences,
    this.readerPreferences,
    this.onAnnotationsChanged,
    this.fileWorkflows,
    this.localStorage,
    this.privacy,
    PersonalReviewStore? personalReviews,
    ReadingStatisticsStore? readingStatistics,
  }) : personalReviews = personalReviews ?? PersonalReviewStore(database),
       readingStatistics =
           readingStatistics ?? ReadingStatisticsStore(database) {
    database.execute(
      'INSERT OR IGNORE INTO agent_library_identity VALUES (1, ?)',
      [generateUuidV4()],
    );
    _libraryId =
        database.select('SELECT id FROM agent_library_identity').single['id']
            as String;
  }

  final SqliteLibraryCatalog catalog;
  final AnnotationStore annotations;
  final Database database;
  final SourceRegistry registry;
  final SourceAccountStore accounts;
  final AddRemotePublication importer;
  final RemotePreparationController preparations;
  final DownloadQueue downloadQueue;
  final SeriesRelatedLinksStore links;
  final bool Function() syncConfigured;
  final DateTime? Function()? lastSyncSnapshotAt;
  final Future<void> Function(Uri) openResource;
  final PersonalReviewStore personalReviews;
  final ReadingStatisticsStore readingStatistics;
  final NutstoreSyncController? nutstoreSync;
  final Future<void> Function(AgentWorkflow, DocumentId?)? openWorkflow;
  final List<BrowseSourceInfo> Function()? browseSources;
  final OnlineMetadataSearcher Function() createMetadataSearcher;
  final AppPreferencesStore? appPreferences;
  final ReaderPreferencesStore? readerPreferences;
  final void Function()? onAnnotationsChanged;
  final AgentFileWorkflows? fileWorkflows;
  final LocalStorageService? localStorage;
  final PrivacySpaceController? privacy;
  final _fileJobs = <String, _AgentFileJob>{};
  late final String _libraryId;
  final _running = <String, CancellationController>{};
  String get _syncState => syncConfigured() ? 'pending' : 'notConfigured';

  String _syncFor(Object? timestamp) {
    final published = lastSyncSnapshotAt?.call();
    final committed = timestamp is String ? DateTime.tryParse(timestamp) : null;
    if (syncConfigured() &&
        published != null &&
        committed != null &&
        !published.isBefore(committed)) {
      return 'published';
    }
    return _syncState;
  }

  Future<Map<String, Object?>> call(
    String tool,
    Map<String, Object?> args,
  ) async {
    final scope = privacy;
    if (scope != null &&
        (scope.unavailable || scope.hiddenSeriesIds.isNotEmpty) &&
        !_publicTools.contains(tool)) {
      // Batch jobs may replay captured plans, emit file archives or return
      // provider paths. An unlocked window never authorizes those MCP calls.
      throw const AgentToolException(
        'privacy_scope_unavailable',
        'This operation requires access to the complete Manjian library.',
        statusCode: 403,
      );
    }
    return _call(tool, args);
  }

  static const _publicTools = {
    'get_library_info',
    'list_sources',
    'search_library',
    'get_series',
    'list_annotations',
    'get_personal_review',
    'get_reading_statistics',
    'open_resource',
    'list_shelves',
    'get_document',
    'list_document_pages',
    'search_annotations',
    'get_annotation',
    'create_annotation',
    'change_annotation',
    'set_reading_progress',
    'save_personal_review',
    'get_library_remark',
    'save_library_remark',
    'list_downloads',
    'get_sync_status',
    'sync_now',
    'list_annotation_tags',
    'merge_annotation_tags',
    'get_preferences',
    'set_preferences',
  };

  bool _seriesIsPublic(SeriesId id) => privacy?.isPrivate(id) != true;

  LibraryEntry? _publicDocument(DocumentId id) {
    final entry = catalog.browseDocument(id);
    return entry == null || !_seriesIsPublic(entry.series.id) ? null : entry;
  }

  AnnotationVisibility get _annotationVisibility =>
      annotationVisibilityFor(privacy, catalog, annotations);

  Future<_Json> _call(String tool, _Json args) async => switch (tool) {
    'get_library_info' => {
      'apiVersion': 1,
      'capabilityVersion': 5,
      'libraryId': _libraryId,
      'connected': true,
      'syncConfigured': syncConfigured(),
    },
    'list_sources' => _listSources(),
    'search_library' => _search(args),
    'get_series' => _getSeries(args),
    'list_annotations' => _listAnnotations(args),
    'get_personal_review' => _getPersonalReview(args),
    'get_reading_statistics' => _getReadingStatistics(args),
    'open_resource' => await _open(args),
    'preview_imports' => await _previewImports(args),
    'commit_imports' => _commitImports(args),
    'get_job' => _anyJob(args),
    'cancel_job' => _cancelAnyJob(args),
    'retry_job' => _retryJob(args),
    'preview_library_changes' => _previewChanges(args),
    'preview_volume_names' => _previewVolumeNames(args),
    'apply_library_changes' => _applyChanges(args),
    'undo_operation' => _undo(args),
    'list_shelves' => _listShelves(args),
    'get_document' => _getDocument(args),
    'list_document_pages' => _listPages(args),
    'search_annotations' => _searchNotes(args),
    'get_annotation' => _getNote(args),
    'create_annotation' => _createNote(args),
    'change_annotation' => _changeNote(args),
    'set_reading_progress' => _setProgress(args),
    'save_personal_review' => _saveReview(args),
    'get_library_remark' => _libraryRemark(args, write: false),
    'save_library_remark' => _libraryRemark(args, write: true),
    'get_editorial' => await _getEditorialWithSource(args),
    'fill_mangatag_metadata' => _fillMangaTagMetadata(args),
    'save_editorial' => _saveEditorial(args),
    'list_downloads' => _downloads(args),
    'manage_downloads' => _manageDownloads(args),
    'get_sync_status' => _syncStatus(args),
    'sync_now' => await _syncNow(args),
    'open_workflow' => await _openWorkflow(args),
    'browse_source' => await _browseSource(args),
    'search_volume_metadata' => await _searchVolumeMetadata(args),
    'export_annotations' => _exportAnnotations(args),
    'export_volume' => _exportVolume(args),
    'scan_volume_chapters' => _scanVolumeChapters(args),
    'send_kindle_epub' => _sendKindleEpub(args),
    'create_backup' => _createBackup(args),
    'get_storage_usage' => await _storageUsage(args),
    'clear_cache' => await _clearCache(args),
    'get_local_import_inbox' => await _getLocalImportInbox(args),
    'import_local_files' => await _importLocalFiles(args),
    'list_annotation_tags' => _listAnnotationTags(args),
    'merge_annotation_tags' => _mergeAnnotationTags(args),
    'get_preferences' => _getPreferences(args),
    'set_preferences' => _setPreferences(args),
    _ => throw const AgentToolException(
      'unknown_tool',
      'Unknown Manjian tool.',
      statusCode: 404,
    ),
  };

  _Json _listSources() => {
    'sources': [
      for (final row in accounts.all())
        if (row.provider != 'quark' ||
            browseSources?.call().any((source) => source.id == row.id) == true)
          {
            'sourceId': row.id.value,
            'provider': row.provider,
            'accountId': row.accountId,
            'displayName': row.displayName,
            'connected': _isConnected(row),
            'capabilities': [
              if (_isConnected(row) &&
                  registry.require(row.id).capabilities.browse)
                'browse',
              if (_isConnected(row) &&
                  registry.require(row.id).capabilities.stat)
                'stat',
              if (_isConnected(row) &&
                  _agentCloudProviders.contains(row.provider) &&
                  registry.require(row.id).capabilities.stat)
                'agentImport',
              if (_isConnected(row) &&
                  _agentCloudProviders.contains(row.provider) &&
                  registry.require(row.id).capabilities.randomAccess)
                'queueOfflineDownload',
              if (_isConnected(row) &&
                  registry.require(row.id).capabilities.download)
                'download',
            ],
          },
    ],
  };

  bool _isConnected(SourceAccount row) =>
      row.enabled &&
      row.lifecycle == SourceLifecycle.configured &&
      registry.contains(row.id);

  _Json _search(_Json args) {
    final query = _text(args, 'query', max: 300, allowEmpty: true) ?? '';
    final limit = _integer(args, 'limit', min: 1, max: 100) ?? 30;
    final offset = _integer(args, 'offset', min: 0, max: 1000000) ?? 0;
    final result = privacy?.unavailable == true
        ? const <LibraryEntry>[]
        : catalog.searchSummaries(
            query,
            limit + 1,
            offset,
            excludedSeries: privacy?.hiddenSeriesIds ?? const {},
          );
    final page = result.take(limit);
    final storage = LibraryStorage(page, offline: downloadQueue.offline);
    return {
      'items': [for (final entry in page) _describe(entry, storage: storage)],
      'nextOffset': result.length > limit ? offset + limit : null,
    };
  }

  _Json _getSeries(_Json args) {
    final id = SeriesId(_requiredText(args, 'seriesId'));
    if (!_seriesIsPublic(id)) throw _missing('series');
    final series = catalog.findSeries(id);
    if (series == null) throw _missing('series');
    final entries = catalog.summariesForSeries(id);
    final storage = LibraryStorage(entries, offline: downloadQueue.offline);
    final overview = SeriesResourceOverview(
      entries,
      availableLocalDocuments: storage.availableLocal,
    );
    return {
      'seriesId': id.value,
      'title': series.title,
      'originalTitle': series.originalTitle,
      'sortTitle': series.sortTitle,
      'author': series.author,
      'description': series.description,
      'link': SeriesResourceLink(id).uri.toString(),
      'wantToRead': catalog.wantToReadSeriesIds.contains(id),
      'files': [
        for (final entry in entries) _describe(entry, storage: storage),
      ],
      'shelves': [
        for (final shelf in catalog.shelves)
          if (catalog.entriesOnShelf(shelf.id, candidates: entries).isNotEmpty)
            {'shelfId': shelf.id.value, 'title': shelf.title},
      ],
      'bookmarks': [
        for (final (position, link) in links.linksFor(id).indexed)
          {
            'id': link.id,
            'url': link.url,
            'label': link.label,
            'position': position,
          },
      ],
      'resources': {
        'fileCount': overview.fileCount,
        'localFileCount': overview.localFileCount,
        'editions': [
          for (final edition in overview.editions)
            {
              'label': edition.edition,
              'registeredVolumes': edition.registeredVolumes,
              'localVolumes': edition.localVolumes,
              'canCompareNumbering': edition.canCompareNumbering,
              'gaps': [
                for (final gap in edition.gaps)
                  {'first': gap.first, 'last': gap.last},
              ],
            },
        ],
      },
    };
  }

  void _checkLibrary(_Json args) {
    final libraryId = _text(args, 'libraryId', max: 256);
    if (libraryId != null && libraryId != _libraryId) {
      throw const AgentToolException(
        'library_mismatch',
        'The current Manjian library differs from the requested library.',
        statusCode: 409,
      );
    }
  }

  ReviewTarget _reviewTarget(_Json args) {
    final kind = switch (_requiredText(args, 'targetType', max: 32)) {
      'publication' => ReviewTargetKind.publication,
      'series' => ReviewTargetKind.series,
      _ => throw _invalid('targetType must be publication or series.'),
    };
    final id = _requiredText(args, 'targetId', max: 256);
    _requirePublicWork(kind.name, id);
    try {
      return ReviewTarget(kind: kind, id: id);
    } on FormatException {
      throw _invalid('targetId must be a valid identifier.');
    }
  }

  _Json _getPersonalReview(_Json args) {
    _checkLibrary(args);
    // Personal data outlives removed library files. A missing review is null;
    // an explicit clear remains a versioned tombstone in this full envelope.
    return personalReviews.exportReview(
      _reviewTarget(args),
      libraryId: _libraryId,
    );
  }

  _Json _getReadingStatistics(_Json args) {
    _checkLibrary(args);
    final seriesId = _text(args, 'seriesId', max: 256);
    if (seriesId != null && !_seriesIsPublic(SeriesId(seriesId))) {
      throw _missing('series');
    }
    final now = DateTime.now();
    final summary = readingStatistics.summary(
      now: now,
      seriesId: seriesId,
      visibility: ReadingStatisticsVisibility(
        excludedSeries: privacy?.hiddenSeriesIds ?? const {},
        hideAll: privacy?.unavailable ?? false,
      ),
    );
    return {
      'libraryId': _libraryId,
      'seriesId': seriesId,
      'asOf': now.toUtc().toIso8601String(),
      'localDay': readingLocalDay(now),
      'utcOffsetMinutes': now.timeZoneOffset.inMinutes,
      'weekStartsOn': 'monday',
      'unit': 'milliseconds',
      'today': summary.today,
      'week': summary.week,
      'month': summary.month,
      'year': summary.year,
      'total': summary.total,
    };
  }

  _Json _describe(LibraryEntry entry, {LibraryStorage? storage}) {
    final id = entry.document.id;
    final replicas = downloadQueue.offline.replicas.replicasForDocument(id);
    final hasLocalPages = database.select(
      'SELECT 1 FROM document_pages WHERE document_id=? LIMIT 1',
      [id.value],
    ).isNotEmpty;
    return {
      'seriesId': entry.series.id.value,
      'seriesTitle': entry.series.title,
      'publicationId': entry.publication.id.value,
      'publicationStatus': entry.series.publicationStatus.name,
      'title': entry.publication.title,
      'fullTitle':
          entry.publication.fullTitle ?? entry.document.originalFilename,
      'volumeNumber': entry.publication.number,
      'publicationType': entry.publication.type.name,
      'sortOrder': entry.publication.sortOrder,
      'releaseDate': entry.publication.releaseDate?.toIso8601String(),
      'documentId': id.value,
      'fileTitle': entry.document.title,
      'format': entry.document.format.name,
      'edition': entry.edition,
      'editionManual': entry.editionIsManual,
      'registered': true,
      'prepared': hasLocalPages,
      'preparationState': hasLocalPages
          ? 'prepared'
          : entry.document.preparationError == null
          ? 'pending'
          : 'failed',
      'downloaded':
          (storage ?? LibraryStorage([entry], offline: downloadQueue.offline))
              .downloaded
              .contains(id),
      'replicas': [
        for (final replica in replicas)
          {
            'kind': replica.kind.name,
            'replicaId': replica.id.value,
            'sourceId': replica.sourceId.value,
            'available':
                replica.availability == DocumentAvailability.available &&
                (replica.kind != DocumentReplicaKind.remote ||
                    registry.contains(replica.sourceId)),
          },
      ],
      'link': DocumentResourceLink(id).uri.toString(),
    };
  }

  Future<_Json> _open(_Json args) async {
    _checkLibrary(args);
    final seriesId = _text(args, 'seriesId');
    final documentId = _text(args, 'documentId');
    final annotationId = _text(args, 'annotationId', max: 256);
    if ([seriesId, documentId, annotationId].whereType<String>().length != 1) {
      throw _invalid('Choose one seriesId, documentId or annotationId.');
    }
    final Uri uri;
    if (seriesId != null) {
      final id = SeriesId(seriesId);
      if (!_seriesIsPublic(id) || catalog.findSeries(id) == null) {
        throw _missing('series');
      }
      uri = SeriesResourceLink(id).uri;
    } else if (annotationId != null) {
      final note = _noteById(AnnotationId(annotationId));
      if (note.deletedAt != null) throw _missing('annotation');
      if (_publicDocument(note.documentId) == null) {
        throw _missing('document');
      }
      uri = NoteSourceLink.fromAnnotation(note).uri;
    } else {
      final id = DocumentId(documentId!);
      if (_publicDocument(id) == null) throw _missing('document');
      uri = DocumentResourceLink(id).uri;
    }
    await openResource(uri);
    return {
      'dispatched': true,
      'link': uri.toString(),
      'preserveProgress': true,
    };
  }

  String _savePlan(String kind, _Json payload) {
    final id = generateUuidV4();
    database.execute('INSERT INTO agent_plans VALUES (?, ?, ?)', [
      id,
      kind,
      jsonEncode(payload),
    ]);
    return id;
  }

  _Json _plan(String id, String kind) {
    final row = database.select(
      'SELECT payload FROM agent_plans WHERE id=? AND kind=?',
      [id, kind],
    ).firstOrNull;
    if (row == null) throw _missing('plan');
    return _decode(row['payload']);
  }

  String? _bindRequest(String key, String planId) {
    final prior = database.select(
      'SELECT plan_id FROM agent_request_keys WHERE id=?',
      [key],
    ).firstOrNull;
    if (prior != null && prior['plan_id'] != planId) {
      throw const AgentToolException(
        'request_id_reused',
        'This requestId is bound to a different plan.',
        statusCode: 409,
      );
    }
    database.execute('INSERT OR IGNORE INTO agent_request_keys VALUES (?,?)', [
      key,
      planId,
    ]);
    return database.select('SELECT id FROM agent_operations WHERE plan_id=?', [
          planId,
        ]).firstOrNull?['id']
        as String?;
  }

  void _saveOperation(String id, String planId, String kind, _Json payload) {
    database.execute(
      'INSERT INTO agent_operations(id, plan_id, kind, payload) VALUES (?,?,?,?)',
      [id, planId, kind, jsonEncode(payload)],
    );
  }
}

AgentToolException _invalid(String message) =>
    AgentToolException('invalid_arguments', message);
AgentToolException _missing(String type) => AgentToolException(
  '${type}_not_found',
  'The selected $type does not exist.',
  statusCode: 404,
);
AgentToolException _stale(String message) =>
    AgentToolException('revision_conflict', message, statusCode: 409);

_Json _object(Object? input) {
  if (input is Map<String, Object?>) return input;
  throw _invalid('Expected a JSON object.');
}

_Json _decode(Object? value) => _object(jsonDecode(value as String));

String? _text(
  _Json args,
  String key, {
  int max = 1024,
  bool allowEmpty = false,
}) {
  final value = args[key];
  if (value == null) return null;
  if (value is! String ||
      value.length > max ||
      value.contains('\u0000') ||
      (!allowEmpty && value.trim().isEmpty)) {
    throw _invalid('$key must be a valid string.');
  }
  return value;
}

String _requiredText(_Json args, String key, {int max = 1024}) =>
    _text(args, key, max: max) ?? (throw _invalid('$key is required.'));

int? _integer(_Json args, String key, {int? min, int? max}) {
  final value = args[key];
  if (value == null) return null;
  if (value is! int ||
      (min != null && value < min) ||
      (max != null && value > max)) {
    throw _invalid('$key must be an integer in range.');
  }
  return value;
}

bool? _boolean(_Json args, String key) {
  final value = args[key];
  if (value == null) return null;
  if (value is! bool) throw _invalid('$key must be a boolean.');
  return value;
}

T? _enumArg<T extends Enum>(_Json args, String key, List<T> values) {
  final name = _text(args, key, max: 64);
  if (name == null) return null;
  return values.where((value) => value.name == name).firstOrNull ??
      (throw _invalid('Invalid $key.'));
}

(int, int) _page(_Json args) => (
  _integer(args, 'offset', min: 0, max: 1000000) ?? 0,
  _integer(args, 'limit', min: 1, max: 100) ?? 30,
);

List<Object?> _array(_Json args, String key, {int max = 500}) {
  final value = args[key];
  if (value is! List || value.length > max) {
    throw _invalid('$key must be an array of at most $max items.');
  }
  return value.cast<Object?>();
}

List<String> _distinctStringArguments(_Json args, String key, int limit) {
  final items = _array(args, key, max: limit);
  final result = [
    for (final item in items) _requiredText({key: item}, key, max: 256),
  ];
  if (result.isEmpty || result.toSet().length != result.length) {
    throw _invalid('$key must contain distinct values.');
  }
  return result;
}

String _digest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();
