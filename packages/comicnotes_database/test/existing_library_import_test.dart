import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

LibraryEntry _book(
  int i, {
  int? pages,
  String? fingerprint,
  List<String> origins = const [],
  BaiduUploadedReplica? upload,
}) {
  const id = SeriesId('work');
  return LibraryEntry(
    series: Series(id: id, title: 'Work', createdAt: DateTime.utc(2026)),
    publication: Publication(
      id: PublicationId('p$i'),
      seriesId: id,
      title: 'Volume $i',
    ),
    document: Document(
      id: DocumentId('d$i'),
      format: DocumentFormat.cbz,
      pageCount: pages ?? (i.isEven ? 0 : 10),
      fingerprint: fingerprint,
    ),
    originLocations: origins,
    baiduUpload: upload,
  );
}

Map<DocumentId, List<LibraryRemoteReference>> _references(List<String> ids) => {
  for (final id in ids)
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

void main() {
  late Database db;
  late SqliteLibraryCatalog catalog;
  late List<LibraryEntry> entries;
  setUp(() {
    db = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    entries = List.generate(1200, _book);
    expect(catalog.mergeLibraryEntries(entries), entries.length);
  });

  test('metadata-only edits need bounded lookups and keep local files', () {
    db.execute('''
      DELETE FROM library_synced_documents WHERE document_id='d0';
      UPDATE documents SET original_filename='local.cbz' WHERE id='d0';
      UPDATE publications SET title='Mine' WHERE id='p0';
    ''');
    final before = db.select('SELECT total_changes()').single[0];
    final observed = _ObservedDatabase(db);
    final peer = SqliteLibraryCatalog(observed);
    addTearDown(peer.close);
    observed.reads = 0;
    entries[0] = _book(0, pages: 50, fingerprint: 'a' * 64);
    expect(
      peer.mergeLibraryEntries(
        entries,
        portableReferences: _references(['d1']),
      ),
      0,
    );
    expect(observed.reads, inInclusiveRange(1, 6));
    expect(observed.prepared, 0);
    expect(db.select('SELECT total_changes()').single[0], before);
    expect(
      db.select("SELECT title FROM publications WHERE id='p0'").single[0],
      'Mine',
    );
    expect(
      db
          .select(
            "SELECT original_filename,page_count,fingerprint FROM documents WHERE id='d0'",
          )
          .rows,
      [
        ['local.cbz', 0, null],
      ],
    );
  });

  test('late duplicates re-read the enriched page count and fingerprint', () {
    expect(
      catalog.mergeLibraryEntries([
        ...entries,
        _book(0, pages: 11),
        _book(0, pages: 12),
      ]),
      1,
    );
    expect(
      catalog.mergeLibraryEntries([
        ...entries,
        _book(1, fingerprint: 'a' * 64),
        _book(1, fingerprint: 'b' * 64),
      ]),
      1,
    );
    expect(
      db.select("SELECT page_count FROM documents WHERE id='d0'").single[0],
      11,
    );
    expect(
      db.select("SELECT fingerprint FROM documents WHERE id='d1'").single[0],
      'a' * 64,
    );
  });

  test('an existing volume can gain a new origin and upload link', () {
    final verified = _book(1, fingerprint: 'a' * 64);
    expect(catalog.mergeLibraryEntries([verified]), 1);
    entries[1] = _book(
      1,
      fingerprint: 'a' * 64,
      upload: BaiduUploadedReplica(accountKey: 'b' * 64, fsid: '42'),
    );
    expect(catalog.mergeLibraryEntries(entries), 1);
    entries[1] = verified;
    entries[2] = _book(2, origins: ['book.cbz']);
    expect(catalog.mergeLibraryEntries(entries), 1);
    expect(catalog.mergeLibraryEntries(entries), 0);
    expect(
      db.select('SELECT document_id FROM library_baidu_uploads').single[0],
      'd1',
    );
    expect(
      db.select('SELECT document_id FROM library_import_locations').single[0],
      'd2',
    );
  });

  test('a late new volume can alias a reference on an existing volume', () {
    final references = _references(['d1', 'd1201']);
    expect(
      catalog.mergeLibraryEntries([
        ...entries,
        _book(1201),
      ], portableReferences: references),
      1,
    );
    expect(catalog.organizationDocumentAliases()['d1201'], 'd1');
    expect(
      db.select('SELECT count(*) FROM documents').single[0],
      entries.length,
    );
  });
}

// Count set lookups and detect falling back to the scalar prepared statement.
final class _ObservedDatabase implements Database {
  _ObservedDatabase(this.db);
  final Database db;
  int reads = 0, prepared = 0;

  @override
  ResultSet select(String sql, [List<Object?> parameters = const []]) {
    reads++;
    return db.select(sql, parameters);
  }

  @override
  PreparedStatement prepare(
    String sql, {
    bool persistent = false,
    bool vtab = true,
    bool checkNoTail = false,
  }) {
    prepared++;
    return db.prepare(
      sql,
      persistent: persistent,
      vtab: vtab,
      checkNoTail: checkNoTail,
    );
  }

  @override
  void execute(String sql, [List<Object?> parameters = const []]) =>
      db.execute(sql, parameters);

  @override
  void dispose() {} // The original catalog owns this connection.

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
