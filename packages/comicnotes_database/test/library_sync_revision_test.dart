import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _book = DocumentId('book');
const _series = SeriesId('series');

void _addBook(SqliteLibraryCatalog catalog) {
  catalog.add(
    LibraryEntry(
      series: Series(id: _series, title: 'Test'),
      publication: Publication(
        id: const PublicationId('volume'),
        seriesId: _series,
        title: 'Volume',
      ),
      document: Document(id: _book, format: DocumentFormat.cbz, pageCount: 10),
    ),
  );
}

DocumentProgress _progress(int page) => DocumentProgress(
  documentId: _book,
  pageIndex: page,
  updatedAt: DateTime.utc(2026, 1, 1, 0, page),
);

Annotation _note(String id) => Annotation(
  id: id,
  documentId: _book,
  publicationId: 'volume',
  pageId: 'p1',
  pageIndex: 1,
  body: 'chapter 1',
  tags: ['sky', 'sea'],
  kind: AnnotationKind.pageNote,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  const notes = LibrarySyncSection.notes,
      history = LibrarySyncSection.history,
      personal = LibrarySyncSection.personal,
      reading = LibrarySyncSection.reading;
  late Database db;
  late SqliteLibraryCatalog catalog;
  late SqliteAnnotationStore annotations;
  late SqlitePersonalDataStore journal;
  LibrarySyncRevision read() => catalog.librarySyncRevision!;
  setUp(() {
    db = sqlite3.openInMemory();
    journal = SqlitePersonalDataStore(db);
    catalog = SqliteLibraryCatalog(db, personalData: journal);
    annotations = SqliteAnnotationStore(db);
    _addBook(catalog);
  });
  tearDown(() async {
    await journal.dispose();
    catalog.close();
  });

  test(
    'installs only on demand and never leaks counters to another catalog',
    () {
      expect(catalog.librarySyncFile, isNull);
      expect(
        db.select(
          "SELECT name FROM sqlite_temp_schema WHERE name LIKE 'manjian_sync_%'",
        ),
        isEmpty,
      );
      final before = read();
      expect(read(), before);
      expect(read().changesSince(before), isEmpty);
      expect(read().changesSince(null), isNull);
      expect(
        db.select(
          "SELECT name FROM sqlite_master WHERE name LIKE 'manjian_sync_%'",
        ),
        isEmpty,
      );
      final another = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(another.close);
      expect(another.librarySyncRevision!.changesSince(before), isNull);
    },
  );

  test(
    'notes, tags, variants, scoped and deferred tombstones refresh only notes',
    () {
      final original = read();
      annotations.save(_note('a'));
      final edited = read();
      expect(edited.changesSince(original), {notes});
      annotations.saveSyncConflict(const AnnotationId('a'), '[]');
      final conflict = read();
      expect(conflict.changesSince(edited), {notes});
      db.execute('DELETE FROM annotation_tags');
      final tags = read();
      expect(tags.changesSince(conflict), {notes});
      annotations.delete('a');
      final deleted = read();
      expect(deleted.changesSince(tags), {notes});
      expect(
        annotations.accountDeletions(
          documents: {'book'},
          publications: {'volume'},
          series: {'series'},
        ),
        {const AnnotationId('a'): 'book'},
      );
      annotations.deferAccountDeletions([const AnnotationId('legacy')]);
      expect(read().changesSince(deleted), {notes});
      expect(read().changesSince(original), {notes});
    },
  );

  test(
    'progress and browse triggers coexist with active catalog observers',
    () async {
      var notifications = 0;
      final observer = catalog.observeBrowseChanges(() => notifications++);
      addTearDown(observer.dispose);
      final before = read();
      catalog.updateProgress(_progress(2));
      final first = read();
      expect(first.changesSince(before), {history});
      expect(first.ignored, greaterThan(before.ignored));
      catalog.updateProgress(_progress(3));
      await Future<void>.delayed(Duration.zero);
      expect(observer.entriesRevision, 2);
      expect(notifications, 1);
      expect(read().changesSince(first), {history});
      db.execute('DELETE FROM reading_progress');
      expect(read().changesSince(first), {history});
      db.execute("UPDATE publications SET title='new' WHERE id='volume'");
      expect(read().changesSince(first), isNull);
    },
  );

  test(
    'reading time, personal data, progress and EPUB accumulate independently',
    () {
      final vocabulary = SqliteVocabularyStore(db, personalData: journal);
      final original = read();
      vocabulary.add(
        term: 'word',
        documentId: 'book',
        pageId: 'p1',
        pageIndex: 1,
      );
      final word = read();
      expect(word.changesSince(original), {personal});
      db.execute("""
      INSERT INTO reading_time_sessions VALUES
      ('session','2026-01-01','book','volume','series','A','B','00','01',1000);
      INSERT INTO reading_time_pending_sync VALUES ('session','2026-01-01');
    """);
      final pending = read();
      expect(pending.changesSince(word), {personal});
      expect(journal.hasPendingReadingTime, isTrue);
      db.execute("DELETE FROM reading_time_pending_sync");
      expect(read().changesSince(pending), {personal});
      final flushed = read();
      db.execute("""
      INSERT INTO epub_reader_state VALUES (1,'{}');
      INSERT INTO epub_reader_position_changes VALUES ('book','fingerprint',1,'{}')
    """);
      expect(read().changesSince(flushed), {reading});
      annotations.save(_note('a'));
      catalog.updateProgress(_progress(3));
      expect(read().changesSince(original), {
        notes,
        personal,
        history,
        reading,
      });
      expect(read().changesSince(flushed), {notes, history, reading});
    },
  );

  test(
    'cache-only traffic, REPLACE and an untracked bulk delete are distinct',
    () {
      final start = read();
      db.execute("INSERT INTO metadata_cache VALUES ('x','{}','2026')");
      db.execute(
        "INSERT OR REPLACE INTO metadata_cache VALUES ('x','[]','2026')",
      );
      expect(read().changesSince(start), isEmpty);
      annotations.save(_note('a'));
      expect(read().changesSince(start), {notes});
      db.execute(
        "INSERT INTO shelves(id,title,created_at) VALUES ('s','t','2026')",
      );
      final changed = read();
      expect(changed.changesSince(start), isNull);
      db.execute("DELETE FROM shelves");
      expect(read().changesSince(changed), isNull);
    },
  );

  test(
    'a failed tracker setup neither starts a sync nor leaves a transaction',
    () {
      db.execute('PRAGMA query_only=ON');
      expect(catalog.librarySyncRevision, isNull);
      expect(db.autocommit, isTrue);
      db.execute('PRAGMA query_only=OFF');
      final start = read();
      annotations.save(_note('a'));
      expect(read().changesSince(start), {notes});
    },
  );

  test(
    'application triggers changing a different section cannot be hidden',
    () {
      db.execute('''
      CREATE TRIGGER after_history AFTER INSERT ON reading_progress
      BEGIN
        UPDATE documents SET title='edited' WHERE id=NEW.document_id;
      END
    ''');
      final start = read();
      catalog.updateProgress(_progress(2));
      expect(read().changesSince(start), isNull);
    },
  );

  test('an implicit REPLACE delete cannot conceal an unrelated write', () {
    db.execute('PRAGMA recursive_triggers=ON');
    db.execute("INSERT INTO metadata_cache VALUES ('x','{}','2026')");
    final start = read();
    db.execute(
      "INSERT OR REPLACE INTO metadata_cache VALUES ('x','[]','2026')",
    );
    db.execute("UPDATE documents SET title='new' WHERE id='book'");
    expect(read().changesSince(start), isNull);
  });

  test(
    'rollback gaps, nested savepoints and schema changes force full sync',
    () {
      final start = read();
      db.execute('BEGIN');
      expect(catalog.librarySyncRevision, isNull);
      catalog.updateProgress(_progress(2));
      db.execute('ROLLBACK');
      final rollback = read();
      expect(rollback.changesSince(start), isNull);
      db.execute('SAVEPOINT draft');
      annotations.save(_note('a'));
      db.execute('ROLLBACK TO draft; RELEASE draft');
      final nested = read();
      expect(nested.changesSince(rollback), isNull);
      catalog.updateProgress(_progress(4));
      expect(read().changesSince(nested), {history});
      db.execute('CREATE TABLE local_metadata(value TEXT)');
      expect(read().changesSince(nested), isNull);
    },
  );

  test(
    'a stale checkpoint never survives a second connection writing the WAL',
    () {
      final dir = Directory.systemTemp.createTempSync('sync-revision-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final shared = sqlite3.open('${dir.path}/library.sqlite');
      shared.execute('PRAGMA journal_mode=WAL');
      final local = SqliteLibraryCatalog(shared);
      addTearDown(local.close);
      _addBook(local);
      final other = sqlite3.open(local.librarySyncFile!);
      addTearDown(other.dispose);
      final before = local.librarySyncRevision!;
      local.updateProgress(_progress(1));
      expect(local.librarySyncRevision!.changesSince(before), {history});
      other.execute("DELETE FROM reading_progress");
      final after = local.librarySyncRevision!;
      expect(after.external, isNot(before.external));
      expect(after.changesSince(before), isNull);
      local.updateProgress(_progress(2));
      expect(local.librarySyncRevision!.changesSince(after), {history});
      expect(
        other.select(
          "SELECT name FROM sqlite_temp_schema WHERE name LIKE 'manjian_sync_%'",
        ),
        isEmpty,
      );
    },
  );
}
