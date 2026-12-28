part of 'sqlite_catalog_store.dart';

const _builtinId = 'manjian-cloud-opds';
const _unspecifiedTime = '1970-01-01T00:00:00.000Z';
typedef _Object = Map<String, dynamic>;
typedef _EntryKey = (String, String);

bool _safeAddress(Uri uri) {
  try {
    return (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment &&
        !uri.hasQuery &&
        uri.toString().length <= 4096 &&
        !_sensitive.hasMatch(uri.pathSegments.join('/'));
  } on FormatException {
    return false;
  }
}

final _sensitive = RegExp(
  r'(^|[?&#;/])(?:token|access[_-]?token|password|passwd|secret|credential|api[_-]?key|signature|authorization|sig|auth)(?:[=:/]|$)',
  caseSensitive: false,
);

/// Never synchronize an acquisition URL, PSE template or a signed feed.
/// The built-in gateway has a single stable path parameter on subdirectories.
Uri? _safeFeed(CatalogConnection connection, Uri uri) {
  if (!uri.hasAuthority ||
      uri.scheme != connection.uri.scheme ||
      uri.host != connection.uri.host ||
      uri.port != connection.uri.port ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment)
    return null;
  if (!uri.hasQuery)
    return _safeAddress(uri) &&
            (connection.id != _builtinId || connection.uri == uri)
        ? uri
        : null;
  if (connection.id != _builtinId ||
      uri.path != '/v1/opds/browse' ||
      uri.toString().length > 8192)
    return null;
  final Map<String, List<String>> params;
  try {
    params = uri.queryParametersAll;
  } on FormatException {
    return null;
  }
  if (params.length != 1 || params['path']?.length != 1) return null;
  final path = params['path']!.single;
  if (path.contains(RegExp(r'[\x00-\x1f\\?#&]')) ||
      path.split('/').contains('..') ||
      _sensitive.hasMatch(path))
    return null;
  return uri.replace(queryParameters: {'path': path});
}

bool _safeIdentity(String id) {
  if (id.isEmpty || id.length > 8192) return false;
  final uri = Uri.tryParse(id);
  if (uri == null || uri.hasQuery || uri.userInfo.isNotEmpty) return false;
  try {
    final decoded = Uri.decodeComponent(id);
    return !decoded.contains(RegExp(r'[\x00-\x1f]')) &&
        !_sensitive.hasMatch(decoded);
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

final _scope = RegExp(r'^(?:anonymous|basic:[0-9a-f]{64})$');
final _technical = RegExp(r'^[a-zA-Z0-9:_-]{1,256}$');

bool _syncable(CatalogConnection c) =>
    _technical.hasMatch(c.id) &&
    _safeAddress(c.uri) &&
    (c.id == _builtinId
        ? c.accountScope == 'manjian:bearer' &&
              c.uri.scheme == 'https' &&
              c.uri.path == '/v1/opds/catalog'
        : _scope.hasMatch(c.accountScope));

Never _invalid() => throw const FormatException('Invalid OPDS sync data');

void _check(bool ok) {
  if (!ok) _invalid();
}

String _text(Object? value, [int limit = 4096]) {
  if (value is! String ||
      value.isEmpty ||
      value.length > limit ||
      value.contains('\u0000'))
    _invalid();
  return value;
}

String _time(Object? value) {
  final raw = _text(value, 40);
  final parsed = DateTime.tryParse(raw);
  if (parsed == null ||
      !parsed.isUtc ||
      parsed.year < 1970 ||
      parsed.year > 9999)
    _invalid();
  return raw;
}

_Object _fields(Object? value, String keys) {
  final names = keys.split(' ');
  if (value is! _Object ||
      value.length != names.length ||
      !names.every(value.containsKey))
    _invalid();
  return value;
}

const _connectionKeys = 'id name uri account_scope created_at updated_at';
const _entryKeys =
    'connection_id entry_id title authors summary published updated favorite local_title local_summary created_at updated_at favorite_at metadata_at feed';
const _resourceKeys =
    'document_id connection_id entry_id resource_key content_version format fingerprint created_at pages progress membership previous read';
const _bookKeys =
    'series_id series_title publication_id title type number sort_order';

/// Only explicitly retained entries, never the directory listing. Identity
/// checks are shared by both transports, including on our own outgoing data.
final class CatalogSyncSnapshot {
  CatalogSyncSnapshot._(this.connections, this.entries, this.resources);
  final List<_Object> connections, entries, resources;

  bool get isEmpty => connections.isEmpty;
  _Object toJson() => {
    'connections': connections,
    'entries': entries,
    'resources': resources,
  };

  final documents = <String>{}, publications = <String>{}, series = <String>{};
  void _include(_Object row) {
    final id = row['document_id'] as String;
    documents.add(id);
    series.add('external-view-${row['connection_id']}');
    publications.add('external-view-$id');
    for (final pair in row['previous'] as List) {
      series.add(pair[0] as String);
      publications.add(pair[1] as String);
    }
    final book = row['membership']?[1];
    if (book != null) {
      series.add(book['series_id'] as String);
      publications.add(book['publication_id'] as String);
    }
  }

  factory CatalogSyncSnapshot.decode(Object? value) {
    try {
      final data = _fields(value, 'connections entries resources');
      List<_Object> rows(String key, String fields) {
        final list = data[key];
        if (list is! List || list.length > 50000) _invalid();
        return [for (final raw in list) _fields(raw, fields)];
      }

      final result = CatalogSyncSnapshot._(
        rows('connections', _connectionKeys),
        rows('entries', _entryKeys),
        rows('resources', _resourceKeys),
      );
      final connections = <String, CatalogConnection>{};
      final entries = <_EntryKey>{};
      for (final r in result.connections) {
        final c = CatalogConnection(
          id: _text(r['id'], 256),
          name: _text(r['name']),
          uri: Uri.parse(_text(r['uri'])),
          accountScope: _text(r['account_scope'], 256),
        );
        _check(
          _syncable(c) &&
              !connections.containsKey(c.id) &&
              c.name.trim().isNotEmpty,
        );
        connections[c.id] = c;
        _time(r['created_at']);
        _time(r['updated_at']);
      }
      for (final r in result.entries) {
        final c = connections[r['connection_id']];
        final id = _text(r['entry_id'], 8192);
        if (c == null || !_safeIdentity(id) || !entries.add((c.id, id)))
          _invalid();
        _check(r['title'] is String && r['title'].length <= 4096);
        _check(
          r['authors'] is List &&
              (r['authors'] as List).every(
                (a) => a is String && a.length <= 4096,
              ),
        );
        for (final k in [
          'summary',
          'published',
          'updated',
          'local_title',
          'local_summary',
        ]) {
          final v = r[k];
          if (v != null)
            _check(
              v is String && v.length <= (k == 'local_title' ? 4096 : 131072),
            );
        }
        _check(r['favorite'] is bool);
        for (final k in [
          'created_at',
          'updated_at',
          'favorite_at',
          'metadata_at',
        ]) {
          _time(r[k]);
        }
        if (r['feed'] != null) {
          final uri = Uri.parse(_text(r['feed'], 8192));
          _check(_safeFeed(c, uri) == uri);
        }
      }
      final versions = <(String, String, String, String)>{};
      for (final r in result.resources) {
        final cid = _text(r['connection_id'], 256);
        final eid = _text(r['entry_id'], 8192);
        final id = _text(r['document_id'], 256);
        final key = _text(r['resource_key'], 256);
        final version = _text(r['content_version'], 256);
        _check(
          entries.contains((cid, eid)) &&
              id.startsWith('opds-') &&
              _technical.hasMatch(id) &&
              !result.documents.contains(id) &&
              _technical.hasMatch(version) &&
              versions.add((cid, eid, key, version)),
        );
        _time(r['created_at']);
        final format = r['format'];
        final remote = format == 'remotePages';
        _check(
          remote
              ? key == 'pse'
              : const ['cbz', 'pdf', 'epub'].contains(format) &&
                    key == 'file:$format',
        );
        final fp = r['fingerprint'];
        if (fp != null) _text(fp, 1024);
        final pages = r['pages'] as List;
        _check(
          pages.length <= 50000 &&
              (!remote || (pages.isNotEmpty && pages.length <= 20000)),
        );
        final pageIds = <String>{};
        for (final raw in pages) {
          final page = raw as List;
          _check(
            page.length == (remote ? 2 : 8) && pageIds.add(_text(page[0], 512)),
          );
          if (remote) {
            _check(
              page[1] == null ||
                  page[1] is int && page[1] > 0 && page[1] <= 8192,
            );
          } else {
            _text(page[1], 8192);
            if (page[2] != null) _text(page[2], 1024);
            _text(page[3], 8192);
            _check(
              page
                  .skip(4)
                  .every((n) => n is int && n >= 0 && n <= 9007199254740991),
            );
          }
        }
        if (r['progress'] case final List p) {
          _check(
            p.length == 4 &&
                p[0] is int &&
                p[0] >= 0 &&
                p[0] < pages.length &&
                (p[1] == null || p[1] == pages[p[0]][0]) &&
                p[2] is bool,
          );
          _time(p[3]);
        } else if (r['progress'] != null) {
          _invalid();
        }
        final previous = r['previous'] as List;
        final seen = <(String, String)>{};
        for (final pair in previous) {
          _check(
            pair is List &&
                pair.length == 2 &&
                seen.add((_text(pair[0], 512), _text(pair[1], 512))),
          );
        }
        if (r['membership'] case final List m) {
          _check(m.length == 2);
          _time(m[0]);
          if (m[1] != null) {
            final b = _fields(m[1], _bookKeys);
            _text(b['series_id'], 512);
            _text(b['publication_id'], 512);
            _text(b['title']);
            _text(b['series_title']);
            _check(
              PublicationType.values.any((t) => t.name == b['type']) &&
                  (b['number'] == null || b['number'] is int) &&
                  b['sort_order'] is int,
            );
          }
        } else if (r['membership'] != null) {
          _invalid();
        }
        if (r['read'] case final List flag) {
          _check(
            flag.length == 2 && flag[1] is bool && r['membership']?[1] != null,
          );
          _time(flag[0]);
        } else if (r['read'] != null) {
          _invalid();
        }
        result._include(r);
      }
      return result;
    } on TypeError {
      _invalid();
    } on ArgumentError {
      _invalid();
    }
  }
}

extension CatalogSyncStore on SqliteCatalogStore {
  static bool canSyncEntry(CatalogConnection connection, String entryId) =>
      _syncable(connection) && _safeIdentity(entryId);
  bool get hasSyncData => _db
      .select(
        '''SELECT 1 FROM catalog_connections c
    WHERE c.id<>? OR EXISTS(SELECT 1 FROM catalog_entries e WHERE e.connection_id=c.id) LIMIT 1''',
        [_builtinId],
      )
      .isNotEmpty;

  Uri? syncFeedUri(String connectionId, String entryId) {
    final connection = connectionById(connectionId);
    if (connection == null) return null;
    final raw =
        _db.select(
              'SELECT feed_uri FROM catalog_entry_sync WHERE connection_id=? AND entry_id=?',
              [connectionId, entryId],
            ).firstOrNull?['feed_uri']
            as String?;
    return raw == null ? null : _safeFeed(connection, Uri.parse(raw));
  }

  List<(String, String)> pendingSyncFeedUris({int limit = 24}) => [
    for (final r in _db.select(
      '''SELECT s.connection_id,s.entry_id FROM catalog_entry_sync s
      JOIN catalog_connections c ON c.id=s.connection_id JOIN catalog_entries e USING(connection_id,entry_id)
      WHERE c.connected=1 AND s.feed_checked=0 AND json_extract(e.snapshot_json,'\$.identityIsStable') IS NOT 0
      ORDER BY e.updated_at DESC LIMIT ?''',
      [limit],
    ))
      (r[0] as String, r[1] as String),
  ];

  void saveSyncFeedUri(String connectionId, String entryId, Uri? sourceUri) {
    final c = connectionById(connectionId);
    if (c == null) return;
    _db.execute(
      '''UPDATE catalog_entry_sync SET feed_checked=1,feed_uri=?
      WHERE connection_id=? AND entry_id=? AND feed_uri IS NULL''',
      [
        sourceUri == null ? null : _safeFeed(c, sourceUri)?.toString(),
        connectionId,
        entryId,
      ],
    );
  }

  void retainMemberships(DocumentId id) {
    _db.execute(
      '''INSERT OR IGNORE INTO catalog_previous_memberships
      SELECT pd.document_id,p.series_id,pd.publication_id
      FROM publication_documents pd JOIN publications p ON p.id=pd.publication_id
      WHERE pd.document_id=?''',
      [id.value],
    );
  }

  void markMembership(DocumentId id, {bool readOnly = false}) {
    final now = DateTime.now().toUtc().toIso8601String();
    _db.execute(
      '''INSERT INTO catalog_membership_sync(document_id,changed_at,read_at)
      VALUES(?,?,?) ON CONFLICT(document_id) DO UPDATE SET
      changed_at=CASE WHEN ? THEN changed_at ELSE excluded.changed_at END,
      read_at=excluded.read_at''',
      [id.value, now, readOnly ? now : null, readOnly ? 1 : 0],
    );
  }

  CatalogSyncSnapshot syncSnapshot({Set<SeriesId> hidden = const {}}) {
    final visibility = hidden.isEmpty
        ? CatalogVisibility.unrestricted
        : this.visibility((id) => !hidden.contains(id));
    final seen = <_EntryKey>{};
    final connections = <String, _Object>{};
    for (final row in _db.select(
      '''SELECT id,name,uri,account_scope,created_at,updated_at
      FROM catalog_connections ORDER BY id''',
    )) {
      final connection = SqliteCatalogStore._connection(row);
      if (!_syncable(connection)) continue;
      // Login creates this connection independently on every device. Its
      // translated display name and local sign-in date are not user edits.
      connections[connection.id] = {
        ...row,
        if (connection.id == _builtinId) ...{
          'name': '漫笺云端漫画库',
          'created_at': _unspecifiedTime,
          'updated_at': _unspecifiedTime,
        },
      };
    }
    final entries = <_Object>[];
    for (final r in _db.select(
      '''SELECT e.*,s.metadata_at,s.favorite_at,s.feed_uri FROM catalog_entries e
      JOIN catalog_entry_sync s USING(connection_id,entry_id) ORDER BY connection_id,entry_id''',
    )) {
      final cid = r['connection_id'] as String, eid = r['entry_id'] as String;
      if (!connections.containsKey(cid) ||
          !_safeIdentity(eid) ||
          visibility.sharesPrivateData(cid, eid))
        continue;
      final entry = CatalogEntry.fromJson(
        jsonDecode(r['snapshot_json'] as String) as _Object,
      );
      if (!entry.identityIsStable) continue;
      seen.add((cid, eid));
      entries.add({
        for (final k in ['connection_id', 'entry_id']) k: r[k],
        'title': entry.title,
        'authors': entry.authors,
        'summary': entry.summary,
        'published': entry.published,
        'updated': entry.updated,
        'favorite': r['favorite'] == 1,
        for (final k in [
          'local_title',
          'local_summary',
          'created_at',
          'updated_at',
          'favorite_at',
          'metadata_at',
        ])
          k: r[k],
        'feed': r['feed_uri'],
      });
    }
    if (!seen.any((e) => e.$1 == _builtinId)) connections.remove(_builtinId);
    final previous = <String, List<List<String>>>{};
    for (final row in _db.select(
      'SELECT * FROM catalog_previous_memberships ORDER BY document_id,series_id,publication_id',
    )) {
      (previous[row[0] as String] ??= []).add([
        row[1] as String,
        row[2] as String,
      ]);
    }
    final resources = <_Object>[];
    for (final r in _db.select(
      '''SELECT r.*,d.format,d.fingerprint,d.page_count,
      rp.page_index,rp.page_id,rp.completed,rp.updated_at AS progress_at
      FROM catalog_resources r JOIN documents d ON d.id=r.document_id
      LEFT JOIN reading_progress rp ON rp.document_id=d.id ORDER BY r.created_at,r.document_id''',
    )) {
      final id = r['document_id'] as String;
      if (!seen.contains((r['connection_id'], r['entry_id']))) continue;
      final pageRows = _pages(id, r['format'] == 'remotePages');
      if (pageRows.length != r['page_count']) _invalid();
      final book = _membership(id, r['created_at'] as String);
      resources.add({
        for (final k in [
          'document_id',
          'connection_id',
          'entry_id',
          'resource_key',
          'content_version',
          'format',
          'fingerprint',
          'created_at',
        ])
          k: r[k],
        'pages': pageRows,
        'progress': r['page_index'] == null
            ? null
            : [
                r['page_index'],
                r['page_id'],
                r['completed'] == 1,
                r['progress_at'],
              ],
        'membership': book.membership,
        'previous': previous[id] ?? const [],
        'read': book.read,
      });
    }
    return CatalogSyncSnapshot.decode({
      'connections': connections.values.toList(),
      'entries': entries,
      'resources': resources,
    });
  }

  List<List<Object?>> _pages(String id, bool remote) => [
    for (final p in _db.select(
      '''SELECT page_id,source_name,fingerprint,locator_json FROM document_pages
      WHERE document_id=? ORDER BY page_index''',
      [id],
    ))
      _encodePage(p, remote),
  ];

  List<Object?> _encodePage(Row p, bool remote) {
    final loc = SourcePageLocator.fromJson(
      jsonDecode(p['locator_json'] as String) as _Object,
    );
    if (remote) return [p['page_id'], loc.renditionMaxWidth];
    return [
      p['page_id'],
      p['source_name'],
      p['fingerprint'],
      loc.entryName,
      loc.entryOccurrence,
      loc.archiveOrder,
      loc.uncompressedSize,
      loc.crc32,
    ];
  }

  ({List? membership, List? read}) _membership(String id, String created) {
    final state = _db.select(
      'SELECT * FROM catalog_membership_sync WHERE document_id=?',
      [id],
    ).firstOrNull;
    final time = state?['changed_at'] ?? created;
    final link = _db
        .select(
          '''SELECT p.series_id,s.title AS series_title,p.id AS publication_id,p.title,p.type,p.number,p.sort_order
        FROM publication_documents pd JOIN publications p ON p.id=pd.publication_id
        JOIN series s ON s.id=p.series_id WHERE pd.document_id=? ORDER BY pd.sort_order,p.id LIMIT 1''',
          [id],
        )
        .firstOrNull;
    if (link == null) {
      final removed = _db.select(
        'SELECT 1 FROM library_deleted_documents WHERE document_id=?',
        [id],
      ).isNotEmpty;
      return (membership: removed ? [time, null] : null, read: null);
    }
    final read = _db.select(
      'SELECT is_read FROM document_read_overrides WHERE document_id=?',
      [id],
    ).firstOrNull;
    return (
      membership: [
        time,
        {...link},
      ],
      read: read == null ? null : [state?['read_at'] ?? time, read[0] == 1],
    );
  }
}
