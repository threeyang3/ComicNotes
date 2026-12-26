import 'dart:io';
import 'dart:isolate';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _writer = '00000000-0000-4000-8000-000000000001';
final _date = DateTime.utc(2026, 1, 2);

LibraryEntry _book(int i, {String? fingerprint}) {
  final id = SeriesId('s$i');
  return LibraryEntry(
    series: Series(id: id, title: 'Series $i', createdAt: _date),
    publication: Publication(
      id: PublicationId('p$i'),
      seriesId: id,
      title: 'Vol $i',
    ),
    document: Document(
      id: DocumentId('d$i'),
      format: DocumentFormat.cbz,
      pageCount: 1,
      fingerprint: fingerprint,
      createdAt: _date,
      updatedAt: _date,
    ),
  );
}

Future<StagedLibrary> _rename(LibraryMergeSource source) => Isolate.run(
  () => source.prepare((copy) {
    copy.savePublicationTitle(const PublicationId('p1'), 'Draft');
    copy.savePublicationTitle(const PublicationId('p1'), 'Final');
  })!.changes,
);

void main() {
  late Database db;
  late SqliteLibraryCatalog target;

  setUp(() {
    final root = Directory.systemTemp.createTempSync('manjian-merge-');
    addTearDown(() => root.deleteSync(recursive: true));
    db = sqlite3.open('${root.path}/书库 #1.sqlite');
    target = SqliteLibraryCatalog(db);
    addTearDown(target.close);
    db.execute("INSERT INTO personal_data_state VALUES (1,'$_writer')");
    target.mergeLibraryEntries(List.generate(256, _book));
  });

  LibraryMergeSource source() =>
      LibraryMergeSource.forCatalog(target, _writer)!;
  Future<bool> apply(StagedLibrary changes) =>
      changes.applyToFile(target, writer: _writer, guard: () {});

  for (final mode in ['DELETE', 'WAL']) {
    test('$mode writes one final row and skips a no-op merge', () async {
      db.execute('PRAGMA journal_mode=$mode');
      int revisions() =>
          db
                  .select('SELECT sum(revision) FROM series_browse_revisions')
                  .single[0]
              as int;
      final initial = revisions();
      var events = 0;
      target.onLocalLibraryChanged = () => events++;
      final changes = await _rename(source());
      expect(changes.hasChanges, isTrue);
      expect(revisions(), initial);
      expect(await apply(changes), isTrue);
      expect(revisions(), initial + 1);
      expect(
        db.select("SELECT title FROM publications WHERE id='p1'").single[0],
        'Final',
      );
      expect(await apply(changes), isFalse);

      final revision = target.librarySyncRevision;
      final repeat = source().prepare(
        (copy) => copy.mergeLibraryEntries(List.generate(256, _book)),
      )!;
      expect(repeat.result, 0);
      expect(repeat.changes.hasChanges, isFalse);
      expect(await apply(repeat.changes), isTrue);
      expect(target.librarySyncRevision, revision);
      expect(events, 1);
    });
  }

  test(
    'an upsert preserves device-only columns, page maps and replicas',
    () async {
      db.execute('''
      UPDATE documents SET original_filename='private.cbz', preparation_error='local',
          expected_remote_size=500, expected_remote_revision='v1' WHERE id='d0';
      UPDATE publications SET full_title='long title', custom_display_title=1 WHERE id='p0';
      INSERT INTO document_pages(document_id,page_id,page_index,source_name,locator_json)
        VALUES ('d0','page',0,'page.jpg','{}');
      INSERT INTO document_replicas(id,document_id,source_id,location,kind,availability,updated_at)
        VALUES ('r0','d0','local','file:///device.cbz','local','available','2026');
    ''');
      final pages = db.select('SELECT rowid,* FROM document_pages').rows;
      final replicas = db.select('SELECT rowid,* FROM document_replicas').rows;
      final merged = source().prepare((copy) {
        expect(copy.syncPageCount(const DocumentId('d0')), 0);
        copy.savePublicationCover(
          const PublicationId('p0'),
          Uri.parse('file:///cover.png'),
        );
        return copy.mergeLibraryEntries([_book(0, fingerprint: 'a' * 64)]);
      })!;
      expect(merged.result, 1);
      expect(await apply(merged.changes), isTrue);
      expect(
        db
            .select('''
      SELECT fingerprint,original_filename,preparation_error,expected_remote_size,
             expected_remote_revision FROM documents WHERE id='d0'
    ''')
            .rows
            .single,
        ['a' * 64, 'private.cbz', 'local', 500, 'v1'],
      );
      expect(
        db
            .select(
              "SELECT full_title,custom_display_title,cover_uri FROM publications WHERE id='p0'",
            )
            .rows
            .single,
        ['long title', 1, 'file:///cover.png'],
      );
      expect(db.select('SELECT rowid,* FROM document_pages').rows, pages);
      expect(db.select('SELECT rowid,* FROM document_replicas').rows, replicas);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test('cascaded shelf deletions can reuse parent and child rowids', () async {
    const old = ShelfId('old'), next = ShelfId('new');
    target.saveShelf(
      Shelf(id: old, title: 'Old'),
      initialSeries: const SeriesId('s0'),
    );
    target.setDocumentOnShelf(old, const DocumentId('d1'), true);
    target.setShelfExclusion(old, const DocumentId('d0'), true);
    final merged = source().prepare((copy) {
      copy.deleteShelf(old);
      copy.saveShelf(
        Shelf(id: next, title: 'New'),
        initialSeries: const SeriesId('s2'),
      );
      copy.setDocumentOnShelf(next, const DocumentId('d3'), true);
    })!;
    expect(await apply(merged.changes), isTrue);
    expect(db.select('SELECT rowid,id FROM shelves').rows.single, [1, 'new']);
    expect(
      db
          .select('SELECT rowid,shelf_id,series_id FROM shelf_series')
          .rows
          .single,
      [1, 'new', 's2'],
    );
    expect(db.select('SELECT rowid,* FROM shelf_documents').rows.single, [
      1,
      'new',
      'd3',
    ]);
    expect(db.select('SELECT * FROM shelf_exclusions'), isEmpty);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'retiring a mirror clears only its chapter caches and remote links',
    () async {
      db.execute('''
      INSERT INTO document_chapter_cache(document_id,source_version,chapters)
        VALUES ('d0','v1','[]'),('d1','v1','[]');
      INSERT INTO document_shared_chapters
        VALUES ('d0','cbz','hash0',1,'2026','[]'),('d1','cbz','hash1',1,'2026','[]');
      INSERT INTO document_replicas(id,document_id,source_id,location,kind,availability,updated_at)
        VALUES ('r0','d0','local','file:///private.cbz','local','available','2026'),
               ('r1','d0','source','remote-0','remote','available','2026'),
               ('r2','d1','source','remote-1','remote','available','2026');
      INSERT INTO library_synced_aliases VALUES ('peer','d0');
      INSERT INTO document_read_overrides VALUES ('d0',1), ('d1',1);
    ''');
      final changes = source().prepare((copy) {
        copy.mergeLibraryDeletions(const [DocumentId('d0')]);
        copy.mergeLibraryEntries([_book(400)]);
      })!.changes;
      var checks = 0;
      await expectLater(
        changes.applyToFile(
          target,
          writer: _writer,
          guard: () {
            if (++checks > 1) throw StateError('session ended');
          },
        ),
        throwsStateError,
      );
      expect(db.select('SELECT * FROM library_deleted_documents'), isEmpty);
      expect(db.select('SELECT * FROM document_chapter_cache'), hasLength(2));
      expect(db.select("SELECT id FROM documents WHERE id='d400'"), isEmpty);
      expect(await apply(changes), isTrue);
      for (final table in [
        'document_shared_chapters',
        'document_chapter_cache',
        'document_read_overrides',
      ]) {
        expect(db.select('SELECT document_id FROM $table').single[0], 'd1');
      }
      expect(db.select('SELECT id FROM document_replicas ORDER BY id').rows, [
        ['r0'],
        ['r2'],
      ]);
      expect(
        db
            .select(
              'SELECT document_id FROM library_deleted_documents ORDER BY document_id',
            )
            .rows,
        [
          ['d0'],
          ['peer'],
        ],
      );
      expect(
        db.select("SELECT * FROM publication_documents WHERE document_id='d0'"),
        isEmpty,
      );
      expect(
        db
            .select(
              "SELECT publication_id FROM publication_documents WHERE document_id='d400'",
            )
            .single[0],
        'p400',
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'catalog-only resources remain excluded from membership and deletion',
    () async {
      db.execute('''
        INSERT INTO catalog_connections
          (id,name,uri,account_scope,created_at,updated_at)
          VALUES ('c','Local','https://example.invalid','scope','2026','2026');
        INSERT INTO catalog_entries
          (connection_id,entry_id,snapshot_json,created_at,updated_at)
          VALUES ('c','e','{}','2026','2026');
        INSERT INTO catalog_resources VALUES ('d0','c','e','r','1','2026');
        INSERT INTO catalog_local_objects VALUES ('series','s0'),('publication','p0');
      ''');
      final plan = source().prepare((copy) {
        final membership = copy.accountMembership(const {}, const {});
        expect(membership.documents, isNot(contains('d0')));
        expect(membership.publications, isNot(contains('p0')));
        expect(membership.series, isNot(contains('s0')));
        expect(membership.series, contains('s1'));
        expect(copy.mergeLibraryDeletions(const [DocumentId('d0')]), 0);
        return copy.mergeLibraryEntries([_book(0, fingerprint: 'b' * 64)]);
      })!;
      expect(plan.result, 0);
      expect(plan.changes.hasChanges, isFalse);
      expect(await apply(plan.changes), isTrue);
      expect(
        db.select("SELECT fingerprint FROM documents WHERE id='d0'").single[0],
        isNull,
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'a concurrent external commit invalidates the source snapshot',
    () async {
      final changes = await _rename(source());
      final external = sqlite3.open(target.librarySyncFile!);
      try {
        external.execute(
          "UPDATE publications SET title='External' WHERE id='p1'",
        );
      } finally {
        external.dispose();
      }
      expect(await apply(changes), isFalse);
      expect(
        db.select("SELECT title FROM publications WHERE id='p1'").single[0],
        'External',
      );
    },
  );

  test(
    'a different connection or intervening edit invalidates the plan',
    () async {
      final changes = await _rename(source());
      final other = SqliteLibraryCatalog(sqlite3.open(target.librarySyncFile!));
      try {
        expect(
          await changes.applyToFile(other, writer: _writer, guard: () {}),
          isFalse,
        );
      } finally {
        other.close();
      }
      target.savePublicationTitle(const PublicationId('p1'), 'Local');
      expect(await apply(changes), isFalse);
      expect(
        db.select("SELECT title FROM publications WHERE id='p1'").single[0],
        'Local',
      );
    },
  );
}
