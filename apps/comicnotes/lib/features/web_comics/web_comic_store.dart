import 'dart:convert';
import 'dart:io' show File;

import 'package:comicnotes_sources/comicnotes_sources.dart'
    show PersistentRangeCache;
import 'package:sqlite3/sqlite3.dart';

import 'web_comic_download.dart';
import 'baozi_publisher_covers.dart';

part 'web_favorites_store.dart';
part 'web_account_sync.dart';
part 'web_archive_store.dart';
part 'web_backup.dart';

typedef WebReadingPosition = ({int page, int? half});

class WebHistoryEntry {
  WebHistoryEntry(Row row)
    : id = row['rowid'],
      seen = row['seen'],
      source = row['source'],
      comic = row['comic'],
      episode = row['episode'],
      title = row['title'],
      chapter = row['chapter'],
      page = row['page'],
      chapterUrl = switch (row['chapter_url']) {
        String url when url.isNotEmpty => Uri.tryParse(url),
        _ => null,
      };
  final int id, seen, page;
  final String source, comic, episode, title, chapter;
  final Uri? chapterUrl;
}

/// Local to this device. Opening the website browser loads only source labels.
class WebComicStore {
  WebComicStore(this.path, {this.importDownload, this.pageCache})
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
      'CREATE TABLE IF NOT EXISTS website_japanese_works (source TEXT NOT NULL, comic TEXT NOT NULL, PRIMARY KEY(source, comic)) WITHOUT ROWID',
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
    _db.execute('CREATE INDEX IF NOT EXISTS history_seen ON history(seen)');
    _db.execute(
      'CREATE TABLE IF NOT EXISTS website_home_cache '
      '(site TEXT PRIMARY KEY, snapshot TEXT NOT NULL, updated INTEGER NOT NULL)',
    );
  }
  final PersistentRangeCache? pageCache;
  final String? path;
  final ImportWebComic? importDownload;
  final Database _db;
  late final archives = WebArchiveStore(_db);
  late final favorites = WebFavoritesStore(_db);
  BaoziPublisherCovers? _publisherCovers;
  BaoziPublisherCovers get baoziCovers =>
      _publisherCovers ??= BaoziPublisherCovers(_db);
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
    final saved = row?['choices'];
    if (saved is! String) return {};
    try {
      final choices = jsonDecode(saved);
      if (choices is! Map<String, dynamic>) return {};
      return {
        for (final entry in choices.entries)
          if (entry.value case String value) entry.key: value,
      };
    } on FormatException {
      // Leave the original record untouched until the user explicitly saves.
      return {};
    }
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
    'SELECT * FROM history WHERE source=? ORDER BY seen DESC,rowid DESC LIMIT 8',
    [source],
  );

  // Read from the recent index, even when the reader finished many
  // chapters in the same work. Keep removed sources in the full history.
  List<WebHistoryEntry> continueReading(
    Iterable<String> sources, {
    int limit = 3,
  }) => _db
      .select(
        '''
      SELECT h.rowid,h.* FROM history h
      WHERE h.source IN (SELECT value FROM json_each(?))
      AND h.rowid=(SELECT rowid FROM history
        WHERE source=h.source AND comic=h.comic ORDER BY seen DESC,rowid DESC LIMIT 1)
      ORDER BY h.seen DESC,h.rowid DESC LIMIT ?
    ''',
        [jsonEncode(sources.toList()), limit],
      )
      .map(WebHistoryEntry.new)
      .toList(growable: false);

  List<WebHistoryEntry> history({
    WebHistoryEntry? before,
    int limit = 40,
    String? source,
    String query = '',
  }) {
    final conditions = [
      if (source != null) 'source=?',
      if (query.isNotEmpty)
        '(instr(lower(title),lower(?))>0 OR instr(lower(chapter),lower(?))>0)',
      if (before != null) '(seen,rowid) < (?,?)',
    ];
    return _db
        .select(
          'SELECT rowid,* FROM history ${conditions.isEmpty ? "" : "WHERE ${conditions.join(" AND ")}"} ORDER BY seen DESC,rowid DESC LIMIT ?',
          [
            ?source,
            if (query.isNotEmpty) ...[query, query],
            if (before != null) ...[before.seen, before.id],
            limit,
          ],
        )
        .map(WebHistoryEntry.new)
        .toList();
  }

  ({String snapshot, DateTime updated})? cachedHome(String site) {
    final row = _db.select(
      'SELECT snapshot,updated FROM website_home_cache WHERE site=?',
      [site],
    ).firstOrNull;
    return row == null
        ? null
        : (
            snapshot: row['snapshot'] as String,
            updated: DateTime.fromMillisecondsSinceEpoch(row['updated'] as int),
          );
  }

  void cacheHome(String site, String snapshot) {
    if (snapshot.length > 512 * 1024) return;
    _db.execute('INSERT OR REPLACE INTO website_home_cache VALUES(?,?,?)', [
      site,
      snapshot,
      DateTime.now().millisecondsSinceEpoch,
    ]);
  }

  Row? lastRead(String source, String comic) => _db.select(
    'SELECT episode,chapter,page,chapter_url,version,seen FROM history WHERE source=? AND comic=? ORDER BY seen DESC,rowid DESC LIMIT 1',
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
    DateTime? seenAt,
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
        (seenAt ?? DateTime.now()).microsecondsSinceEpoch,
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

  void rememberJapaneseWork(String source, String comic) => _db.execute(
    'INSERT OR IGNORE INTO website_japanese_works VALUES(?,?)',
    [source, comic],
  );

  bool isJapaneseWork(String source, String comic) => _db.select(
    'SELECT 1 FROM website_japanese_works WHERE source=? AND comic=?',
    [source, comic],
  ).isNotEmpty;

  void rememberWebsiteChapter(String site, String url) => _db.execute(
    'INSERT OR REPLACE INTO website_history VALUES(?,?)',
    [site, url],
  );

  void close() {
    _publisherCovers?.close();
    _db.dispose();
  }
}
