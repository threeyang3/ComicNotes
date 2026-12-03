import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'web_comic_download.dart';

typedef WebReadingPosition = ({int page, int? half});

/// Local to this device. Opening the website browser loads only source labels.
class WebComicStore {
  WebComicStore(this.path, {this.importDownload})
    : _db = path == null ? sqlite3.openInMemory() : sqlite3.open(path) {
    _db.execute(
      'CREATE TABLE IF NOT EXISTS sources (id TEXT PRIMARY KEY, name TEXT NOT NULL, version TEXT NOT NULL, script TEXT NOT NULL)',
    );
    _db.execute(
      'CREATE TABLE IF NOT EXISTS settings (source TEXT PRIMARY KEY, choices TEXT NOT NULL)',
    );
    _db.execute(
      'CREATE TABLE IF NOT EXISTS website_history (site TEXT PRIMARY KEY, chapter_url TEXT NOT NULL)',
    );
    _db.execute(
      'CREATE TABLE IF NOT EXISTS history (source TEXT NOT NULL, comic TEXT NOT NULL, episode TEXT NOT NULL, title TEXT NOT NULL, chapter TEXT NOT NULL, version TEXT NOT NULL, page INTEGER NOT NULL, seen INTEGER NOT NULL, split_half INTEGER, chapter_url TEXT, PRIMARY KEY(source, comic, episode))',
    );
    final columns = _db
        .select('PRAGMA table_info(history)')
        .map((r) => r['name'])
        .toSet();
    if (!columns.contains('split_half')) {
      _db.execute('ALTER TABLE history ADD COLUMN split_half INTEGER');
    }
    if (!columns.contains('chapter_url')) {
      _db.execute('ALTER TABLE history ADD COLUMN chapter_url TEXT');
    }
    _db.execute(
      'CREATE INDEX IF NOT EXISTS history_work_recent ON history(source, comic, seen DESC)',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS history_recent ON history(source, seen DESC)',
    );
  }
  final String? path;
  final ImportWebComic? importDownload;
  final Database _db;
  List<Row>? _sourceLabels;
  final _recent = <String, List<Row>>{};
  List<Row> get sources => _sourceLabels ??= _db.select(
    'SELECT id,name,version FROM sources ORDER BY name,id',
  );
  String script(String key) => _db.select(
    'SELECT script FROM sources WHERE id=?',
    [key],
  ).single['script'];
  void save(Map meta, String script) {
    _db.execute(
      'INSERT INTO sources VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,version=excluded.version,script=excluded.script',
      [meta['key'], meta['name'], meta['version'], script],
    );
    _sourceLabels = null;
  }

  Map<String, String> settings(String key) {
    final row = _db.select('SELECT choices FROM settings WHERE source=?', [
      key,
    ]).firstOrNull;
    return row == null
        ? {}
        : (jsonDecode(row['choices']) as Map).cast<String, String>();
  }

  void saveSettings(String key, Map<String, String> choices) => _db.execute(
    'INSERT OR REPLACE INTO settings VALUES(?,?)',
    [key, jsonEncode(choices)],
  );

  // Progress survives removing and re-importing the same source.
  void remove(String key) {
    _db.execute('DELETE FROM sources WHERE id=?', [key]);
    _sourceLabels = null;
  }

  List<Row> recent(String source) => _recent[source] ??= _db.select(
    'SELECT * FROM history WHERE source=? ORDER BY seen DESC LIMIT 8',
    [source],
  );
  Row? lastRead(String source, String comic) => _db.select(
    'SELECT episode,chapter,page,chapter_url FROM history WHERE source=? AND comic=? ORDER BY seen DESC LIMIT 1',
    [source, comic],
  ).firstOrNull;

  WebReadingPosition position(
    String source,
    String comic,
    String? episode,
    String version,
  ) {
    final row = _db.select(
      'SELECT page,split_half FROM history WHERE source=? AND comic=? AND episode=? AND version=?',
      [source, comic, episode ?? '', version],
    ).firstOrNull;
    return (page: row?['page'] as int? ?? 0, half: row?['split_half'] as int?);
  }

  int resume(String source, String comic, String? episode, String version) =>
      position(source, comic, episode, version).page;
  void remember(
    String source,
    String comic,
    String? episode,
    String title,
    String chapter,
    String version,
    int page, {
    int? half,
    Uri? chapterUrl,
  }) {
    _db.execute(
      'INSERT OR REPLACE INTO history(source,comic,episode,title,chapter,version,page,seen,split_half,chapter_url) VALUES(?,?,?,?,?,?,?,?,?,?)',
      [
        source,
        comic,
        episode ?? '',
        title,
        chapter,
        version,
        page,
        DateTime.now().microsecondsSinceEpoch,
        half,
        chapterUrl?.toString(),
      ],
    );
    _recent.remove(source);
  }

  String? lastWebsiteChapter(String site) =>
      _db.select('SELECT chapter_url FROM website_history WHERE site=?', [
            site,
          ]).firstOrNull?['chapter_url']
          as String?;

  void rememberWebsiteChapter(String site, String url) => _db.execute(
    'INSERT OR REPLACE INTO website_history VALUES(?,?)',
    [site, url],
  );

  void close() => _db.dispose();
}
