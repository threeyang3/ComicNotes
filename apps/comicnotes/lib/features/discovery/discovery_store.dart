import 'dart:convert';

import 'package:comicnotes_application/comicnotes_application.dart'
    show remoteDocumentFormat;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart'
    show LibraryRemoteReference;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:sqlite3/sqlite3.dart';

import '../library/import_title.dart';
import 'metadata_identity.dart';
import 'publication_status_adoption.dart';
import 'scan_report.dart';

enum SeriesMetadataField {
  author('作者', 'author', 'author'),
  description('简介', 'description', 'summary'),
  originalTitle('原文名', 'original_title', 'name'),
  cover('作品封面', 'cover_uri', 'coverLocal'),
  tags('在线标签', null, 'tags');

  const SeriesMetadataField(this._label, this._column, this._dataKey);

  final String _label;
  String get label => tr(_label);
  final String? _column;
  final String _dataKey;
}

class SeriesMetadataFieldPreview {
  const SeriesMetadataFieldPreview({
    required this.current,
    required this.proposed,
    required this.locked,
    required this.selectedByDefault,
  });

  final Object? current, proposed;
  final bool locked, selectedByDefault;
}

const _scanComplete = '扫描完成 · 自动加入 {autoAddedLength} 个文件';
const _scanPartial = '部分目录失败 · 自动加入 {autoAddedLength} 个文件';
const _addedPlaceholder = '{autoAddedLength}';

class ComicRoot {
  ComicRoot(
    this.id,
    this.sourceId,
    this.locator,
    this.name,
    this._status,
    this.updatedAt,
  );
  final String id, sourceId, locator, name;
  final String _status;
  // Keep the persisted summary readable by earlier builds. They stored a
  // formatted label in either language, so recover its count before translating.
  static final _count = RegExp(r'[0-9]+');
  String get status {
    final added = _count.firstMatch(_status)?.group(0);
    if (added == null) return tr(_status);
    final template = _status.replaceFirst(added, _addedPlaceholder);
    for (final summary in const [_scanComplete, _scanPartial]) {
      if (template == summary ||
          (template.contains('ファイル') && template == japaneseFor(summary))) {
        return trf(summary, {'autoAddedLength': added});
      }
    }
    return _status;
  }

  final String? updatedAt;
}

class DiscoveryStore {
  DiscoveryStore(this.db, {this.onOrganizationChanged}) {
    db.execute(
      'UPDATE comic_roots SET status=? WHERE status IN (?,?)',
      // 1.0.3 also persisted the Japanese label while a scan was running.
      ['扫描中断 · 请重新扫描', _scanning, 'スキャン中'], // l10n-ignore
    );
    for (final row in db.select(
      'SELECT root_id, data FROM comic_scan_reports',
    )) {
      final ScanReport report;
      try {
        report = _decodeReport(row['data'] as String);
      } catch (error) {
        // Keep unreadable history intact. Opening that directory reports
        // the error, while other directories can still recover at startup.
        if (error is! FormatException &&
            error is! TypeError &&
            error is! ArgumentError) {
          rethrow;
        }
        continue;
      }
      if (report.outcome != ScanOutcome.running && !report.followUpPending) {
        continue;
      }
      if (report.outcome == ScanOutcome.running) {
        report.outcome = ScanOutcome.interrupted;
      }
      if (report.followUpPending) {
        report.followUpPending = false;
        report.followUpInterrupted = true;
      }
      saveScanReport(row['root_id'] as String, report);
    }
  }
  final Database db;
  static const _scanning = '正在扫描';
  final void Function()? onOrganizationChanged;
  List<ComicRoot> get roots => [
    for (final r in db.select('SELECT * FROM comic_roots ORDER BY name'))
      ComicRoot(
        r['id'] as String,
        r['source_id'] as String,
        r['locator'] as String,
        r['name'] as String,
        r['status'] as String,
        r['updated_at'] as String?,
      ),
  ];
  ComicRoot add(String source, String locator, String name) {
    db.execute('INSERT OR IGNORE INTO comic_roots VALUES (?,?,?,?,?,NULL)', [
      generateUuidV4(),
      source,
      locator,
      name,
      '尚未扫描',
    ]);
    return roots.firstWhere(
      (r) => r.sourceId == source && r.locator == locator,
    );
  }

  void remove(String id) =>
      db.execute('DELETE FROM comic_roots WHERE id=?', [id]);
  void status(String id, String status) => db.execute(
    'UPDATE comic_roots SET status=?, updated_at=? WHERE id=?',
    [status, DateTime.now().toUtc().toIso8601String(), id],
  );

  void finishScan(String root, {required bool complete, required int added}) {
    final summary = complete ? _scanComplete : _scanPartial;
    status(root, summary.replaceFirst(_addedPlaceholder, '$added'));
  }

  ScanReport? scanReport(String root) {
    final row = db.select(
      'SELECT data FROM comic_scan_reports WHERE root_id=?',
      [root],
    ).firstOrNull;
    return row == null ? null : _decodeReport(row['data'] as String);
  }

  ScanReport beginScan(String root) {
    final lastCompleteAt = scanReport(root)?.lastCompleteAt;
    final report = ScanReport(
      startedAt: DateTime.now().toUtc(),
      baseline: lastCompleteAt == null,
      lastCompleteAt: lastCompleteAt,
    );
    _writeScanBatch(() {
      saveScanReport(root, report);
      status(root, _scanning);
    });
    return report;
  }

  void saveScanReport(String root, ScanReport report) => db.execute(
    'INSERT OR REPLACE INTO comic_scan_reports (root_id, data) VALUES (?,?)',
    [root, jsonEncode(report.toJson())],
  );

  void saveScanBatch(
    String root,
    ScanReport report,
    Iterable<Map<String, dynamic>> items,
  ) => _writeScanBatch(() {
    for (final item in items) {
      saveItem(root, item);
    }
    saveScanReport(root, report);
  });

  void _writeScanBatch(void Function() write) {
    db.execute('SAVEPOINT comic_scan_batch');
    try {
      write();
      db.execute('RELEASE SAVEPOINT comic_scan_batch');
    } catch (_) {
      db.execute('ROLLBACK TO SAVEPOINT comic_scan_batch');
      db.execute('RELEASE SAVEPOINT comic_scan_batch');
      rethrow;
    }
  }

  static ScanReport _decodeReport(String data) =>
      ScanReport.fromJson(jsonDecode(data) as Map<String, dynamic>);

  List<Map<String, dynamic>> items(String root) => [
    for (final r in db.select(
      'SELECT data FROM comic_scan_items WHERE root_id=? ORDER BY locator',
      [root],
    ))
      Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map),
  ];

  /// Finds candidates in this account's saved scans. These hints only choose
  /// what to verify. The relocation flow reads the live file and its metadata.
  List<SourceEntry> baiduRelocationCandidates(
    SourceId sourceId,
    SourceLocator original,
    Document document,
  ) => _relocationCandidates('baidu', 'file:', sourceId, original, document);

  List<SourceEntry> quarkRelocationCandidates(
    SourceId sourceId,
    SourceLocator original,
    Document document,
  ) => _relocationCandidates(
    'quark',
    'quark:file/',
    sourceId,
    original,
    document,
  );

  List<SourceEntry> _relocationCandidates(
    String provider,
    String locatorPrefix,
    SourceId sourceId,
    SourceLocator original,
    Document document,
  ) {
    final rows = db.select(
      r'''
      SELECT item.locator, item.data
      FROM comic_roots root
      JOIN comic_scan_items item ON item.root_id = root.id
      WHERE root.source_id = ? AND item.locator GLOB ?
      ORDER BY COALESCE(julianday(json_extract(item.data, '$.lastSeenAt')),
                        julianday(root.updated_at)) DESC, root.id, item.locator
      ''',
      [sourceId.value, '$locatorPrefix*'],
    );
    Map<String, dynamic>? previous;
    final available = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final locator = row['locator'] as String;
      final item = jsonDecode(row['data'] as String) as Map<String, dynamic>;
      if (locator == original.value) {
        previous ??= item;
        continue;
      }
      if (item['state'] == 'excluded' ||
          item['state'] == 'missing' ||
          item['missingAt'] != null ||
          LibraryRemoteReference.fileIdForLocator(provider, locator) == null) {
        continue;
      }
      available.putIfAbsent(locator, () => item);
    }

    final previousName = previous?['name'] as String?;
    final title = ImportTitle.fileStem(
      previousName == null || previousName.trim().isEmpty
          ? document.title ?? ''
          : previousName,
    ).toLowerCase();
    final sizes = {previous?['size'], document.expectedRemoteSize}
      ..removeWhere((value) => value is! int || value <= 0);
    final revisions = {previous?['revision'], document.expectedRemoteRevision}
      ..removeWhere((value) => value is! String || value.isEmpty);
    final ranked = <({SourceEntry file, int score})>[];
    for (final MapEntry(key: locator, value: item) in available.entries) {
      if (item['name'] case final String name
          when remoteDocumentFormat(name) == document.format) {
        final sameTitle =
            title.isNotEmpty &&
            ImportTitle.fileStem(name).toLowerCase() == title;
        final score =
            (sameTitle ? 4 : 0) +
            (revisions.contains(item['revision']) ? 2 : 0) +
            (sizes.contains(item['size']) ? 1 : 0);
        if (score == 0) continue;
        final parent = item['parent'];
        ranked.add((
          file: SourceEntry(
            locator: SourceLocator(locator),
            name: name,
            kind: SourceEntryKind.file,
            path: parent is String && parent.startsWith('/')
                ? '${parent == '/' ? '' : parent}/$name'
                : null,
          ),
          score: score,
        ));
      }
    }
    ranked.sort((a, b) {
      final score = b.score.compareTo(a.score);
      return score == 0
          ? a.file.locator.value.compareTo(b.file.locator.value)
          : score;
    });
    return [for (final candidate in ranked) candidate.file];
  }

  void saveItem(String root, Map<String, dynamic> item) => db.execute(
    'INSERT OR REPLACE INTO comic_scan_items VALUES (?,?,?)',
    [root, item['locator'], jsonEncode(item)],
  );
  String? rule(String root, String key) =>
      db.select(
            'SELECT series_id FROM comic_scan_rules WHERE root_id=? AND rule_key=?',
            [root, key],
          ).firstOrNull?['series_id']
          as String?;
  void saveRule(String root, String key, String series) => db.execute(
    'INSERT OR REPLACE INTO comic_scan_rules VALUES (?,?,?)',
    [root, key, series],
  );
  Map<String, dynamic>? metadata(String series) => metadataRecord(series)?.data;

  /// Reads a local metadata snapshot for the requested series only.
  ///
  /// Missing series are absent from the result. Like [metadata], malformed
  /// stored JSON is reported to the caller rather than silently discarded.
  Map<String, Map<String, dynamic>> metadataForSeries(
    Iterable<String> seriesIds,
  ) => _readMetadata(seriesIds, (data) => data);

  /// Project each row while reading its batch. The tag directory, search and
  /// table never need to retain a library's worth of synopses and cover data.
  Map<String, Set<String>> tagsForSeries(Iterable<String> seriesIds) =>
      _readMetadata(seriesIds, (data) {
        final tags = data['tags'];
        return {
          if (tags is List)
            for (final tag in tags)
              if (tag is String && tag.trim().isNotEmpty) tag.trim(),
        };
      });

  Map<String, T> _readMetadata<T>(
    Iterable<String> seriesIds,
    T Function(Map<String, dynamic>) project,
  ) {
    final ids = seriesIds.toSet().toList(growable: false);
    final result = <String, T>{};
    // Stay below SQLite's traditional 999-parameter limit on every platform.
    const batchSize = 500;
    for (var start = 0; start < ids.length; start += batchSize) {
      final end = start + batchSize;
      final batch = ids.sublist(start, end < ids.length ? end : ids.length);
      final parameters = List.filled(batch.length, '?').join(',');
      for (final row in db.select(
        'SELECT series_id, data FROM series_metadata '
        'WHERE series_id IN ($parameters)',
        batch,
      )) {
        result[row['series_id'] as String] = project(
          jsonDecode(row['data'] as String) as Map<String, dynamic>,
        );
      }
    }
    return result;
  }

  ({Map<String, dynamic> data, String recordedAt})? metadataRecord(
    String series,
  ) {
    final value = db.select(
      'SELECT data, updated_at FROM series_metadata WHERE series_id=?',
      [series],
    ).firstOrNull;
    return value == null
        ? null
        : (
            data: Map<String, dynamic>.from(
              jsonDecode(value['data'] as String) as Map,
            ),
            recordedAt: value['updated_at'] as String,
          );
  }

  Object? cached(String key) {
    final row = db.select('SELECT * FROM metadata_cache WHERE cache_key=?', [
      key,
    ]).firstOrNull;
    if (row == null ||
        DateTime.now()
                .difference(DateTime.parse(row['updated_at'] as String))
                .inDays >=
            7) {
      return null;
    }
    return jsonDecode(row['data'] as String);
  }

  void cache(String key, Object data) => db.execute(
    'INSERT OR REPLACE INTO metadata_cache VALUES (?,?,?)',
    [key, jsonEncode(data), DateTime.now().toUtc().toIso8601String()],
  );

  Map<SeriesMetadataField, SeriesMetadataFieldPreview> seriesMetadataPreview(
    String series,
    Map<String, dynamic> data,
  ) {
    final row = _seriesFields(series);
    if (row == null) return const {};
    final old = metadata(series);
    final locks = _seriesLocks(series);
    final applied = old?['applied'] as Map?;
    return {
      for (final field in SeriesMetadataField.values)
        field: _fieldPreview(field, row, locks, old, applied, data),
    };
  }

  /// A missing cover or an unchanged Bangumi cover can follow a new match.
  bool defaultsToBangumiCover(String series) {
    final row = _seriesFields(series);
    if (row == null) return false;
    final current = row['cover_uri'];
    final applied = metadata(series)?['applied'] as Map?;
    return !_seriesLocks(series).contains('cover_uri') &&
        (_isBlank(current) || current == applied?['cover_uri']);
  }

  Row? _seriesFields(String series) =>
      db.select('SELECT * FROM series WHERE id=?', [series]).firstOrNull;

  Set<String> _seriesLocks(String series) => db
      .select('SELECT field FROM series_field_locks WHERE series_id=?', [
        series,
      ])
      .map((row) => row['field'] as String)
      .toSet();

  static bool _isBlank(Object? value) => switch (value) {
    null => true,
    final String text => text.trim().isEmpty,
    final List values => values.isEmpty,
    _ => false,
  };

  static SeriesMetadataFieldPreview _fieldPreview(
    SeriesMetadataField field,
    Row row,
    Set<String> locks,
    Map<String, dynamic>? old,
    Map? applied,
    Map<String, dynamic> data,
  ) {
    final column = field._column;
    final current = column == null ? (old?[field._dataKey]) : row[column];
    final proposed = field == SeriesMetadataField.cover
        ? data['image'] ?? data['coverLocal'] ?? japaneseCoverIsbn(data)
        : data[field._dataKey];
    final locked = locks.contains(column);
    return SeriesMetadataFieldPreview(
      current: current,
      proposed: proposed,
      locked: locked,
      selectedByDefault:
          !_isBlank(proposed) &&
          !locked &&
          (_isBlank(current) ||
              (column != null && current == applied?[column])),
    );
  }

  bool applyMetadata(
    String series,
    Map<String, dynamic> data, {
    bool freshSeries = false,
    bool? adoptCover,
    Set<SeriesMetadataField>? fields,
    Set<SeriesMetadataField> overwriteFields = const {},
    bool notify = true,
  }) {
    final row = _seriesFields(series);
    if (row == null) return false;
    db.execute('SAVEPOINT adopt_series_metadata');
    try {
      final old = metadata(series);
      final previousIdentity = metadataIdentity(old);
      final sameSubject =
          previousIdentity != null &&
          previousIdentity == metadataIdentity(data);
      final legacyCover =
          sameSubject &&
          previousIdentity.provider == 'ja_wikipedia' &&
          old?['localImage'] is String;
      final locks = _seriesLocks(series);
      final applied = <String, dynamic>{
        ...?old?['applied'] as Map<String, dynamic>?,
      };
      for (final field in SeriesMetadataField.values) {
        final column = field._column;
        final value = data[field._dataKey];
        if (column == null ||
            (fields != null && !fields.contains(field)) ||
            _isBlank(value)) {
          continue;
        }
        if (field == SeriesMetadataField.cover) {
          if (value is! String || Uri.tryParse(value)?.scheme != 'file') {
            continue;
          }
          if (adoptCover == false ||
              (fields == null &&
                  adoptCover != true &&
                  !freshSeries &&
                  !legacyCover &&
                  applied[column] == null)) {
            continue;
          }
        }
        final overwrite = overwriteFields.contains(field);
        if (!overwrite && locks.contains(column)) continue;
        final current = row[column];
        if (!overwrite && !_isBlank(current) && current != applied[column]) {
          continue;
        }
        db.execute('UPDATE series SET $column=? WHERE id=?', [value, series]);
        applied[column] = value;
      }
      final snapshot = {...data, 'applied': applied}..remove('localImage');
      if (fields != null) {
        if (!fields.contains(SeriesMetadataField.tags) ||
            _isBlank(data['tags'])) {
          snapshot['tags'] = old?['tags'] ?? const <String>[];
        }
        // The explicit workflow adopts serialization evidence via the
        // publication reference the user selects.
        snapshot['publicationStatus'] = sameSubject
            ? (old?['publicationStatus'])
            : null;
      }
      for (final alias in (snapshot['aliases'] as List? ?? [])) {
        db.execute('INSERT OR IGNORE INTO series_aliases VALUES (?,?)', [
          series,
          alias,
        ]);
      }
      db.execute('INSERT OR REPLACE INTO series_metadata VALUES (?,?,?)', [
        series,
        jsonEncode(snapshot),
        DateTime.now().toUtc().toIso8601String(),
      ]);
      if (fields == null) adoptPublicationStatus(db, series);
      db.execute('RELEASE adopt_series_metadata');
    } catch (_) {
      db.execute('ROLLBACK TO adopt_series_metadata');
      db.execute('RELEASE adopt_series_metadata');
      rethrow;
    }
    if (notify) onOrganizationChanged?.call();
    return true;
  }

  /// Restores the adopted Bangumi summary to a blank series description.
  /// A nonempty local description is an override and stays in place.
  bool restoreOnlineDescription(String series) {
    final data = metadata(series);
    if (data == null) return false;
    final summary = data['summary'];
    if (summary is! String || summary.trim().isEmpty) return false;
    final row = db.select('SELECT description FROM series WHERE id=?', [
      series,
    ]).firstOrNull;
    if (row == null ||
        (row['description'] as String?)?.trim().isNotEmpty == true) {
      return false;
    }
    db.execute('SAVEPOINT restore_online_description');
    try {
      db.execute('UPDATE series SET description=? WHERE id=?', [
        summary,
        series,
      ]);
      db.execute(
        "DELETE FROM series_field_locks WHERE series_id=? AND field='description'",
        [series],
      );
      db.execute('UPDATE series_metadata SET data=? WHERE series_id=?', [
        jsonEncode({
          ...data,
          'applied': {...?data['applied'] as Map?, 'description': summary},
        }),
        series,
      ]);
      db.execute('RELEASE restore_online_description');
    } catch (_) {
      db.execute('ROLLBACK TO restore_online_description');
      db.execute('RELEASE restore_online_description');
      rethrow;
    }
    onOrganizationChanged?.call();
    return true;
  }

  /// Unlinks adopted Bangumi data. The user's bibliographic overrides and
  /// field locks continue to belong to the series.
  void removeMetadata(String series) {
    db.execute('DELETE FROM series_metadata WHERE series_id=?', [series]);
    final removed = db.updatedRows > 0;
    final changed = adoptPublicationStatus(db, series);
    if (removed || changed) onOrganizationChanged?.call();
  }
}
