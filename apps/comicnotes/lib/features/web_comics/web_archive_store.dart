part of 'web_comic_store.dart';

/// A CBZ chapter can cover several separately resumable pages on the website.
class WebArchiveStore {
  WebArchiveStore(this._db) {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS downloaded_web_parts (
        source TEXT NOT NULL, comic TEXT NOT NULL, document TEXT NOT NULL,
        fingerprint TEXT NOT NULL, chapter TEXT NOT NULL, chapter_start INTEGER NOT NULL,
        start INTEGER NOT NULL, pages INTEGER NOT NULL, episode TEXT,
        version TEXT NOT NULL, url TEXT, PRIMARY KEY(source, comic, document, start)
      ) WITHOUT ROWID
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS web_parts_document ON downloaded_web_parts(document)',
    );
  }
  final Database _db;

  void record(
    String document,
    String fingerprint,
    List<DownloadedWebPart> parts,
  ) {
    if (parts.isEmpty) return;
    _db.execute('BEGIN IMMEDIATE');
    try {
      _db.execute(
        'DELETE FROM downloaded_web_parts WHERE source=? AND comic=? AND document=?',
        [parts.first.source, parts.first.comic, document],
      );
      final insert = _db.prepare(
        'INSERT INTO downloaded_web_parts VALUES(?,?,?,?,?,?,?,?,?,?,?)',
      );
      try {
        for (final part in parts) {
          final o = part.origin;
          insert.execute([
            part.source,
            part.comic,
            document,
            fingerprint,
            part.chapter,
            part.chapterStart,
            part.start,
            o.pages,
            o.episode,
            o.version,
            o.url?.toString(),
          ]);
        }
      } finally {
        insert.dispose();
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  List<String> documents(WebFavorite work) => _db
      .select(
        'SELECT DISTINCT document FROM downloaded_web_parts WHERE source=? AND comic=?',
        [work.source, work.comic],
      )
      .map((r) => r['document'] as String)
      .toList();

  bool known(String document) => _db.select(
    'SELECT 1 FROM downloaded_web_parts WHERE document=? LIMIT 1',
    [document],
  ).isNotEmpty;

  List<DownloadedWebPart> parts(
    WebFavorite work,
    String document,
    String fingerprint,
  ) => _db
      .select(
        'SELECT * FROM downloaded_web_parts WHERE source=? AND comic=? AND document=? AND fingerprint=? ORDER BY start',
        [work.source, work.comic, document, fingerprint],
      )
      .map(
        (r) => (
          source: work.source,
          comic: work.comic,
          chapter: r['chapter'] as String,
          chapterStart: r['chapter_start'] as int,
          start: r['start'] as int,
          origin: (
            episode: r['episode'] as String?,
            version: r['version'] as String,
            pages: r['pages'] as int,
            url: r['url'] == null ? null : Uri.tryParse(r['url'] as String),
          ),
        ),
      )
      .toList();
}
