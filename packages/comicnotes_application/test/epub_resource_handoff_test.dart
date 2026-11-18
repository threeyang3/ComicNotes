import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'remote preparation hands a text publication through every wrapper without image decode',
    () async {
      final locator = SourceLocator('/books/prose.epub');
      final bytes = _book();
      final fake = FakeRemoteStorageSource()..addFile(locator, bytes);
      fake.addFile(
        SourceLocator('${locator.value}$mangaTagSidecarSuffix'),
        utf8.encode(
          jsonEncode({
            'version': 1,
            'format': 'epub',
            'metadata': {'author': 'Sidecar author'},
          }),
        ),
      );
      final session = SourceSession();
      final source = SessionStorageSource(fake, session);
      final binding = SourceBinding(SourceRegistry([source]), source);
      final catalog = MemoryLibraryCatalog();
      final usage = ReplicaUsage();
      var imageDecodes = 0;
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {
          imageDecodes++;
          fail('Text EPUB must not enter the image decoder');
        },
      );
      final entry = SourceEntry(
        locator: locator,
        name: 'prose.epub',
        kind: SourceEntryKind.file,
        size: bytes.length,
      );
      final cancellation = CancellationController();
      final pending = await importer.register(
        binding: binding,
        entry: entry,
        title: 'Prose',
        newSeriesTitle: 'Books',
        cancellation: cancellation.token,
      );
      expect(fake.requestCount, 0);
      final prepared = await importer.prepareForReading(
        binding: binding,
        entry: entry,
        title: 'Prose',
        newSeriesTitle: 'Books',
        usage: usage,
        cancellation: cancellation.token,
      );
      addTearDown(prepared.document.close);
      expect(imageDecodes, 0);
      expect(prepared.result.entry.document.id, pending.entry.document.id);
      expect(prepared.document, isA<LeasedDocument>());
      expect(prepared.document.epubPublication?.title, 'A book');
      expect(prepared.document.embeddedComicInfo?.writer, 'Sidecar author');
      expect(
        utf8.decode(
          (await prepared.document.readEpubResource('text.xhtml')).bytes,
        ),
        contains('A paragraph'),
      );
      expect(await prepared.document.coverBytes(), isEmpty);
      final leaseId = prepared.result.entry.replica!.id;
      expect(() => usage.deleting(leaseId), throwsA(isA<OfflineException>()));
      session.revoke();
      await expectLater(
        prepared.document.readEpubResource('text.xhtml'),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      await prepared.document.close();
      usage.deleting(leaseId)();
    },
  );

  test(
    'source revocation rejects an already in-flight EPUB resource response',
    () async {
      final fake = _DeferredTextDocument();
      final session = SourceSession();
      var releases = 0;
      final guarded = LeasedDocument(
        SessionDocument(fake, session),
        () => releases++,
      );
      final pending = guarded.readEpubResource('text.xhtml');
      final check = expectLater(pending, throwsA(isA<SourceException>()));
      session.revoke();
      fake.response.complete(
        EpubResource(
          bytes: Uint8List.fromList([1]),
          mediaType: 'application/xhtml+xml',
        ),
      );
      await check;
      expect(fake.reads, 1);
      await guarded.close();
      await guarded.close();
      expect(fake.closes, 1);
      expect(releases, 1);
    },
  );
}

Uint8List _book() {
  final contents = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml':
        '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
    'book.opf':
        '''<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0">
      <metadata><dc:title>A book</dc:title></metadata><manifest>
      <item id="text" href="text.xhtml" media-type="application/xhtml+xml"/>
      </manifest><spine><itemref idref="text"/></spine></package>''',
    'text.xhtml':
        '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>A paragraph</p></body></html>',
  };
  final archive = Archive();
  for (final entry in contents.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, utf8.encode(entry.value)));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

final class _DeferredTextDocument extends ComicDocument
    implements EpubResourceDocument {
  final response = Completer<EpubResource>();
  int reads = 0, closes = 0;
  @override
  final id = const DocumentId('deferred');
  @override
  final fingerprint = 'epub-text-v1:deferred';
  @override
  final pages = <ComicPage>[];
  @override
  final documentPages = <DocumentPage>[];
  @override
  final epubPublication = EpubPublication(
    packagePath: 'book.opf',
    title: 'Book',
    rightToLeft: false,
    spine: const [
      EpubSpineItem(
        index: 0,
        path: 'text.xhtml',
        mediaType: 'application/xhtml+xml',
        title: 'Text',
      ),
    ],
    navigation: const [],
  );
  @override
  Future<EpubResource> readEpubResource(String path) {
    reads++;
    return response.future;
  }

  @override
  Future<Uint8List> readPage(int index) => throw StateError('not an image');
  @override
  Future<void> close() async {
    closes++;
  }
}
