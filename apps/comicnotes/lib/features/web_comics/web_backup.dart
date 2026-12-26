part of 'web_comic_store.dart';

/// Same-device library backup. Always write a fresh database from known
/// columns, including on import. Copying an existing SQLite file would also
/// copy installed scripts, settings, signed URLs, caches and freed pages.
abstract final class WebComicBackup {
  static const fileName = 'web-comics.sqlite';
  static const _tables = {
    'history':
        'rowid,source,comic,episode,title,chapter,version,page,seen,split_half',
    'web_favorites': 'rowid,source,comic,source_name,title,saved',
    'removed_favorites': 'source,comic,removed',
    'website_japanese_works': 'source,comic',
    'downloaded_web_parts':
        'source,comic,document,fingerprint,chapter,chapter_start,start,pages,episode,version',
  };

  // Imported sources can return full addresses in place of identifiers.
  // Built-in website sources use a "website:" namespace.
  static final _id = RegExp(r'^[\p{L}\p{M}\p{N}_.~ -]*$', unicode: true);
  // Imported sources can also put the URL or an authorization header
  // in a display field. Keep the opaque reading identity when a label is
  // unsafe, so a missing title cannot prevent resuming the book.
  static final _privateLabel = RegExp(
    r'[/\\<>\x00-\x1f\x7f]|%[a-f0-9]{2}|'
    r'\b(?:javascript|vbscript|file|data|blob|mailto):|'
    r'\b(?:bearer|basic)\s+|'
    r'(?:authorization|cookie|signature|token|password|credential|secret|api[_-]?key)\s*[:=]|'
    r'[?&][a-z0-9_.-]+=|@[\w.-]+\.',
    caseSensitive: false,
  );

  static String _label(String text) => _privateLabel.hasMatch(text) ? '' : text;

  static const _numbers = {
    'rowid',
    'page',
    'seen',
    'split_half',
    'saved',
    'removed',
    'chapter_start',
    'start',
    'pages',
  };
  static const _labels = {'source_name', 'title', 'chapter'};

  static List<Object?>? _values(Row row) {
    final result = <Object?>[];
    for (final key in row.keys) {
      final value = row[key];
      if (value == null && (key == 'episode' || key == 'split_half')) {
        result.add(null);
      } else if (_numbers.contains(key)) {
        if (value is! int) {
          throw const FormatException('Invalid web reading counter');
        }
        result.add(value);
      } else if (value is String) {
        if (_labels.contains(key)) {
          // A source can use a link as its fallback display label.
          result.add(_label(value));
          continue;
        }
        final id = key == 'source' && value.startsWith('website:')
            ? value.substring('website:'.length)
            : value;
        if (!_id.hasMatch(id)) return null;
        result.add(value);
      } else {
        throw const FormatException('Invalid web reading text');
      }
    }
    return result;
  }

  static void _copyTable(
    Database input,
    Database output,
    String table,
    String columns, {
    required bool restoring,
  }) {
    final legacy =
        !restoring &&
        table == 'history' &&
        !input
            .select('PRAGMA table_info(history)')
            .any((row) => row['name'] == 'split_half');
    final selection = legacy
        ? columns.replaceFirst('split_half', 'NULL AS split_half')
        : columns;
    final read = input.prepare('SELECT $selection FROM $table');
    try {
      final placeholders = List.filled(
        columns.split(',').length,
        '?',
      ).join(',');
      final write = output.prepare(
        'INSERT INTO $table ($columns) VALUES ($placeholders)',
      );
      try {
        final rows = read.selectCursor();
        while (rows.moveNext()) {
          final values = _values(rows.current);
          if (values != null) write.execute(values);
        }
      } finally {
        write.dispose();
      }
    } finally {
      read.dispose();
    }
  }

  static void snapshot(
    String source,
    String target, {
    required bool restoring,
  }) {
    final input = restoring
        ? sqlite3.open(
            File(source).absolute.uri
                .replace(queryParameters: {'immutable': '1'})
                .toString(),
            mode: OpenMode.readOnly,
            uri: true,
          )
        : sqlite3.open(source, mode: OpenMode.readOnly);
    try {
      input.execute('PRAGMA trusted_schema=OFF');
      input.execute('BEGIN');
      final tables = input
          .select("SELECT name FROM sqlite_master WHERE type='table'")
          .map((row) => row['name'])
          .toSet();
      if (!tables.contains('history') ||
          (restoring && !tables.containsAll(_tables.keys)) ||
          input.select('PRAGMA integrity_check').single.values.single != 'ok') {
        throw const FormatException('Invalid web reading database');
      }
      final output = WebComicStore(target);
      try {
        // The web reader normally creates these tables lazily.
        output.favorites;
        output.archives;
        output._db.execute('BEGIN');
        for (final entry in _tables.entries) {
          final table = entry.key;
          if (!tables.contains(table)) continue;
          _copyTable(
            input,
            output._db,
            table,
            entry.value,
            restoring: restoring,
          );
        }
        output._db.execute('COMMIT');
      } finally {
        output.close();
      }
    } finally {
      input.dispose();
    }
  }
}
