part of 'sqlite_library_catalog.dart';

extension StagedLibraryFile on StagedLibrary {
  /// File-backed imports own a separate write connection. No SQL handle,
  /// listener or session object may cross the isolate boundary.
  Future<bool> applyToFile(
    SqliteLibraryCatalog target, {
    required String writer,
    required void Function() guard,
  }) async {
    guard();
    final db = target._database;
    final path = target.librarySyncFile;
    final version = target.librarySyncRevision;
    if (path == null ||
        version == null ||
        (_source != null && !_source.matches(target, writer)) ||
        !_matches(db) ||
        db.select('PRAGMA query_only').single[0] != 0) {
      return false;
    }

    if (!hasChanges) return true;

    // The owner can continue reading while the worker fills its transaction.
    // The revision covers writes and main.schema_version, but TEMP triggers
    // belong to a separate schema. Poll both versions instead of scanning
    // and encoding all trigger definitions for every batch. Always repeat
    // the full comparison immediately before COMMIT.
    final tempSchema = _tempSchema(db);
    bool current({required bool finalCheck}) =>
        !target._organizationChanges.isClosed &&
        version == target.librarySyncRevision &&
        tempSchema == _tempSchema(db) &&
        _currentWriter(db) == writer &&
        db.select('PRAGMA query_only').single[0] == 0 &&
        (!finalCheck || _matches(db));

    final check = ReceivePort();
    (Object, StackTrace)? rejected;
    check.listen((message) {
      final (response, finalCheck) = message as (SendPort, bool);
      try {
        guard();
        response.send(rejected == null && current(finalCheck: finalCheck));
      } catch (error, stack) {
        rejected = (error, stack);
        response.send(false);
      }
    });
    Future<bool?> attempt() =>
        _commitFile(this, path, writer, version.schema, check.sendPort);
    bool? applied;
    try {
      applied = await attempt();
      // A missed deadline releases the lock first. Retry once only when
      // the owner catches up with exactly the same library and session.
      // A waiting interactive write, a veto or a closed owner always wins.
      if (applied == null &&
          rejected == null &&
          !target._organizationChanges.isClosed) {
        guard();
        if (current(finalCheck: true)) applied = await attempt();
      }
    } finally {
      check.close();
    }
    if (rejected case final error?) {
      Error.throwWithStackTrace(error.$1, error.$2);
    }
    if (applied != true || target._organizationChanges.isClosed) return false;

    // External connections do not generate update hooks on the UI connection.
    // Signal only after COMMIT, including to views with a cached empty result.
    LibraryBrowseObserver.notifyExternalImport(db);
    target.organizationDidChange();
    if (_rows['reading_progress']?.isNotEmpty == true) {
      SqliteLibraryCatalog._notifyAfterCommit(
        () => target.onLocalProgressChanged?.call(),
      );
    }
    return true;
  }
}

int _tempSchema(Database db) =>
    db.select('PRAGMA temp.schema_version').single[0] as int;

Object? _currentWriter(Database db) => db
    .select('SELECT writer_id FROM main.personal_data_state WHERE singleton=1')
    .singleOrNull?[0];

// Keep the closure in this top-level function. Capturing the owner here
// would also transfer its native handle and application callbacks.
Future<bool?> _commitFile(
  StagedLibrary stage,
  String path,
  String writer,
  int schema,
  SendPort check,
) => Isolate.run(() async {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    // No schema migration, file creation or changes to the journal mode.
    // Keep dirty pages in this connection until commit, so even a rollback
    // journal does not exclude UI readers during the bulk inserts.
    db.execute(
      'PRAGMA foreign_keys=ON; PRAGMA cache_spill=OFF; BEGIN IMMEDIATE',
    );
    if (db.select('PRAGMA user_version').single[0] != comicNotesSchemaVersion ||
        db.select('PRAGMA schema_version').single[0] != schema ||
        _currentWriter(db) != writer ||
        !stage._matches(db)) {
      return false;
    }

    // Polling also bounds contention if an interactive write is blocked by
    // BEGIN IMMEDIATE. Abort and release the lock instead of waiting for the
    // owner's longer SQLite busy timeout.
    final clock = Stopwatch()..start();
    for (final insert in stage._groups) {
      insert(db);
      if (clock.elapsedMilliseconds >= 32) {
        if (!await _confirmImport(check)) return false;
        clock.reset();
      }
    }
    if (!await _confirmImport(check, finalCheck: true)) return false;
    db.execute('COMMIT');
    return true;
  } on TimeoutException {
    return null;
  } on SqliteException catch (error) {
    // SQLITE_BUSY / SQLITE_LOCKED: retry from a fresh snapshot.
    if (error.resultCode == 5 || error.resultCode == 6) return false;
    rethrow;
  } finally {
    try {
      if (!db.autocommit) db.execute('ROLLBACK');
    } finally {
      db.dispose();
    }
  }
}, debugName: 'Commit account library');

Future<bool> _confirmImport(SendPort check, {bool finalCheck = false}) async {
  final response = ReceivePort();
  try {
    check.send((response.sendPort, finalCheck));
    // A busy or closed owner cannot grant permission. Avoid waiting on a
    // UI write that is itself awaiting the worker's SQLite lock.
    final allowed = await response.first.timeout(
      const Duration(milliseconds: 100),
    );
    return allowed == true;
  } finally {
    response.close();
  }
}
