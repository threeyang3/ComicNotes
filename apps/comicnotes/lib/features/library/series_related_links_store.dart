import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:sqlite3/sqlite3.dart';

class SeriesRelatedLink {
  const SeriesRelatedLink({required this.id, required this.url, this.label});

  final String id;
  final String url;
  final String? label;

  Uri get uri => Uri.parse(url);
}

final _invalidWebUrlCharacters = RegExp(r'[\s\x00-\x1f\x7f\\]');
final _webAuthority = RegExp(r'^https?://([^/?#]+)', caseSensitive: false);

Uri? parseSeriesWebUrl(String input) {
  final value = input.trim();
  final authority = _webAuthority.firstMatch(value)?.group(1);
  if (authority == null ||
      authority.contains('@') ||
      _invalidWebUrlCharacters.hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  return uri == null || uri.host.isEmpty ? null : uri;
}

/// User-managed links are keyed by series and included in the SQLite backup.
class SeriesRelatedLinksStore {
  SeriesRelatedLinksStore(this._database, {this.onChanged}) {
    _database.execute('''CREATE TABLE IF NOT EXISTS series_related_links (
      series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE,
      id TEXT NOT NULL,
      url TEXT NOT NULL,
      label TEXT,
      position INTEGER NOT NULL,
      PRIMARY KEY (series_id, id)
    )''');
  }

  final Database _database;
  final void Function()? onChanged;

  List<SeriesRelatedLink> linksFor(SeriesId id) => [
    for (final row in _database.select(
      'SELECT id, url, label FROM series_related_links WHERE series_id = ? ORDER BY position, id',
      [id.value],
    ))
      SeriesRelatedLink(
        id: row['id'] as String,
        url: row['url'] as String,
        label: row['label'] as String?,
      ),
  ];

  SeriesRelatedLink add(
    SeriesId id, {
    required String url,
    String? label,
    String? linkId,
  }) {
    final link = _validatedLink(linkId ?? generateUuidV4(), url, label);
    _database.execute(
      '''INSERT INTO series_related_links (series_id, id, url, label, position)
         VALUES (?, ?, ?, ?, (
           SELECT COALESCE(MAX(position) + 1, 0)
           FROM series_related_links WHERE series_id = ?
         ))''',
      [id.value, link.id, link.url, link.label, id.value],
    );
    onChanged?.call();
    return link;
  }

  SeriesRelatedLink edit(
    SeriesId id,
    String linkId, {
    required String url,
    String? label,
  }) {
    final link = _validatedLink(linkId, url, label);
    _database.execute(
      'UPDATE series_related_links SET url = ?, label = ? WHERE series_id = ? AND id = ?',
      [link.url, link.label, id.value, link.id],
    );
    if (_database.updatedRows == 0) throw StateError(tr('找不到该系列的书签。'));
    onChanged?.call();
    return link;
  }

  void remove(SeriesId id, String linkId) {
    _database.execute(
      'DELETE FROM series_related_links WHERE series_id = ? AND id = ?',
      [id.value, linkId],
    );
    if (_database.updatedRows > 0) onChanged?.call();
  }

  void move(SeriesId id, String linkId, int offset) {
    if (offset != -1 && offset != 1) {
      throw ArgumentError.value(offset, 'offset', 'Expected a single step');
    }
    var changed = false;
    _database.execute('SAVEPOINT series_related_links_move');
    try {
      final links = _database.select(
        'SELECT id, position FROM series_related_links WHERE series_id = ? ORDER BY position, id',
        [id.value],
      );
      final index = links.indexWhere((row) => row['id'] == linkId);
      final neighbor = index + offset;
      if (index >= 0 && neighbor >= 0 && neighbor < links.length) {
        changed = true;
        final adjacent = links[neighbor];
        _database.execute(
          '''UPDATE series_related_links
             SET position = CASE id WHEN ? THEN ? ELSE ? END
             WHERE series_id = ? AND id IN (?, ?)''',
          [
            linkId,
            adjacent['position'],
            links[index]['position'],
            id.value,
            linkId,
            adjacent['id'],
          ],
        );
      }
      _database.execute('RELEASE series_related_links_move');
    } catch (_) {
      _database.execute('ROLLBACK TO series_related_links_move');
      _database.execute('RELEASE series_related_links_move');
      rethrow;
    }
    if (changed) onChanged?.call();
  }
}

SeriesRelatedLink _validatedLink(String id, String url, String? label) {
  if (parseSeriesWebUrl(url) == null) {
    throw FormatException(tr('请输入有效的 HTTP 或 HTTPS 网页地址。'));
  }
  final name = label?.trim();
  return SeriesRelatedLink(
    id: id,
    url: url.trim(),
    label: name == null || name.isEmpty ? null : name,
  );
}
