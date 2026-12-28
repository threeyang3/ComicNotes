import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';

/// A retained reading version with no ordinary collection membership or files.
CatalogResource addOpdsEdition(
  SqliteLibraryCatalog catalog, {
  String connectionId = 'my-library',
  String origin = 'https://library.example/opds',
  String entryId = 'urn:example:123',
  String id = 'opds-book',
  String version = 'v1',
  bool stable = true,
  bool pse = false,
  String? fingerprint,
  String scope = 'anonymous',
  DateTime? readAt,
  CatalogConnection? existing,
}) {
  final store = catalog.onlineCatalogs;
  final connection =
      existing ??
      CatalogConnection(
        id: connectionId,
        name: 'My OPDS shelf',
        uri: Uri.parse(origin),
        accountScope: scope,
      );
  store.saveConnection(connection);
  final entry = CatalogEntry(
    id: entryId,
    title: 'A secret book',
    sourceUri: connection.uri,
    identityIsStable: stable,
    detailUri: Uri.parse('$origin/detail?token=temporary-secret'),
    imageUri: Uri.parse('$origin/image?signature=temporary-secret'),
  );
  final pages = [
    for (var i = 0; i < 4; i++)
      DocumentPage(
        id: PageId('$id-page-$i'),
        pageIndex: i,
        sourceName: '$i.png',
        locator: pse
            ? SourcePageLocator.remote(
                resourceId: '$connectionId\u0000$entryId\u0000pse',
                contentVersion: version,
                pageIndex: i,
              )
            : SourcePageLocator(
                entryName: '$i.png',
                entryOccurrence: 0,
                archiveOrder: i,
                crc32: i,
                uncompressedSize: 96,
              ),
      ),
  ];
  final resource = store.registerDocument(
    connection,
    entry,
    resourceKey: pse ? 'pse' : 'file:cbz',
    contentVersion: version,
    document: Document(
      id: DocumentId(id),
      format: pse ? DocumentFormat.remotePages : DocumentFormat.cbz,
      pageCount: pages.length,
      fingerprint:
          fingerprint ?? (pse ? 'opds-observation-v1:${'b' * 64}' : 'a' * 64),
      pages: pages,
    ),
    pages: pages,
  );
  store.setFavorite(connection.id, entry.id, true);
  if (readAt != null) {
    catalog.updateProgress(
      DocumentProgress(
        documentId: resource.documentId,
        pageId: pages[1].id,
        pageIndex: 1,
        updatedAt: readAt,
      ),
    );
  }
  return resource;
}
