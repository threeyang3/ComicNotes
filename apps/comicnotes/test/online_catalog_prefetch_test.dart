import 'dart:typed_data';

import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';
import 'online_catalog_test_fixture.dart';

class _ReaderBook extends EditorialTestDocument implements ArchiveScreenSource {
  _ReaderBook(this._book);
  final DocumentId _book;

  @override
  DocumentId get id => _book;

  final originals = <int>[];
  final screens = <(int, int)>[];

  @override
  Future<Uint8List> readPage(int index) {
    originals.add(index);
    return super.readPage(index);
  }

  @override
  Future<Uint8List> readScreenEntry(
    SourcePageLocator locator,
    int width, {
    CancellationToken? cancellation,
  }) {
    cancellation?.throwIfCancelled();
    screens.add((locator.archiveOrder, width));
    return super.readPage(locator.archiveOrder);
  }
}

void main() {
  late CatalogTestFixture fixture;
  setUp(() async {
    fixture = await CatalogTestFixture.create();
    fixture.service.attach();
  });
  tearDown(() => fixture.close());

  const remote = DocumentReplicaKind.remote;
  const local = DocumentReplicaKind.local;
  for (final (id, format, replica, expected, advertised) in [
    ('opds-book', DocumentFormat.cbz, remote, true, false),
    ('opds-book', DocumentFormat.cbz, remote, true, true),
    ('opds-book', DocumentFormat.epub, remote, true, false),
    ('opds-book', DocumentFormat.cbz, local, false, true),
    ('opds-book', DocumentFormat.remotePages, remote, false, false),
    ('other-book', DocumentFormat.cbz, remote, false, true),
  ]) {
    testWidgets(
      'archive overlap for $id / $format / $replica, screen=$advertised',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 600);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final book = _ReaderBook(DocumentId(id));
        const seriesId = SeriesId('series');
        fixture.catalog.add(
          LibraryEntry(
            series: Series(id: seriesId, title: 'Series'),
            publication: Publication(
              id: const PublicationId('publication'),
              seriesId: seriesId,
              title: 'Book',
            ),
            document: Document(
              id: book.id,
              format: format,
              pageCount: book.pageCount,
              fingerprint: book.fingerprint,
              pages: book.documentPages,
            ),
            documentPages: book.documentPages,
          ),
        );
        final launcher = ReaderLauncher(
          catalog: fixture.catalog,
          annotationStore: MemoryAnnotationStore(),
          openDocument: (_) async => LeasedDocument(
            book,
            () {},
            replicaKind: replica,
            screenSource: advertised ? book : null,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => launcher.open(context, book.id),
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final reader = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(reader.prefetchRemotePages, expected);
        expect(reader.conserveNetwork, isFalse);
        if (advertised && expected) {
          expect(book.screens.first, (0, 800));
          expect(book.screens.where((read) => read.$1 == 0), hasLength(1));
          expect(book.originals, isEmpty);
        } else {
          expect(book.screens, isEmpty);
          expect(book.originals, contains(0));
        }
        Navigator.of(tester.element(find.byType(ComicReaderScreen))).pop();
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
