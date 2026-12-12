import 'dart:io';

import 'package:comicnotes/features/manjian_cloud/cloud_progress.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';

CloudProgressStore cloudTestLibrary({File? privacyFile}) {
  final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
  addTearDown(catalog.close);
  final privacy = PrivateLibraryStore(file: privacyFile);
  addTearDown(privacy.dispose);
  return CloudProgressStore(catalog: catalog, privacy: privacy);
}

void addCloudBook(
  CloudProgressStore device,
  String id, {
  String? fingerprint,
  DocumentFormat format = DocumentFormat.cbz,
  int pages = 4,
  DateTime? readAt,
}) {
  final series = Series(
    id: SeriesId('series-$id'),
    title: 'Secret title',
    coverUri: Uri.file('/private/cover.jpg'),
  );
  device.catalog.add(
    LibraryEntry(
      series: series,
      publication: Publication(
        id: PublicationId('volume-$id'),
        seriesId: series.id,
        title: 'Secret volume',
      ),
      document: Document(
        id: DocumentId(id),
        format: format,
        fingerprint: fingerprint ?? 'a' * 64,
        pageCount: pages,
        pages: [
          for (var i = 0; i < pages; i++)
            DocumentPage(
              id: PageId('$id-page-$i'),
              pageIndex: i,
              sourceName: '$i.png',
              locator: SourcePageLocator(
                entryName: '$i.png',
                entryOccurrence: 0,
                archiveOrder: i,
                crc32: i,
                uncompressedSize: 96,
              ),
            ),
        ],
      ),
      originLocations: ['/private/$id.cbz'],
    ),
  );
  if (readAt != null) {
    device.catalog.updateProgress(
      DocumentProgress(
        documentId: DocumentId(id),
        pageIndex: 1,
        updatedAt: readAt,
      ),
    );
  }
}

class MemoryLogin extends Fake implements KeychainCredentialStore {
  final entries = <String, String>{};

  @override
  Future<String?> readSecret(String reference) async => entries[reference];

  @override
  Future<void> writeSecret(String reference, String value) async {
    entries[reference] = value;
  }

  @override
  Future<void> delete(String reference) async {
    entries.remove(reference);
  }
}
