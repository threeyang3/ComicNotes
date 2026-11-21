import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_application/comicnotes_application.dart'
    show remoteDocumentFormat;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart'
    show LibraryRemoteReference;
import 'package:comicnotes_sources/comicnotes_sources.dart';

import '../library/import_title.dart';
import 'scan_report.dart';
import 'publication_status_adoption.dart';

class ComicRoot {
  ComicRoot(
    this.id,
    this.sourceId,
    this.locator,
    this.name,
    this.status,
    this.updatedAt,
  );
  final String id, sourceId, locator, name, status;
  final String? updatedAt;
}

class DiscoveryStore {
  DiscoveryStore(this.db, {this.onOrganizationChanged}) {
    db.execute(
      "UPDATE comic_roots SET status='扫描中断 · 请重新扫描' WHERE status='正在扫描'",
    );
    for (final row in db.select(
      'SELECT root_id, data FROM comic_scan_reports',
    )) {
      final report = _decodeReport(row['data'] as String);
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
    db.execute(
      "INSERT OR IGNORE INTO comic_roots VALUES (?,?,?,?,'尚未扫描',NULL)",
      [generateUuidV4(), source, locator, name],
    );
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
    saveScanReport(root, report);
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
  ) {
    db.execute('SAVEPOINT comic_scan_batch');
    try {
      for (final item in items) {
        saveItem(root, item);
      }
      saveScanReport(root, report);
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
  ) {
    final ids = seriesIds.toSet().toList(growable: false);
    final result = <String, Map<String, dynamic>>{};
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
        result[row['series_id'] as String] = Map<String, dynamic>.from(
          jsonDecode(row['data'] as String) as Map,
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
  bool applyMetadata(
    String series,
    Map<String, dynamic> data, {
    bool freshSeries = false,
  }) {
    final row = db.select('SELECT * FROM series WHERE id=?', [
      series,
    ]).firstOrNull;
    if (row == null) return false;
    db.execute('SAVEPOINT adopt_series_metadata');
    try {
      final old = metadata(series);
      final locks = db
          .select('SELECT field FROM series_field_locks WHERE series_id=?', [
            series,
          ])
          .map((r) => r['field'])
          .toSet();
      final fields = {
        'author': data['author'],
        'description': data['summary'],
        'original_title': data['name'],
        'cover_uri': data['coverLocal'],
      };
      final applied = <String, dynamic>{
        ...?old?['applied'] as Map<String, dynamic>?,
      };
      for (final entry in fields.entries) {
        if (entry.value == null ||
            entry.value == '' ||
            locks.contains(entry.key)) {
          continue;
        }
        if (entry.key == 'cover_uri' &&
            !freshSeries &&
            applied[entry.key] == null) {
          continue;
        }
        if (row[entry.key] == null ||
            row[entry.key] == '' ||
            (applied.containsKey(entry.key) &&
                row[entry.key] == applied[entry.key])) {
          db.execute('UPDATE series SET ${entry.key}=? WHERE id=?', [
            entry.value,
            series,
          ]);
          applied[entry.key] = entry.value;
        }
      }
      for (final alias in (data['aliases'] as List? ?? [])) {
        db.execute('INSERT OR IGNORE INTO series_aliases VALUES (?,?)', [
          series,
          alias,
        ]);
      }
      db.execute('INSERT OR REPLACE INTO series_metadata VALUES (?,?,?)', [
        series,
        jsonEncode({...data, 'applied': applied}),
        DateTime.now().toUtc().toIso8601String(),
      ]);
      adoptPublicationStatus(db, series);
      db.execute('RELEASE adopt_series_metadata');
    } catch (_) {
      db.execute('ROLLBACK TO adopt_series_metadata');
      db.execute('RELEASE adopt_series_metadata');
      rethrow;
    }
    onOrganizationChanged?.call();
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
