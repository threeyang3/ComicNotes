part of 'web_comic_store.dart';

class WebFavorite {
  const WebFavorite({
    required this.source,
    required this.sourceName,
    required this.comic,
    required this.title,
    this.workUrl,
    this.cover,
  });

  final String source, sourceName, comic, title;
  final Uri? workUrl, cover;
}

typedef WebFavoriteEntry = ({WebFavorite work, WebHistoryEntry? progress});

class WebFavoritesStore {
  WebFavoritesStore(this._db) {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS web_favorites (
        source TEXT NOT NULL, comic TEXT NOT NULL, source_name TEXT NOT NULL,
        title TEXT NOT NULL, work_url TEXT, cover TEXT, saved INTEGER NOT NULL,
        PRIMARY KEY(source, comic)
      )
    ''');
    _db.execute('''CREATE TABLE IF NOT EXISTS removed_favorites (
      source TEXT NOT NULL, comic TEXT NOT NULL, removed INTEGER NOT NULL,
      PRIMARY KEY(source,comic))''');
    _db.execute('''CREATE TRIGGER IF NOT EXISTS record_favorite_removal
      BEFORE DELETE ON web_favorites BEGIN
      INSERT OR REPLACE INTO removed_favorites VALUES(OLD.source,OLD.comic,
        MAX(OLD.saved+1,CAST((julianday('now')-2440587.5)*86400000000 AS INTEGER)));
      END''');
    _db.execute('''CREATE TRIGGER IF NOT EXISTS clear_favorite_removal
      AFTER INSERT ON web_favorites BEGIN
      DELETE FROM removed_favorites WHERE source=NEW.source AND comic=NEW.comic;
      END''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS web_favorites_saved ON web_favorites(saved DESC)',
    );
  }
  final Database _db;

  bool contains(WebFavorite work) => _db.select(
    'SELECT 1 FROM web_favorites WHERE source=? AND comic=?',
    [work.source, work.comic],
  ).isNotEmpty;

  void save(WebFavorite work) => _db.execute(
    'INSERT OR IGNORE INTO web_favorites(source,comic,source_name,title,work_url,cover,saved) VALUES(?,?,?,?,?,?,?)',
    [
      work.source,
      work.comic,
      work.sourceName,
      work.title,
      work.workUrl?.toString(),
      work.cover?.toString(),
      DateTime.now().microsecondsSinceEpoch,
    ],
  );

  void remove(WebFavorite work) => _db.execute(
    'DELETE FROM web_favorites WHERE source=? AND comic=?',
    [work.source, work.comic],
  );

  List<WebFavoriteEntry> entries({required int limit, String query = ''}) => _db
      .select(
        '''
    SELECT f.source, f.comic, f.title AS work_title, f.source_name, f.work_url, f.cover,
           h.rowid, h.seen, h.episode, h.title, h.chapter, h.page, h.chapter_url
    FROM web_favorites f LEFT JOIN history h ON h.rowid = (
      SELECT rowid FROM history WHERE source=f.source AND comic=f.comic
      ORDER BY seen DESC, rowid DESC LIMIT 1
    )
    ${query.isEmpty ? '' : 'WHERE instr(lower(f.title),lower(?))>0 OR instr(lower(f.source_name),lower(?))>0'}
    ORDER BY f.saved DESC, f.rowid DESC LIMIT ?
  ''',
        [
          if (query.isNotEmpty) ...[query, query],
          limit,
        ],
      )
      .map(
        (row) => (
          work: WebFavorite(
            source: row['source'],
            comic: row['comic'],
            title: row['work_title'],
            sourceName: row['source_name'],
            workUrl: _uri(row['work_url']),
            cover: _uri(row['cover']),
          ),
          progress: row['seen'] == null ? null : WebHistoryEntry(row),
        ),
      )
      .toList(growable: false);

  static Uri? _uri(String? value) => value == null ? null : Uri.tryParse(value);
}
