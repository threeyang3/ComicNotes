import 'package:sqlite3/sqlite3.dart';

/// Both connections belong to a background isolate. Use SQLite's online
/// backup API so committed WAL pages are included, even with a live writer.
Future<void> copyDatabaseSnapshot(
  Database source,
  Database target, {
  void Function(int copied, int total)? onProgress,
}) async {
  // sqlite3 2.x waits 250 ms between successful partial steps. Use a byte
  // budget rather than a fixed page count so different page sizes have the
  // same cost per step. SQLite copies pages without a 16 MiB Dart buffer.
  // Pin the source view for consistent page counts even under concurrent writes.
  const batchBytes = 16 * 1024 * 1024;
  source.execute('BEGIN');
  try {
    final pageSize =
        source.select('PRAGMA page_size').single.values.single as int;
    final pages =
        source.select('PRAGMA page_count').single.values.single as int;
    final total = pages * pageSize;
    onProgress?.call(0, total);
    var copied = 0;
    await for (final fraction in source.backup(
      target,
      nPage: batchBytes ~/ pageSize,
    )) {
      if (!fraction.isFinite) continue;
      final done = (fraction * pages).round() * pageSize;
      if (done > copied && done < total) {
        onProgress?.call(done, total);
        copied = done;
      }
    }
    if (target.select('PRAGMA page_count').single.values.single != pages ||
        target.select('PRAGMA page_size').single.values.single != pageSize) {
      throw StateError('Incomplete SQLite snapshot');
    }
    onProgress?.call(total, total);
  } finally {
    source.execute('ROLLBACK');
  }
}
