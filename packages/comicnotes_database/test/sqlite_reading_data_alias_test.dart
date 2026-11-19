import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final _fingerprint = 'epub-text-v1:${'a' * 64}';
final _otherFingerprint = 'epub-text-v1:${'b' * 64}';
const _local = DocumentId('local-document');
const _peer = DocumentId('peer-document');

LibraryEntry _book(DocumentId id) => LibraryEntry(
  series: Series(id: SeriesId('series-${id.value}'), title: 'Same title'),
  publication: Publication(
    id: PublicationId('publication-${id.value}'),
    seriesId: SeriesId('series-${id.value}'),
    title: 'Same volume',
  ),
  document: Document(
    id: id,
    format: DocumentFormat.epub,
    pageCount: 0,
    fingerprint: _fingerprint,
  ),
);

({Database database, SqliteLibraryCatalog catalog}) _setup() {
  final database = sqlite3.openInMemory();
  final catalog = SqliteLibraryCatalog(database);
  addTearDown(catalog.close);
  return (database: database, catalog: catalog);
}

void _mergeRemoteBooks(
  SqliteLibraryCatalog catalog, {
  String peerAccount = 'same-account',
  String peerRevision = 'same-version',
}) {
  final entries = [_book(_local), _book(_peer)];
  catalog.mergeLibraryEntries(
    entries,
    portableReferences: {
      for (final entry in entries)
        entry.document.id: [
          LibraryRemoteReference(
            documentId: entry.document.id.value,
            provider: 'baidu',
            accountId: entry.document.id == _peer
                ? peerAccount
                : 'same-account',
            fileId: '42',
            size: 4096,
            revision: entry.document.id == _peer
                ? peerRevision
                : 'same-version',
          ),
        ],
    },
  );
}

void _registerCatalogBook(SqliteLibraryCatalog catalog, DocumentId id) {
  final connection = CatalogConnection(
    id: 'catalog',
    name: 'Catalog fixture',
    uri: Uri.parse('https://catalog.example/opds'),
    accountScope: 'fixture',
  );
  catalog.onlineCatalogs.saveConnection(connection);
  catalog.onlineCatalogs.registerDocument(
    connection,
    CatalogEntry(id: 'entry', title: 'Same title', sourceUri: connection.uri),
    resourceKey: 'epub:0',
    contentVersion: 'revision-one',
    document: _book(id).document,
    pages: const [],
  );
}

void main() {
  test(
    'resolves a strongly verified remote EPUB alias at its exact revision',
    () {
      final (:catalog, :database) = _setup();
      _mergeRemoteBooks(catalog);
      expect(catalog.entries.single.document.id, _local);
      expect(catalog.organizationDocumentAliases(), {
        _peer.value: _local.value,
      });
      expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), _local);
      expect(catalog.lookupReadingDataAlias(_local, _fingerprint), isNull);
      // The older page-based progress whitelist stays unchanged.
      expect(catalog.lookupDocumentAlias(_peer), isNull);
      expect(database.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test('matching titles and fingerprints do not create an alias proof', () {
    final (:catalog, database: _) = _setup();
    catalog.mergeLibraryEntries([
      _book(_local),
      _book(const DocumentId('independent-copy')),
    ]);
    expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), isNull);
    expect(catalog.organizationDocumentAliases(), isEmpty);
  });

  for (final differentAccount in [false, true]) {
    test(
      'does not bind a different remote ${differentAccount ? 'account' : 'version'}',
      () {
        final (:catalog, database: _) = _setup();
        _mergeRemoteBooks(
          catalog,
          peerAccount: differentAccount ? 'another-account' : 'same-account',
          peerRevision: differentAccount ? 'same-version' : 'another-version',
        );
        expect(catalog.entries, hasLength(2));
        expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), isNull);
        expect(catalog.organizationDocumentAliases(), isEmpty);
      },
    );
  }

  test(
    'requires semantic EPUB fingerprint syntax and an exact target match',
    () {
      final (:catalog, :database) = _setup();
      _mergeRemoteBooks(catalog);
      for (final fingerprint in [
        '',
        'a' * 64,
        'epub-v1:${'a' * 64}',
        'epub-text-v1:${'A' * 64}',
        _otherFingerprint,
      ]) {
        expect(catalog.lookupReadingDataAlias(_peer, fingerprint), isNull);
      }
      database.execute('UPDATE documents SET fingerprint=? WHERE id=?', [
        _otherFingerprint,
        _local.value,
      ]);
      expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), isNull);
      expect(catalog.lookupReadingDataAlias(_peer, _otherFingerprint), _local);
      database.execute("UPDATE documents SET format='cbz' WHERE id=?", [
        _local.value,
      ]);
      expect(catalog.lookupReadingDataAlias(_peer, _otherFingerprint), isNull);
    },
  );

  test('a separately present peer document makes an old alias ambiguous', () {
    final (:catalog, database: _) = _setup();
    _mergeRemoteBooks(catalog);
    catalog.mergeLibraryEntries([_book(_peer)]);
    expect(catalog.organizationDocumentAliases(), {_peer.value: _local.value});
    expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), isNull);
  });

  test('an alias cannot make a removed library document visible', () {
    final (:catalog, :database) = _setup();
    _mergeRemoteBooks(catalog);
    database.execute('DELETE FROM publication_documents WHERE document_id=?', [
      _local.value,
    ]);
    expect(catalog.organizationDocumentAliases(), {_peer.value: _local.value});
    expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), isNull);
  });

  test('OPDS peer records do not acquire an ordinary-library alias', () {
    final (:catalog, database: _) = _setup();
    _mergeRemoteBooks(catalog);
    _registerCatalogBook(catalog, _peer);
    expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), isNull);
  });

  test('stale aliases cannot expose OPDS targets even after promotion', () {
    final (:catalog, :database) = _setup();
    _registerCatalogBook(catalog, _local);
    catalog.onlineCatalogs.promote(_local, newSeriesTitle: 'Promoted series');
    // Simulate a stale association; regular library merging excludes OPDS.
    database.execute('INSERT INTO library_synced_aliases VALUES (?,?)', [
      _peer.value,
      _local.value,
    ]);
    expect(catalog.entries.single.document.id, _local);
    expect(catalog.lookupReadingDataAlias(_peer, _fingerprint), isNull);
  });
}
