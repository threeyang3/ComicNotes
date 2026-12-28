part of 'sqlite_catalog_store.dart';

/// Never grant network access from a snapshot or replace a local replica.
extension CatalogSyncMerge on SqliteCatalogStore {
  bool mergeSyncSnapshots(
    Iterable<CatalogSyncSnapshot> peers, {
    Set<SeriesId> hidden = const {},
  }) => _transaction(() {
    int changes() => _db.select('SELECT total_changes()').single[0] as int;
    final before = changes();
    final blocked = hidden.isEmpty
        ? CatalogVisibility.unrestricted
        : visibility((id) => !hidden.contains(id));
    for (final peer in peers) {
      for (final c in peer.connections) {
        _mergeConnection(c);
      }
      for (final e in peer.entries) {
        _check(!blocked.sharesPrivateData(e['connection_id'], e['entry_id']));
        _mergeEntry(e);
      }
      for (final r in peer.resources) {
        final series = r['membership']?[1]?['series_id'];
        if (series != null && hidden.contains(SeriesId(series))) _invalid();
        for (final pair in r['previous'] as List) {
          if (hidden.contains(SeriesId(pair[0]))) _invalid();
        }
        _mergeResource(r);
      }
    }
    return changes() != before;
  });

  void _mergeConnection(_Object c) {
    final row = _db.select('SELECT * FROM catalog_connections WHERE id=?', [
      c['id'],
    ]).firstOrNull;
    if (row == null) {
      _db.execute(
        '''INSERT INTO catalog_connections
        (id,name,uri,account_scope,created_at,updated_at,connected,allow_insecure_http)
        VALUES (?,?,?,?,?,?,0,0)''',
        [for (final k in _connectionKeys.split(' ')) c[k]],
      );
      return;
    }
    _check(
      row['uri'] == c['uri'] && row['account_scope'] == c['account_scope'],
    );
    if (c['id'] == _builtinId) return;
    final rename = _wins(
      c['updated_at'],
      row['updated_at'],
      c['name'],
      row['name'],
    );
    final earlier = DateTime.parse(
      c['created_at'],
    ).isBefore(DateTime.parse(row['created_at']));
    if (rename || earlier) {
      _db.execute(
        'UPDATE catalog_connections SET name=?,updated_at=?,created_at=? WHERE id=?',
        [
          rename ? c['name'] : row['name'],
          rename ? c['updated_at'] : row['updated_at'],
          earlier ? c['created_at'] : row['created_at'],
          c['id'],
        ],
      );
    }
  }

  void _mergeEntry(_Object e) {
    final keys = [e['connection_id'], e['entry_id']];
    final old = _db.select(
      '''SELECT e.*,s.favorite_at,s.metadata_at,s.feed_uri FROM catalog_entries e
      JOIN catalog_entry_sync s USING(connection_id,entry_id) WHERE connection_id=? AND entry_id=?''',
      keys,
    ).firstOrNull;
    final metadata = CatalogEntry(
      id: e['entry_id'],
      title: e['title'],
      sourceUri: connectionById(e['connection_id'])!.uri,
      authors: (e['authors'] as List).cast<String>(),
      summary: e['summary'],
      published: e['published'],
      updated: e['updated'],
    );
    final json = jsonEncode(metadata.toJson());
    _check(utf8.encode(json).length <= 128 * 1024);
    final favorite = e['favorite'] ? 1 : 0;
    if (old == null) {
      _db.execute(
        '''INSERT INTO catalog_entries(connection_id,entry_id,snapshot_json,favorite,
        local_title,local_summary,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?)''',
        [
          ...keys,
          json,
          favorite,
          e['local_title'],
          e['local_summary'],
          e['created_at'],
          e['updated_at'],
        ],
      );
      _db.execute(
        '''INSERT INTO catalog_entry_sync
        (connection_id,entry_id,favorite_at,metadata_at,feed_uri,feed_checked) VALUES(?,?,?,?,?,1)''',
        [...keys, e['favorite_at'], e['metadata_at'], e['feed']],
      );
      return;
    }
    final oldEntry = CatalogEntry.fromJson(
      jsonDecode(old['snapshot_json'] as String),
    );
    _check(oldEntry.id == e['entry_id'] && oldEntry.identityIsStable);
    final refresh = _wins(
      e['updated_at'],
      old['updated_at'],
      json,
      old['snapshot_json'],
    );
    final edit = _wins(
      e['metadata_at'],
      old['metadata_at'],
      [e['local_title'], e['local_summary']],
      [old['local_title'], old['local_summary']],
    );
    final fav = _wins(
      e['favorite_at'],
      old['favorite_at'],
      favorite,
      old['favorite'],
    );
    final feed =
        e['feed'] != null &&
            (old['feed_uri'] == null ||
                _wins(
                  e['updated_at'],
                  old['updated_at'],
                  e['feed'],
                  old['feed_uri'],
                ))
        ? e['feed']
        : old['feed_uri'];
    final earlier = DateTime.parse(
      e['created_at'],
    ).isBefore(DateTime.parse(old['created_at']));
    if (!refresh && !edit && !fav && !earlier && feed == old['feed_uri'])
      return;
    _db.execute(
      '''UPDATE catalog_entries SET snapshot_json=?,updated_at=?,favorite=?,
      local_title=?,local_summary=?,created_at=?,snapshot_revision=snapshot_revision+1 WHERE connection_id=? AND entry_id=?''',
      [
        refresh ? json : old['snapshot_json'],
        refresh ? e['updated_at'] : old['updated_at'],
        fav ? favorite : old['favorite'],
        edit ? e['local_title'] : old['local_title'],
        edit ? e['local_summary'] : old['local_summary'],
        earlier ? e['created_at'] : old['created_at'],
        ...keys,
      ],
    );
    _db.execute(
      '''UPDATE catalog_entry_sync SET favorite_at=?,metadata_at=?,feed_uri=?
      WHERE connection_id=? AND entry_id=?''',
      [
        fav ? e['favorite_at'] : old['favorite_at'],
        edit ? e['metadata_at'] : old['metadata_at'],
        feed,
        ...keys,
      ],
    );
  }

  void _mergeResource(_Object r) {
    final id = r['document_id'] as String;
    final cid = r['connection_id'] as String;
    final eid = r['entry_id'] as String;
    final time = r['created_at'];
    final pages = r['pages'] as List;
    final remote = r['format'] == 'remotePages';
    final old = resourceForDocument(DocumentId(id));
    if (old != null) {
      _check(
        old.connectionId == cid &&
            old.entryId == eid &&
            old.resourceKey == r['resource_key'] &&
            old.contentVersion == r['content_version'] &&
            old.format.name == r['format'],
      );
      // A peer may still have the unprepared placeholder for a file.
      if (old.pageCount > 0 && pages.isNotEmpty) {
        _check(
          old.pageCount == pages.length &&
              old.fingerprint == r['fingerprint'] &&
              jsonEncode(_pages(id, remote)) == jsonEncode(pages),
        );
      }
    } else {
      _check(
        _db
            .select(
              '''SELECT 1 FROM documents WHERE id=? UNION ALL
        SELECT 1 FROM catalog_resources WHERE connection_id=? AND entry_id=? AND resource_key=? AND content_version=?
        UNION ALL SELECT 1 FROM document_replicas WHERE id=? OR (source_id=? AND location=?)''',
              [
                id,
                cid,
                eid,
                r['resource_key'],
                r['content_version'],
                'opds-replica-$id',
                'opds-source-$cid',
                id,
              ],
            )
            .isEmpty,
      );
      final title = savedEntry(cid, eid)!.title;
      _db.execute(
        '''INSERT INTO documents(id,format,title,page_count,fingerprint,created_at,updated_at)
        VALUES(?,?,?,?,?,?,?)''',
        [id, r['format'], title, pages.length, r['fingerprint'], time, time],
      );
      _db.execute(
        '''INSERT INTO catalog_resources(document_id,connection_id,entry_id,resource_key,content_version,created_at)
        VALUES(?,?,?,?,?,?)''',
        [id, cid, eid, r['resource_key'], r['content_version'], time],
      );
      if (!remote) {
        _db.execute(
          '''INSERT INTO document_replicas(id,document_id,source_id,location,kind,availability,updated_at)
          VALUES(?,?,?,?,'remote','available',?)''',
          ['opds-replica-$id', id, 'opds-source-$cid', id, time],
        );
      }
    }
    if ((old == null || old.pageCount == 0) && pages.isNotEmpty) {
      if (old != null) {
        _db.execute(
          'UPDATE documents SET page_count=?,fingerprint=? WHERE id=?',
          [pages.length, r['fingerprint'], id],
        );
      }
      final insert = _db.prepare(
        '''INSERT INTO document_pages(document_id,page_id,page_index,source_name,fingerprint,locator_json)
          VALUES(?,?,?,?,?,?)''',
      );
      try {
        for (final (i, p) in pages.indexed) {
          final loc = remote
              ? SourcePageLocator.remote(
                  resourceId: '$cid\u0000$eid\u0000${r['resource_key']}',
                  contentVersion: r['content_version'],
                  pageIndex: i,
                  renditionMaxWidth: p[1],
                )
              : SourcePageLocator(
                  entryName: p[3],
                  entryOccurrence: p[4],
                  archiveOrder: p[5],
                  uncompressedSize: p[6],
                  crc32: p[7],
                );
          insert.execute([
            id,
            p[0],
            i,
            remote ? 'page-${i + 1}' : p[1],
            remote ? null : p[2],
            jsonEncode(loc.toJson()),
          ]);
        }
      } finally {
        insert.dispose();
      }
    }
    if (r['progress'] case final List p) {
      final previous = progressForDocument(DocumentId(id));
      if (previous == null || _newerProgress(p, previous)) {
        _db.execute(
          '''INSERT INTO reading_progress(document_id,page_index,page_id,completed,updated_at)
          VALUES(?,?,?,?,?) ON CONFLICT(document_id) DO UPDATE SET page_index=excluded.page_index,
          page_id=excluded.page_id,completed=excluded.completed,updated_at=excluded.updated_at''',
          [id, p[0], p[1], p[2] ? 1 : 0, p[3]],
        );
      }
    }
    for (final pair in r['previous'] as List) {
      _db.execute(
        'INSERT OR IGNORE INTO catalog_previous_memberships VALUES (?,?,?)',
        [id, pair[0], pair[1]],
      );
    }
    if (r['membership'] case final List m)
      _mergeMembership(id, time, m, r['read']);
  }

  void _mergeMembership(String id, String created, List incoming, List? read) {
    final current = _membership(id, created);
    final old = current.membership;
    final b = incoming[1] as _Object?;
    final changed =
        old == null ||
        _wins(
          incoming[0],
          old[0],
          b == null ? 1 : b['publication_id'],
          old[1] == null ? 1 : old[1]['publication_id'],
        );
    if (!changed &&
        b != null &&
        b['publication_id'] != old[1]?['publication_id']) {
      // A concurrent edit may already reference the losing publication.
      _db.execute(
        'INSERT OR IGNORE INTO catalog_previous_memberships VALUES (?,?,?)',
        [id, b['series_id'], b['publication_id']],
      );
    }
    if (changed) {
      if (old?[1] != null &&
          old![1]['publication_id'] != b?['publication_id']) {
        retainMemberships(DocumentId(id));
      }
      _db.execute('DELETE FROM publication_documents WHERE document_id=?', [
        id,
      ]);
      if (b == null) {
        _db.execute(
          'INSERT OR IGNORE INTO library_deleted_documents(document_id) VALUES(?)',
          [id],
        );
        _db.execute('DELETE FROM document_read_overrides WHERE document_id=?', [
          id,
        ]);
      } else {
        _db.execute(
          'DELETE FROM library_deleted_documents WHERE document_id=?',
          [id],
        );
        final sid = b['series_id'], pid = b['publication_id'];
        // Never rewrite an existing work's metadata due to an OPDS link.
        _db.execute(
          '''INSERT OR IGNORE INTO series(id,title,created_at,updated_at) VALUES(?,?,?,?)''',
          [sid, b['series_title'], created, created],
        );
        if (_db.updatedRows > 0)
          _db.execute(
            "INSERT OR IGNORE INTO catalog_local_objects VALUES ('series',?)",
            [sid],
          );
        _db.execute(
          '''INSERT OR IGNORE INTO publications(id,series_id,title,type,number,sort_order)
          VALUES(?,?,?,?,?,?)''',
          [pid, sid, b['title'], b['type'], b['number'], b['sort_order']],
        );
        if (_db.updatedRows > 0)
          _db.execute(
            "INSERT OR IGNORE INTO catalog_local_objects VALUES ('publication',?)",
            [pid],
          );
        _check(
          _db.select('SELECT series_id FROM publications WHERE id=?', [
                pid,
              ]).single[0] ==
              sid,
        );
        _db.execute(
          'INSERT INTO publication_documents(publication_id,document_id) VALUES(?,?)',
          [pid, id],
        );
      }
      _db.execute(
        '''INSERT INTO catalog_membership_sync(document_id,changed_at) VALUES(?,?)
        ON CONFLICT(document_id) DO UPDATE SET changed_at=excluded.changed_at,
        read_at=CASE WHEN ? THEN NULL ELSE read_at END''',
        [id, incoming[0], b == null ? 1 : 0],
      );
    }
    final was = current.read;
    if (read != null &&
        (changed ||
            old[1]?['publication_id'] == b?['publication_id'] &&
                old[0] == incoming[0]) &&
        (was == null || _wins(read[0], was[0], read[1], was[1]))) {
      _db.execute(
        '''INSERT INTO document_read_overrides(document_id,is_read) VALUES(?,?)
        ON CONFLICT(document_id) DO UPDATE SET is_read=excluded.is_read''',
        [id, read[1] ? 1 : 0],
      );
      _db.execute(
        '''INSERT INTO catalog_membership_sync(document_id,changed_at,read_at) VALUES(?,?,?)
        ON CONFLICT(document_id) DO UPDATE SET read_at=excluded.read_at''',
        [id, changed ? incoming[0] : old[0], read[0]],
      );
    }
  }
}

bool _newerProgress(List p, DocumentProgress old) {
  final t = DateTime.parse(p[3]).compareTo(old.updatedAt);
  if (t != 0) return t > 0;
  if (p[2] != old.completed) return p[2];
  return p[0] > old.pageIndex;
}

bool _wins(String incoming, String current, Object? next, Object? prior) {
  final order = DateTime.parse(incoming).compareTo(DateTime.parse(current));
  return order > 0 ||
      order == 0 && jsonEncode(next).compareTo(jsonEncode(prior)) > 0;
}
