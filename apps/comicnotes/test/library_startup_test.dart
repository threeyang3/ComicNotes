import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/app/app_bootstrap.dart';
import 'package:comicnotes/app/library_startup.dart';
import 'package:comicnotes/app/startup_progress.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_backup_v7.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-upgrade-');
    addTearDown(() => root.delete(recursive: true));
  });
  String path(String name) => '${root.path}/$name';

  test(
    'fresh install establishes a library and reopening preserves it',
    () async {
      var database = await openLibraryDatabase(root);
      expect(database.userVersion, comicNotesSchemaVersion);
      database.execute(
        'CREATE TABLE upgrade_probe (id TEXT PRIMARY KEY, body TEXT)',
      );
      database.execute(
        "INSERT INTO upgrade_probe VALUES ('stable-id', '用户内容')",
      );
      database.dispose();
      database = await openLibraryDatabase(root);
      try {
        expect(
          database.select('SELECT body FROM upgrade_probe').single['body'],
          '用户内容',
        );
        expect(File(path('.manjian-library-established')).existsSync(), isTrue);
        expect(Directory(path('upgrade-recovery')).existsSync(), isFalse);
      } finally {
        database.dispose();
      }
    },
  );

  for (final evidence in [
    'documents',
    'note-attachments',
    'nutstore-sync.json',
    'comicnotes.sqlite-wal',
    '.manjian-library-established',
    'unknown-future-data',
  ]) {
    test(
      'missing database preserves $evidence instead of creating an empty library',
      () async {
        final original = File(path(evidence))..writeAsStringSync('keep me');
        await expectLater(
          openLibraryDatabase(root),
          throwsA(isA<LibraryStartupException>()),
        );
        expect(File(path('comicnotes.sqlite')).existsSync(), isFalse);
        expect(original.readAsStringSync(), 'keep me');
      },
    );
  }

  test(
    'a missing database with an empty durable directory is not a new install',
    () async {
      Directory(path('documents')).createSync();
      await expectLater(
        openLibraryDatabase(root),
        throwsA(isA<LibraryStartupException>()),
      );
      expect(File(path('comicnotes.sqlite')).existsSync(), isFalse);
    },
  );

  for (final name in [
    'covers',
    'remote-pdf-cache',
    'remote-range-cache',
    'series-link-icons',
  ]) {
    test(
      'rebuildable $name alone does not block a first installation',
      () async {
        final cache = Directory(path(name))..createSync();
        final cachedFile = File('${cache.path}/cached-data')
          ..writeAsStringSync('replaceable bytes');
        final database = await openLibraryDatabase(root);
        try {
          expect(database.userVersion, comicNotesSchemaVersion);
          expect(cachedFile.readAsStringSync(), 'replaceable bytes');
        } finally {
          database.dispose();
        }
      },
    );
  }

  test('newer schema is rejected without modifying the database', () async {
    final file = File(path('comicnotes.sqlite'));
    final database = sqlite3.open(file.path);
    database.execute('CREATE TABLE future_records(id TEXT)');
    database.execute("INSERT INTO future_records VALUES ('preserved')");
    database.userVersion = comicNotesSchemaVersion + 1;
    database.dispose();
    final before = file.readAsBytesSync();
    await expectLater(
      openLibraryDatabase(root),
      throwsA(
        isA<LibraryStartupException>().having(
          (error) => error.message,
          'message',
          contains('更新版本'),
        ),
      ),
    );
    expect(file.readAsBytesSync(), before);
    expect(Directory(path('upgrade-recovery')).existsSync(), isFalse);
  });

  for (final bytes in [
    <int>[],
    [1, 2, 3, 4],
  ]) {
    test(
      'empty or corrupt existing database is never reset (${bytes.length})',
      () async {
        final file = File(path('comicnotes.sqlite'))..writeAsBytesSync(bytes);
        await expectLater(
          openLibraryDatabase(root),
          throwsA(isA<LibraryStartupException>()),
        );
        expect(file.readAsBytesSync(), bytes);
      },
    );
  }

  test('database symlink does not open or change an external file', () async {
    final external = File(path('external.sqlite'))
      ..writeAsStringSync('unchanged');
    Link(path('comicnotes.sqlite')).createSync(external.path);
    await expectLater(
      openLibraryDatabase(root),
      throwsA(isA<LibraryStartupException>()),
    );
    expect(external.readAsStringSync(), 'unchanged');
  });

  test(
    'pre-migration snapshot includes committed WAL data and remains standalone',
    () async {
      // A released schema exercises the real migration and lets the new
      // catalogue observers depend on the same tables as a user's library.
      final writer = sqlite3.open(path('comicnotes.sqlite'));
      addTearDown(writer.dispose);
      writer.execute('PRAGMA page_size=8192');
      writer.execute(legacyLibraryV7Sql);
      writer.execute('CREATE TABLE payload(data BLOB)');
      writer.execute('INSERT INTO payload VALUES (zeroblob(17 * 1024 * 1024))');
      writer.execute('PRAGMA journal_mode=WAL');
      writer.execute('PRAGMA wal_autocheckpoint=0');
      writer.execute("UPDATE series SET title='保留标题' WHERE id='legacy-series'");
      final events = <StartupProgress>[];
      final database = await openLibraryDatabase(
        root,
        onProgress: (event) {
          // Like widget state, this live connection cannot cross isolates.
          if (event.stage == StartupStage.copyingSnapshot) {
            expect(writer.userVersion, 7);
          }
          events.add(event);
        },
      );
      try {
        expect(database.userVersion, comicNotesSchemaVersion);
        expect(database.select('PRAGMA foreign_keys').single.values.single, 1);
        expect(events.map((e) => e.stage).toSet().toList(), [
          StartupStage.inspectingDatabase,
          StartupStage.checkingSource,
          StartupStage.copyingSnapshot,
          StartupStage.checkingSnapshot,
          StartupStage.hashingSnapshot,
          StartupStage.migrating,
          StartupStage.checkingUpgrade,
          StartupStage.openingLibrary,
        ]);
        expect(
          database.select('SELECT title FROM series').single['title'],
          '保留标题',
        );
        final checkpoints = Directory(
          path('upgrade-recovery'),
        ).listSync().whereType<Directory>();
        final checkpoint = checkpoints.single;
        final saved = sqlite3.open(
          '${checkpoint.path}/comicnotes.sqlite',
          mode: OpenMode.readOnly,
        );
        try {
          expect(saved.userVersion, 7);
          expect(
            saved.select('SELECT title FROM series').single['title'],
            '保留标题',
          );
          expect(
            saved.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
        } finally {
          saved.dispose();
        }
        final snapshot = File('${checkpoint.path}/comicnotes.sqlite');
        final length = await snapshot.length();
        final metadata = jsonDecode(
          await File('${checkpoint.path}/recovery.json').readAsString(),
        );
        expect(
          metadata['databaseSha256'],
          (await sha256.bind(snapshot.openRead()).first).toString(),
        );
        for (final stage in [
          StartupStage.copyingSnapshot,
          StartupStage.hashingSnapshot,
        ]) {
          final updates = events.where((e) => e.stage == stage).toList();
          expect(updates.length, greaterThan(2));
          expect(updates.first.fraction, 0);
          expect(updates.last.fraction, 1);
          var last = -1;
          for (final update in updates) {
            expect(update.totalBytes, length);
            expect(update.completedBytes, inInclusiveRange(last + 1, length));
            last = update.completedBytes;
          }
          expect(last, length);
        }
        expect(
          File('${checkpoint.path}/comicnotes.sqlite-wal').existsSync(),
          isFalse,
        );
      } finally {
        database.dispose();
      }
      events.clear();
      final reopened = await openLibraryDatabase(root, onProgress: events.add);
      reopened.dispose();
      expect(events.map((e) => e.stage), [
        StartupStage.inspectingDatabase,
        StartupStage.openingLibrary,
      ]);
      expect(Directory(path('upgrade-recovery')).listSync(), hasLength(1));
    },
  );

  test(
    'a concurrent WAL commit stops the upgrade and is preserved on retry',
    () async {
      final writer = sqlite3.open(path('comicnotes.sqlite'));
      addTearDown(writer.dispose);
      writer.execute(legacyLibraryV7Sql);
      writer.execute('CREATE TABLE payload(data BLOB)');
      writer.execute('INSERT INTO payload VALUES (zeroblob(17 * 1024 * 1024))');
      writer.execute('PRAGMA journal_mode=WAL');
      writer.execute("UPDATE series SET title='提交前' WHERE id='legacy-series'");
      var wrote = false;
      final stages = <StartupStage>[];
      await expectLater(
        openLibraryDatabase(
          root,
          onProgress: (event) {
            stages.add(event.stage);
            if (!wrote && event.stage == StartupStage.copyingSnapshot) {
              writer.execute(
                "UPDATE series SET title='新提交' WHERE id='legacy-series'",
              );
              wrote = true;
            }
          },
        ),
        throwsA(isA<LibraryStartupException>()),
      );
      expect(wrote, isTrue, reason: stages.toString());
      expect(stages, isNot(contains(StartupStage.migrating)));
      expect(writer.userVersion, 7);
      expect(writer.select('SELECT title FROM series').single['title'], '新提交');
      final retry = await openLibraryDatabase(root);
      try {
        expect(retry.userVersion, comicNotesSchemaVersion);
        expect(retry.select('SELECT title FROM series').single['title'], '新提交');
      } finally {
        retry.dispose();
      }
    },
  );

  test(
    'upgrades a cleanly closed WAL library with its original journal files',
    () async {
      final writer = sqlite3.open(path('comicnotes.sqlite'));
      try {
        writer.execute('PRAGMA journal_mode=WAL');
        writer.execute(legacyLibraryV7Sql);
      } finally {
        writer.dispose();
      }
      final database = await openLibraryDatabase(root);
      try {
        expect(database.userVersion, comicNotesSchemaVersion);
        expect(
          database.select('SELECT id FROM series').single['id'],
          'legacy-series',
        );
      } finally {
        database.dispose();
      }
    },
  );

  test('checkpoint creation failure prevents any schema change', () async {
    final old = _v29(path('comicnotes.sqlite'));
    old.dispose();
    File(path('upgrade-recovery')).writeAsStringSync('do not overwrite');
    await expectLater(
      openLibraryDatabase(root),
      throwsA(isA<LibraryStartupException>()),
    );
    final database = sqlite3.open(
      path('comicnotes.sqlite'),
      mode: OpenMode.readOnly,
    );
    try {
      expect(database.userVersion, 29);
      expect(
        database.select(
          "SELECT name FROM sqlite_master WHERE name='series_remarks'",
        ),
        isEmpty,
      );
    } finally {
      database.dispose();
    }
  });

  test(
    'migration failure retains original rows and the verified checkpoint',
    () async {
      final old = _v29(path('comicnotes.sqlite'));
      old.execute("INSERT INTO series VALUES ('stable', 'keep')");
      // The minimal fixture deliberately lacks series_metadata. The v27
      // migration adds a column, then fails; the transaction must roll it back.
      old.userVersion = 27;
      old.dispose();
      await expectLater(
        openLibraryDatabase(root),
        throwsA(isA<LibraryStartupException>()),
      );
      final database = sqlite3.open(
        path('comicnotes.sqlite'),
        mode: OpenMode.readOnly,
      );
      try {
        expect(database.userVersion, 27);
        expect(
          database.select('SELECT title FROM series').single['title'],
          'keep',
        );
        expect(
          database
              .select('PRAGMA table_info(series)')
              .map((row) => row['name']),
          isNot(contains('publication_status')),
        );
        expect(
          database.select(
            "SELECT name FROM sqlite_master WHERE name='series_remarks'",
          ),
          isEmpty,
        );
        expect(
          Directory(path('upgrade-recovery')).listSync().whereType<Directory>(),
          hasLength(1),
        );
      } finally {
        database.dispose();
      }
    },
  );

  testWidgets('bootstrap shows a safe upgrade message without resetting data', (
    tester,
  ) async {
    await tester.pumpWidget(
      AppBootstrap(
        errorMessage: () => 'generic fallback',
        initialize: (_) async =>
            throw const LibraryStartupException('请安装更新版本，原资料保留。'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('请安装更新版本，原资料保留。'), findsOneWidget);
    expect(find.text('generic fallback'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Database _v29(String path) {
  final database = sqlite3.open(path);
  database.execute('''
    CREATE TABLE series (id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL);
    CREATE TABLE publications (id TEXT PRIMARY KEY NOT NULL);
    CREATE TABLE documents (
      id TEXT PRIMARY KEY NOT NULL,
      format TEXT NOT NULL,
      fingerprint TEXT,
      page_count INTEGER NOT NULL
    );
    CREATE TABLE publication_documents (
      publication_id TEXT NOT NULL REFERENCES publications(id) ON DELETE CASCADE,
      document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
      sort_order INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY(publication_id, document_id)
    );
    CREATE TABLE offline_operations (id TEXT PRIMARY KEY NOT NULL);
    PRAGMA user_version=29;
  ''');
  return database;
}
