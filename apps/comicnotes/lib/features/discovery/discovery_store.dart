import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

import 'scan_report.dart';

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
  void applyMetadata(
    String series,
    Map<String, dynamic> data, {
    bool freshSeries = false,
  }) {
    final row = db.select('SELECT * FROM series WHERE id=?', [
      series,
    ]).firstOrNull;
    if (row == null) return;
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
      db.execute('RELEASE adopt_series_metadata');
    } catch (_) {
      db.execute('ROLLBACK TO adopt_series_metadata');
      db.execute('RELEASE adopt_series_metadata');
      rethrow;
    }
    onOrganizationChanged?.call();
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
    if (db.updatedRows > 0) onOrganizationChanged?.call();
  }
}
