part of 'web_comic_store.dart';

// Only opaque source identifiers are portable. Never sync scripts, cookies,
// chapter URLs, cover addresses, query strings or signed download links.
extension WebAccountSync on WebComicStore {
  static bool _safe(Object? value) =>
      value is String && RegExp(r'^[a-zA-Z0-9_.-]{0,256}$').hasMatch(value);

  List<List<Object?>> accountRows() {
    favorites;
    return [
      for (final r in _db.select(
        'SELECT * FROM web_favorites ORDER BY source,comic',
      ))
        if (_safe(r['source']) && _safe(r['comic']))
          [
            'save',
            r['source'],
            r['comic'],
            r['saved'],
            r['source_name'],
            r['title'],
          ],
      for (final r in _db.select(
        'SELECT * FROM removed_favorites ORDER BY source,comic',
      ))
        if (_safe(r['source']) && _safe(r['comic']))
          ['remove', r['source'], r['comic'], r['removed']],
      for (final r in _db.select(
        'SELECT * FROM history ORDER BY source,comic,episode',
      ))
        if (_safe(r['source']) &&
            _safe(r['comic']) &&
            _safe(r['episode']) &&
            _safe(r['version']))
          [
            'read',
            r['source'],
            r['comic'],
            r['seen'],
            r['episode'],
            r['title'],
            r['chapter'],
            r['version'],
            r['page'],
            r['split_half'],
          ],
    ];
  }

  static void validate(List<dynamic> rows) {
    for (final row in rows) {
      if (row is! List ||
          row.length < 4 ||
          !_safe(row[1]) ||
          !_safe(row[2]) ||
          row[3] is! int ||
          row[3] <= 0 ||
          row[3] >
              DateTime.now()
                  .add(const Duration(minutes: 5))
                  .microsecondsSinceEpoch ||
          !switch (row) {
            ['save', _, _, _, String _, String _] ||
            ['remove', _, _, _] => true,
            [
              'read',
              _,
              _,
              _,
              final String episode,
              String _,
              String _,
              final String version,
              final int page,
              null || 0 || 1,
            ] =>
              _safe(episode) && _safe(version) && page >= 0 && page < 10000000,
            _ => false,
          }) {
        throw const FormatException('Invalid web reading data');
      }
    }
  }

  void mergeAccountRows(List<dynamic> rows) {
    validate(rows);
    favorites;
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final item in rows) {
        final row = (item as List).cast<Object?>();
        final key = [row[1], row[2]];
        if (row.first == 'read') {
          _db.execute(
            '''INSERT INTO history(source,comic,episode,title,chapter,version,page,seen,split_half)
            VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(source,comic,episode) DO UPDATE SET
            title=excluded.title,chapter=excluded.chapter,version=excluded.version,
            page=excluded.page,seen=excluded.seen,split_half=excluded.split_half
            WHERE excluded.seen>history.seen''',
            [...key, ...row.sublist(4, 9), row[3], row[9]],
          );
          continue;
        }
        final prior = _db.select(
          '''SELECT saved FROM web_favorites WHERE source=? AND comic=?
          UNION ALL SELECT removed FROM removed_favorites WHERE source=? AND comic=?''',
          [...key, ...key],
        );
        if (prior.isNotEmpty &&
            (prior.first['saved'] as int) >= (row[3] as int)) {
          continue;
        }
        if (row.first == 'remove') {
          _db.execute(
            'DELETE FROM web_favorites WHERE source=? AND comic=?',
            key,
          );
          _db.execute(
            'INSERT OR REPLACE INTO removed_favorites VALUES(?,?,?)',
            [...key, row[3]],
          );
        } else {
          _db.execute(
            '''INSERT INTO web_favorites(source,comic,saved,source_name,title) VALUES(?,?,?,?,?)
            ON CONFLICT(source,comic) DO UPDATE SET saved=excluded.saved,source_name=excluded.source_name,title=excluded.title''',
            row.sublist(1),
          );
        }
      }
      _db.execute('COMMIT');
      _recent.clear();
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }
}
