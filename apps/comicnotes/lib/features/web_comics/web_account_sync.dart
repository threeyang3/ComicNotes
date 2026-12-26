part of 'web_comic_store.dart';

// Only opaque source identifiers are portable. Never sync scripts, cookies,
// chapter URLs, cover addresses, query strings or signed download links.
extension WebAccountSync on WebComicStore {
  static final _identifier = RegExp(r'^[a-zA-Z0-9_.-]{0,256}$');
  static bool _safe(Object? value) =>
      value is String && _identifier.hasMatch(value);

  // Older clients accept only ASCII identifiers, including the empty string.
  // Script keys are never empty. Reserve that slot for a namespaced comic
  // slug so old clients can relay the same rows without invoking a script.
  static const _sites = {'baozi', 'copyManga', 'copyMangaCn'};
  static final _slug = RegExp(r'^[a-zA-Z0-9_-]+$');
  static final _baozi = RegExp(r'^\d+_\d+(?:_\d+)?\.html$');
  static final _copy = RegExp(r'^[a-zA-Z0-9-]+$');

  static (String, String)? _website(String comic, String? episode) {
    final separator = comic.indexOf('.');
    if (separator <= 0 || !_safe(comic)) return null;
    final site = comic.substring(0, separator);
    final slug = comic.substring(separator + 1);
    if (!_sites.contains(site) || !_slug.hasMatch(slug)) return null;
    if (episode != null &&
        !(site == 'baozi' ? _baozi : _copy).hasMatch(episode)) {
      return null;
    }
    return ('website:$site', slug);
  }

  static (String, String)? _encodeKey(Row row) {
    final source = row['source'] as String;
    final comic = row['comic'] as String;
    if (!source.startsWith('website:')) {
      return source.isNotEmpty && _safe(source) && _safe(comic)
          ? (source, comic)
          : null;
    }
    final key = "${source.substring('website:'.length)}.$comic";
    return _website(key, row['episode'] as String?) == (source, comic)
        ? ('', key)
        : null;
  }

  List<List<Object?>> accountRows() {
    favorites;
    _restoreRelayedRows();
    return _rows(relayed: false);
  }

  List<List<Object?>> _rows({required bool relayed}) {
    // Keep wire order stable across clients that persist the empty source.
    const order = "ORDER BY source GLOB 'website:*' DESC,source,comic";
    final where = relayed ? " WHERE source=''" : '';
    (String, String)? key(Row row) {
      if (!relayed) return _encodeKey(row);
      final comic = row['comic'] as String;
      return _website(comic, row['episode'] as String?) == null
          ? null
          : ('', comic);
    }

    return [
      for (final r in _db.select(
        'SELECT source,comic,saved,source_name,title,NULL AS episode FROM web_favorites$where $order',
      ))
        if (key(r) case (final source, final comic))
          [
            'save',
            source,
            comic,
            r['saved'],
            WebComicBackup._label(r['source_name']),
            WebComicBackup._label(r['title']),
          ],
      for (final r in _db.select(
        'SELECT source,comic,removed,NULL AS episode FROM removed_favorites$where $order',
      ))
        if (key(r) case (final source, final comic))
          ['remove', source, comic, r['removed']],
      for (final r in _db.select(
        'SELECT source,comic,seen,episode,title,chapter,version,page,split_half FROM history$where $order,episode',
      ))
        if (_safe(r['episode']) && _safe(r['version']))
          if (key(r) case (final source, final comic))
            [
              'read',
              source,
              comic,
              r['seen'],
              r['episode'],
              WebComicBackup._label(r['title']),
              WebComicBackup._label(r['chapter']),
              r['version'],
              r['page'],
              r['split_half'],
            ],
    ];
  }

  // A client upgraded after an older version relayed a row can have both
  // forms locally. Replay by timestamp and drop only the converted keys,
  // including the removal trigger's temporary tombstone.
  void _restoreRelayedRows() {
    if (_db.select("""
      SELECT 1 FROM history WHERE source=''
      UNION ALL SELECT 1 FROM web_favorites WHERE source=''
      UNION ALL SELECT 1 FROM removed_favorites WHERE source='' LIMIT 1
    """).isEmpty) {
      return;
    }
    _db.execute('BEGIN IMMEDIATE');
    try {
      final rows = _rows(relayed: true);
      validate(rows);
      _applyRows(rows);
      for (final row in rows) {
        if (row[0] == 'read') {
          _db.execute(
            "DELETE FROM history WHERE source='' AND comic=? AND episode=?",
            [row[2], row[4]],
          );
        } else {
          _db.execute("DELETE FROM web_favorites WHERE source='' AND comic=?", [
            row[2],
          ]);
          _db.execute(
            "DELETE FROM removed_favorites WHERE source='' AND comic=?",
            [row[2]],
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
            ['save', _, _, _, String _, String _] || ['remove', _, _, _] =>
              row[1] != '' || _website(row[2], null) != null,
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
              _safe(episode) &&
                  (row[1] != '' || _website(row[2], episode) != null) &&
                  _safe(version) &&
                  page >= 0 &&
                  page < 10000000,
            _ => false,
          }) {
        throw const FormatException('Invalid web reading data');
      }
    }
  }

  void mergeAccountRows(List<dynamic> rows) {
    validate(rows);
    favorites;
    _restoreRelayedRows();
    _db.execute('BEGIN IMMEDIATE');
    try {
      _applyRows(rows);
      _db.execute('COMMIT');
      _recent.clear();
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _applyRows(List<dynamic> rows) {
    for (final item in rows) {
      final row = (item as List).cast<Object?>();
      final (source, comic) = row[1] == ''
          ? _website(row[2] as String, null)!
          : (row[1] as String, row[2] as String);
      final key = [source, comic];
      if (row.first == 'read') {
        _db.execute(
          '''INSERT INTO history(source,comic,episode,title,chapter,version,page,seen,split_half)
            VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(source,comic,episode) DO UPDATE SET
            title=excluded.title,chapter=excluded.chapter,version=excluded.version,
            page=excluded.page,seen=excluded.seen,split_half=excluded.split_half
            WHERE excluded.seen>history.seen''',
          [
            ...key,
            row[4],
            WebComicBackup._label(row[5] as String),
            WebComicBackup._label(row[6] as String),
            row[7],
            row[8],
            row[3],
            row[9],
          ],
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
        _db.execute('INSERT OR REPLACE INTO removed_favorites VALUES(?,?,?)', [
          ...key,
          row[3],
        ]);
      } else {
        _db.execute(
          '''INSERT INTO web_favorites(source,comic,saved,source_name,title) VALUES(?,?,?,?,?)
            ON CONFLICT(source,comic) DO UPDATE SET saved=excluded.saved,source_name=excluded.source_name,title=excluded.title''',
          [
            ...key,
            row[3],
            WebComicBackup._label(row[4] as String),
            WebComicBackup._label(row[5] as String),
          ],
        );
      }
    }
  }
}
