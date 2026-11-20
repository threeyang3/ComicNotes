part of 'epub_reader_state.dart';

/// A full EPUB snapshot is needed for settings, bookmarks and remote merges.
/// Between those commits, only the latest change for each book is persisted.
final class _EpubReaderPersistence {
  _EpubReaderPersistence(this._database);

  final Database _database;
  Set<String> _baseDocuments = const {};

  void restore(EpubReaderStateStore owner) {
    _transaction(() {
      final row = _database
          .select('SELECT snapshot_json FROM epub_reader_state')
          .firstOrNull;
      if (row == null) {
        // Adopt the embedded snapshot once. The owning preferences file stays
        // valid until this initial SQLite transaction commits.
        replace(owner.toJson(), owner._documents);
        return;
      }
      final value = jsonDecode(row['snapshot_json'] as String);
      if (value is! Map<String, Object?> || value['version'] != 1) {
        throw const FormatException('Invalid stored EPUB snapshot');
      }
      owner.restore(value);
      _baseDocuments = owner._documents.keys.toSet();
      final documents = LinkedHashMap.of(owner._documents);
      final versions = <String, ReadingDataVersion?>{};
      final rows = _database.select('''
        SELECT * FROM epub_reader_position_changes ORDER BY change_order
        LIMIT ${2 * EpubReaderStateStore.maximumDocuments + 1}
      ''');
      if (rows.length > 2 * EpubReaderStateStore.maximumDocuments) {
        throw const FormatException('Too many stored EPUB position changes');
      }
      for (final change in rows) {
        final id = change['document_id'] as String;
        final fingerprint = change['fingerprint'] as String;
        if (!_validIdentifier(id) || !_validIdentifier(fingerprint)) {
          throw const FormatException('Invalid stored EPUB position identity');
        }
        final key = EpubReaderStateStore._key(id, fingerprint);
        final record = documents.remove(key);
        final identity = ReadingDataIdentity(
          'epub-location',
          id,
          fingerprint,
          'location',
        );
        final raw = change['revision_json'] as String?;
        if (raw == null) {
          if (record != null && record.bookmarks.isNotEmpty) {
            throw const FormatException(
              'Stored EPUB eviction contains bookmarks',
            );
          }
          versions[identity.key] = null;
          continue;
        }
        final version = ReadingDataVersion.fromJson(jsonDecode(raw));
        EpubReaderStateStore.validateSyncVersion(version);
        final location = EpubReaderLocation.tryFromJson(version.value);
        if (version.identity.key != identity.key || location == null) {
          throw const FormatException('Invalid stored EPUB position');
        }
        versions[identity.key] = version;
        documents[key] =
            (record ??
                    _EpubDocumentState(
                      documentId: id,
                      fingerprint: fingerprint,
                    ))
                .copyWith(location: location);
      }
      if (documents.length > EpubReaderStateStore.maximumDocuments) {
        throw const FormatException('Too many stored EPUB positions');
      }
      owner._sync = owner._sync.restoreLocations(versions);
      owner._documents = documents;
    });
  }

  void replace(
    Map<String, Object?> snapshot,
    Map<String, _EpubDocumentState> documents,
  ) {
    _transaction(() {
      _database.execute(
        '''
        INSERT INTO epub_reader_state(singleton,snapshot_json) VALUES(1,?)
        ON CONFLICT(singleton) DO UPDATE SET snapshot_json=excluded.snapshot_json
      ''',
        [jsonEncode(snapshot)],
      );
      _database.execute('DELETE FROM epub_reader_position_changes');
    });
    _baseDocuments = documents.keys.toSet();
  }

  void saveLocation(ReadingDataVersion version, _EpubDocumentState? evicted) {
    _transaction(() {
      if (evicted != null) {
        final key = EpubReaderStateStore._key(
          evicted.documentId,
          evicted.fingerprint,
        );
        if (_baseDocuments.contains(key)) {
          _writeChange(evicted.locationIdentity, null);
        } else {
          _database.execute(
            '''
            DELETE FROM epub_reader_position_changes WHERE document_id=? AND fingerprint=?
          ''',
            [evicted.documentId, evicted.fingerprint],
          );
        }
      }
      _writeChange(version.identity, jsonEncode(version.toJson()));
    });
  }

  void _writeChange(ReadingDataIdentity identity, String? revision) {
    _database.execute(
      '''
      INSERT INTO epub_reader_position_changes(document_id,fingerprint,change_order,revision_json)
      VALUES (?,?,(SELECT coalesce(max(change_order),0)+1 FROM epub_reader_position_changes),?)
      ON CONFLICT(document_id,fingerprint) DO UPDATE
      SET change_order=excluded.change_order,revision_json=excluded.revision_json
    ''',
      [identity.documentId, identity.fingerprint, revision],
    );
  }

  void _transaction(void Function() write) {
    const savepoint = 'epub_reader_persistence';
    _database.execute('SAVEPOINT $savepoint');
    try {
      write();
      _database.execute('RELEASE $savepoint');
    } catch (_) {
      _database.execute('ROLLBACK TO $savepoint');
      _database.execute('RELEASE $savepoint');
      rethrow;
    }
  }
}

/// Rotate only the new writer incarnation when restoring a verified backup.
/// Previously committed clocks in the snapshot and position rows stay intact.
void rotateStoredEpubReaderWriter(Database database) {
  if (database.select('''
    SELECT 1 FROM sqlite_master WHERE type='table' AND name='epub_reader_state'
  ''').isEmpty) {
    return;
  }
  final row = database
      .select('SELECT snapshot_json FROM epub_reader_state')
      .firstOrNull;
  if (row == null) return;
  final store = EpubReaderStateStore(database: database);
  if (store.syncError case final error?) throw FormatException(error);
  final snapshot =
      jsonDecode(row['snapshot_json'] as String) as Map<String, Object?>;
  final sync = Map<String, Object?>.from(snapshot['readingSync'] as Map)
    ..['deviceId'] = generateUuidV4();
  snapshot['readingSync'] = sync;
  database.execute(
    'UPDATE epub_reader_state SET snapshot_json=? WHERE singleton=1',
    [jsonEncode(snapshot)],
  );
}
