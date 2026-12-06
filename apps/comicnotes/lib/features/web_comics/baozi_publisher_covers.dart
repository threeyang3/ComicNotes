import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../library/series_artwork_title_variants.dart';
import 'web_comic_http.dart';

/// Matches the public Kuaikan catalog only when a Baozi work's own cover fails.
class BaoziPublisherCovers {
  BaoziPublisherCovers(this._db) {
    _db.execute(
      'CREATE TABLE IF NOT EXISTS baozi_publisher_covers '
      '(comic TEXT PRIMARY KEY, url TEXT NOT NULL, updated INTEGER NOT NULL)',
    );
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 7))
        .millisecondsSinceEpoch;
    _db.execute('DELETE FROM baozi_publisher_covers WHERE updated < ?', [
      cutoff,
    ]);
    for (final row in _db.select(
      'SELECT comic,url FROM baozi_publisher_covers ORDER BY updated',
    )) {
      final url = _artwork(row['url']);
      if (url != null) _verified[row['comic'] as String] = url;
    }
  }

  final Database _db;
  final _verified = <String, Uri>{};
  final _pending = <String, Future<Uri?>>{};
  final _http = WebComicHttp();
  bool _closed = false;

  // Baozi's search links can omit the suffix on the work page URL.
  // Match the published artwork and title across those aliases.
  static String workKey(Uri page, Uri? cover, String title) {
    if (cover != null &&
        cover.path.startsWith('/cover/') &&
        !cover.path.endsWith('/default_cover.png')) {
      return jsonEncode([title, cover.host, cover.path]);
    }
    return page.pathSegments.where((s) => s.isNotEmpty).last;
  }

  Uri? cached(String comic) => _verified[comic];

  Future<Uri?> lookup(String comic, String title, String author) {
    final known = cached(comic);
    if (_closed || known != null || title.isEmpty || author.isEmpty) {
      return Future.value(known);
    }
    return _pending.putIfAbsent(
      comic,
      () => _lookup(comic, title, author).whenComplete(() {
        _pending.remove(comic);
      }),
    );
  }

  Future<Uri?> _lookup(String comic, String title, String author) async {
    final endpoint = Uri.https('www.kuaikanmanhua.com', '/search/web/complex', {
      'q': title,
      'f': '3',
    });
    try {
      final response = await _http.read(endpoint.toString(), limit: 512 * 1024);
      if (response.status != 200 || _closed) return null;
      final body = jsonDecode(utf8.decode(response.bytes));
      if (body case {
        'code': 200,
        'data': {'topics': {'hit': final List hits}},
      }) {
        final cover = await match(hits, title, author);
        if (cover == null || _closed) return null;
        final now = DateTime.now().millisecondsSinceEpoch;
        _db.execute(
          'INSERT OR REPLACE INTO baozi_publisher_covers VALUES(?,?,?)',
          [comic, cover.toString(), now],
        );
        _verified[comic] = cover;
        if (_verified.length > 256) {
          final oldest = _verified.keys.first;
          _verified.remove(oldest);
          _db.execute('DELETE FROM baozi_publisher_covers WHERE comic=?', [
            oldest,
          ]);
        }
        return cover;
      }
    } on Exception {
      // A failed metadata request leaves the work and its reader usable.
    } on StateError {
      // Closing the source cancels requests still waiting on the network.
    }
    return null;
  }

  static final _separators = RegExp(r'[\s\p{P}]+', unicode: true);
  static String _key(String s) => s.toLowerCase().replaceAll(_separators, '');

  static Future<Uri?> match(List hits, String title, String author) async {
    if (author.trim().isEmpty || title.trim().isEmpty) return null;
    final titles = {
      title,
      ...await seriesArtworkTitleVariants(title),
    }.map(_key).toSet();
    final authors = {
      author,
      ...await seriesArtworkTitleVariants(author),
    }.map(_key).toSet();
    Uri? matched;
    for (final hit in hits) {
      if (hit case {
        'title': final String name,
        'user': {'nickname': final String creator},
      }) {
        if (!titles.contains(_key(name)) || !authors.contains(_key(creator))) {
          continue;
        }
        if (matched != null) return null;
        matched = _artwork(hit['vertical_image_url']);
        if (matched == null) return null;
      }
    }
    return matched;
  }

  static Uri? _artwork(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    return uri != null &&
            uri.scheme == 'https' &&
            uri.port == 443 &&
            uri.userInfo.isEmpty &&
            uri.host.endsWith('.v3mh.com') &&
            uri.path.startsWith('/image/')
        ? uri
        : null;
  }

  void close() {
    _closed = true;
    _http.close();
  }
}
