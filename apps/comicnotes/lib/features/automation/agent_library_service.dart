import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../library/library_resource_link.dart';
import '../library/library_storage.dart';
import '../library/series_related_links_store.dart';
import '../library/series_resource_overview.dart';
import '../notes/note_source_link.dart';
import '../offline/download_queue.dart';
import '../reading_stats/reading_statistics_store.dart';
import '../reviews/personal_review.dart';
import '../reviews/personal_review_store.dart';
import '../sources/remote_preparation_controller.dart';
import 'agent_server.dart';

part 'agent_imports.dart';
part 'agent_library_changes.dart';

typedef _Json = Map<String, Object?>;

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
  ) async => switch (tool) {
    'get_library_info' => {
      'apiVersion': 1,
      'capabilityVersion': 3,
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
    'get_job' => _job(_requiredText(args, 'jobId')),
    'cancel_job' => _cancelJob(args),
    'retry_job' => _retryJob(args),
    'preview_library_changes' => _previewChanges(args),
    'apply_library_changes' => _applyChanges(args),
    'undo_operation' => _undo(args),
    _ => throw const AgentToolException(
      'unknown_tool',
      'Unknown Manjian tool.',
      statusCode: 404,
    ),
  };

  _Json _listSources() => {
    'sources': [
      for (final row in accounts.all())
        if (row.provider != 'quark')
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
              if (_isConnected(row) && row.provider == 'baidu') 'agentImport',
              if (_isConnected(row) && row.provider == 'baidu')
                'queueOfflineDownload',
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
    final result = catalog.searchSummaries(query, limit + 1, offset);
    final page = result.take(limit);
    final storage = LibraryStorage(page, offline: downloadQueue.offline);
    return {
      'items': [for (final entry in page) _describe(entry, storage: storage)],
      'nextOffset': result.length > limit ? offset + limit : null,
    };
  }

  _Json _getSeries(_Json args) {
    final id = SeriesId(_requiredText(args, 'seriesId'));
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

  _Json _listAnnotations(_Json args) {
    final documentId = DocumentId(_requiredText(args, 'documentId', max: 256));
    final limit = _integer(args, 'limit', min: 1, max: 100) ?? 30;
    final offset = _integer(args, 'offset', min: 0, max: 1000000) ?? 0;
    _checkLibrary(args);
    if (catalog.browseDocument(documentId) == null) throw _missing('document');
    final notes = annotations.query(
      AnnotationQuery(
        documentIds: [documentId],
        limit: limit + 1,
        offset: offset,
      ),
    );
    return {
      'libraryId': _libraryId,
      'documentId': documentId.value,
      'items': notes.take(limit).map(_describeAnnotation).toList(),
      'nextOffset': notes.length > limit ? offset + limit : null,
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

  _Json _getPersonalReview(_Json args) {
    _checkLibrary(args);
    final kind = switch (_requiredText(args, 'targetType', max: 32)) {
      'publication' => ReviewTargetKind.publication,
      'series' => ReviewTargetKind.series,
      _ => throw _invalid('targetType must be publication or series.'),
    };
    final id = _requiredText(args, 'targetId', max: 256);
    final ReviewTarget target;
    try {
      target = ReviewTarget(kind: kind, id: id);
    } on FormatException {
      throw _invalid('targetId must be a valid identifier.');
    }
    // Personal data outlives removed library files. A missing review is null;
    // an explicit clear remains a versioned tombstone in this full envelope.
    return personalReviews.exportReview(target, libraryId: _libraryId);
  }

  _Json _getReadingStatistics(_Json args) {
    _checkLibrary(args);
    final seriesId = _text(args, 'seriesId', max: 256);
    final now = DateTime.now();
    final summary = readingStatistics.summary(now: now, seriesId: seriesId);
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

  _Json _describeAnnotation(Annotation note) {
    final title = _annotationExcerpt(note.title);
    final summary = title.isEmpty ? _annotationExcerpt(note.body) : '';
    return {
      'documentId': note.documentId.value,
      'annotationId': note.id.value,
      'pageId': note.pageId.value,
      'kind': note.kind.name,
      if (note.pageIndex case final index? when index >= 0) 'pageIndex': index,
      if (title.isNotEmpty) 'title': title,
      if (summary.isNotEmpty) 'summary': summary,
      'link': NoteSourceLink.fromAnnotation(note).uri.toString(),
    };
  }

  String _annotationExcerpt(String text) {
    const maxLength = 160;
    final excerpt = text.trim().runes.take(maxLength + 1).toList();
    return excerpt.length > maxLength
        ? '${String.fromCharCodes(excerpt.take(maxLength - 1))}…'
        : String.fromCharCodes(excerpt);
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
      'title': entry.publication.title,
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
    final seriesId = _text(args, 'seriesId');
    final documentId = _text(args, 'documentId');
    if ((seriesId == null) == (documentId == null)) {
      throw _invalid('Choose one seriesId or documentId.');
    }
    final Uri uri;
    if (seriesId != null) {
      final id = SeriesId(seriesId);
      if (catalog.findSeries(id) == null) throw _missing('series');
      uri = SeriesResourceLink(id).uri;
    } else {
      final id = DocumentId(documentId!);
      if (catalog.browseDocument(id) == null) throw _missing('document');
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

List<Object?> _array(_Json args, String key, {int max = 500}) {
  final value = args[key];
  if (value is! List || value.length > max) {
    throw _invalid('$key must be an array of at most $max items.');
  }
  return value.cast<Object?>();
}
