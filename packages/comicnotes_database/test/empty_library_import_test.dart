import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final _date = DateTime.utc(2026, 2, 3, 4, 5, 6, 7, 8);

LibraryEntry _book(
  int i, {
  DateTime? created,
  String? fingerprint,
  String? publication,
  List<String> origins = const [],
  BaiduUploadedReplica? upload,
}) {
  final work = i ~/ 4;
  final seriesId = SeriesId('s$work');
  final documentId = DocumentId('d$i');
  final cover = Uri.file('/device-only/$i.png');
  return LibraryEntry(
    series: Series(
      id: seriesId,
      title: '星海 $work',
      sortTitle: 'sort $work',
      originalTitle: 'Atlas',
      author: '作者',
      description: '内容',
      publicationStatus: PublicationStatus.completed,
      createdAt: created ?? (i.isEven ? _date : _date.toLocal()),
      updatedAt: _date,
      coverUri: cover,
    ),
    publication: Publication(
      id: PublicationId(publication ?? 'p$i'),
      seriesId: seriesId,
      title: '第 $i 卷',
      type: i.isEven ? PublicationType.volume : PublicationType.special,
      number: i,
      sortOrder: -i,
      releaseDate: i.isEven ? null : _date,
      coverUri: cover,
    ),
    document: Document(
      id: documentId,
      format: DocumentFormat.cbz,
      title: i.isEven ? null : '文件 $i',
      originalFilename: 'file-$i.cbz',
      pageCount: i % 12 == 0 ? 0 : 10,
      fingerprint: fingerprint ?? (i % 3 == 0 ? 'weak' : _hash(i)),
      createdAt: _date,
      updatedAt: _date,
    ),
    replica: DocumentReplica(
      id: DocumentReplicaId('r$i'),
      documentId: documentId,
      sourceId: const SourceId('local'),
      location: 'local-$i.cbz',
    ),
    edition: i.isEven ? '  版本 $i  ' : null,
    editionIsManual: i % 3 == 0,
    originLocations: origins,
    baiduUpload: upload,
  );
}

String _hash(int i) => i.toRadixString(16).padLeft(64, '0');

(Database, SqliteLibraryCatalog) _catalog() {
  final db = sqlite3.openInMemory();
  final catalog = SqliteLibraryCatalog(db);
  addTearDown(catalog.close);
  return (db, catalog);
}

const _tables = [
  'series',
  'publications',
  'documents',
  'publication_documents',
  'library_synced_documents',
  'library_synced_aliases',
  'library_import_locations',
  'library_baidu_uploads',
  'document_replicas',
  'document_editions',
  'series_browse_revisions',
];

void _expectSameRows(Database db, Database reference) {
  for (final table in _tables) {
    final sql = 'SELECT rowid,* FROM $table ORDER BY rowid';
    expect(db.select(sql).rows, reference.select(sql).rows, reason: table);
  }
}

void main() {
  test(
    'mixed metadata matches the streaming merge, including browse revisions',
    () {
      final (db, catalog) = _catalog();
      final (reference, streaming) = _catalog();
      final entries = List.generate(401, _book);
      final before = catalog.librarySyncRevision!;
      expect(catalog.mergeLibraryEntries(entries), entries.length);
      // The last statement inserted a batch of editions in one SQLite call.
      expect(db.updatedRows, greaterThan(1));
      expect(catalog.librarySyncRevision!.changesSince(before), isNull);
      expect(
        streaming.mergeLibraryEntries(entries.where((_) => true)),
        entries.length,
      );
      _expectSameRows(db, reference);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      expect(db.select('SELECT * FROM document_replicas'), isEmpty);
      expect(catalog.mergeLibraryEntries(entries), 0);
    },
  );

  for (final conflict in {
    'strong fingerprint': _book(191, fingerprint: _hash(1)),
    'document ID': _book(1, publication: 'new', fingerprint: _hash(191)),
    'publication ID': _book(191, publication: 'p1'),
    'series creation time': _book(
      191,
      created: _date.add(const Duration(days: 1)),
    ),
    'legacy origin': _book(191, origins: ['volume.cbz']),
    'upload link': _book(
      191,
      upload: BaiduUploadedReplica(accountKey: 'a' * 64, fsid: '42'),
    ),
  }.entries) {
    test('a late ${conflict.key} conflict falls back for the entire batch', () {
      final (db, catalog) = _catalog();
      final (reference, streaming) = _catalog();
      final entries = [...List.generate(191, _book), conflict.value];
      expect(
        catalog.mergeLibraryEntries(entries),
        streaming.mergeLibraryEntries(entries.where((_) => true)),
      );
      _expectSameRows(db, reference);
    });
  }

  test(
    'remote references still alias compatible versions within one exchange',
    () {
      final (_, catalog) = _catalog();
      final entries = List.generate(192, _book);
      final references = {
        for (final id in ['d3', 'd189'])
          DocumentId(id): [
            LibraryRemoteReference(
              documentId: id,
              provider: 'baidu',
              accountId: 'account',
              fileId: '42',
              size: 100,
              revision: 'v1',
            ),
          ],
      };
      expect(
        catalog.mergeLibraryEntries(entries, portableReferences: references),
        entries.length,
      );
      expect(catalog.organizationDocumentAliases()['d189'], 'd3');
    },
  );

  test(
    'deletions in an otherwise empty library and local metadata survive',
    () {
      final (db, catalog) = _catalog();
      db.execute("INSERT INTO library_deleted_documents VALUES ('d191')");
      final entries = List.generate(192, _book);
      expect(catalog.mergeLibraryEntries(entries), 191);
      expect(db.select("SELECT 1 FROM documents WHERE id='d191'"), isEmpty);
      db.execute("UPDATE series SET title='Mine' WHERE id='s2'");
      expect(catalog.mergeLibraryEntries(entries), 0);
      expect(
        db.select("SELECT title FROM series WHERE id='s2'").single['title'],
        'Mine',
      );
    },
  );

  test('statement failure and enclosing rollback both undo all batches', () {
    final (db, catalog) = _catalog();
    final entries = List.generate(192, _book);
    db.execute('''
      CREATE TEMP TRIGGER fail_tail BEFORE INSERT ON library_synced_documents
      WHEN NEW.document_id='d191' BEGIN SELECT RAISE(ABORT, 'fail'); END;
    ''');
    expect(
      () => catalog.mergeLibraryEntries(entries),
      throwsA(isA<SqliteException>()),
    );
    for (final table in _tables) {
      expect(db.select('SELECT 1 FROM $table'), isEmpty, reason: table);
    }
    db.execute('DROP TRIGGER fail_tail');
    expect(
      () => catalog.commitOrganizationChanges(() {
        expect(catalog.mergeLibraryEntries(entries), entries.length);
        throw StateError('cancel');
      }),
      throwsStateError,
    );
    for (final table in _tables) {
      expect(db.select('SELECT 1 FROM $table'), isEmpty, reason: table);
    }
    expect(catalog.mergeLibraryEntries(entries), entries.length);
  });
}
