import 'package:comicnotes/main.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('shows an empty library before the first import', (tester) async {
    await tester.pumpWidget(ComicNotesApp(catalog: MemoryLibraryCatalog()));
    expect(find.text('Your reading shelf starts here'), findsOneWidget);
  });

  testWidgets('shows one series poster with its publications in detail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final series = Series(
      id: const SeriesId('series-shared'),
      title: 'Shared Series',
    );
    final firstPublication = Publication(
      id: const PublicationId('publication-1'),
      seriesId: series.id,
      title: 'Volume 1',
      sortOrder: 1,
    );
    final secondPublication = Publication(
      id: const PublicationId('publication-2'),
      seriesId: series.id,
      title: 'Volume 2',
      sortOrder: 2,
    );
    final firstDocument = Document(
      id: const DocumentId('document-1'),
      format: DocumentFormat.cbz,
      pageCount: 2,
    );
    final secondDocument = Document(
      id: const DocumentId('document-2'),
      format: DocumentFormat.cbz,
      pageCount: 2,
    );
    final alternateDocument = Document(
      id: const DocumentId('document-1-japanese'),
      format: DocumentFormat.cbz,
      title: 'Volume 1 Japanese edition',
      pageCount: 2,
    );
    final catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: series,
        publication: firstPublication,
        document: firstDocument,
      ),
      LibraryEntry(
        series: series,
        publication: secondPublication,
        document: secondDocument,
        replica: DocumentReplica(
          id: const DocumentReplicaId('replica-2'),
          documentId: secondDocument.id,
          sourceId: const SourceId('local'),
          location: '/managed/volume-2.cbz',
          kind: DocumentReplicaKind.managedLocal,
        ),
        progress: DocumentProgress(
          documentId: secondDocument.id,
          pageId: const PageId('test-page-1'),
          pageIndex: 1,
          updatedAt: DateTime.utc(2026),
        ),
      ),
      LibraryEntry(
        series: series,
        publication: firstPublication,
        document: alternateDocument,
      ),
    ]);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        openDocument:
            (
              path,
              DocumentId id,
              List<DocumentPage> pages,
              fingerprint,
            ) async => _TestDocument(path, id: id),
      ),
    );

    expect(find.text('Shared Series'), findsOneWidget);
    await tester.tap(find.text('Shared Series'));
    await tester.pumpAndSettle();
    expect(find.text('Volume 1'), findsOneWidget);
    expect(find.text('Volume 2'), findsOneWidget);
    expect(find.text('Volume 1 Japanese edition'), findsOneWidget);
    expect(find.text('Continue Volume 2'), findsOneWidget);

    await tester.tap(find.text('Continue Volume 2'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(
      Theme.of(
        tester.element(find.byType(ComicReaderScreen)),
      ).colorScheme.primary,
      CNColors.accent,
    );
  });

  testWidgets('creates a shelf, adds a series, filters, and deletes it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final series = Series(
      id: const SeriesId('shelf-series'),
      title: 'Shelf Series',
    );
    final catalog = MemoryLibraryCatalog([
      for (var i = 1; i <= 2; i++)
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId('shelf-publication-$i'),
            seriesId: series.id,
            title: 'Volume $i',
            sortOrder: i,
          ),
          document: Document(
            id: DocumentId('shelf-document-$i'),
            format: DocumentFormat.cbz,
            pageCount: 8,
          ),
        ),
    ]);
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));
    await tester.tap(find.text('New shelf'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Favorites');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(catalog.shelves.single.title, 'Favorites');

    await tester.tap(find.text('All titles'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shelf Series'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Favorites'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(find.text('Shelf Series'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete shelf'));
    await tester.pumpAndSettle();
    expect(catalog.shelves, isEmpty);
  });

  testWidgets('adds a publication and advances its reading position', (
    tester,
  ) async {
    final catalog = MemoryLibraryCatalog();
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));

    await tester.tap(find.widgetWithText(FilledButton, 'Add publication'));
    await tester.pump();
    await tester.enterText(find.byType(TextFormField).at(0), 'Blue Period');
    await tester.enterText(find.byType(TextFormField).at(1), 'Volume 1');
    await tester.enterText(find.byType(TextFormField).at(3), '180');
    await tester.tap(find.text('Add to library'));
    await tester.pumpAndSettle();

    expect(catalog.entries.single.series.title, 'Blue Period');
    expect(find.text('1 publication · 1 unread'), findsOneWidget);
    await tester.tap(find.text('Blue Period').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Volume 1'));
    await tester.pumpAndSettle();

    expect(catalog.entries.single.progress?.pageIndex, 0);
    expect(find.text('Page 1 of 180'), findsOneWidget);
  });

  testWidgets('resolves legacy annotation page indices on first open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const documentId = DocumentId('legacy-document');
    const publicationId = PublicationId('legacy-publication');
    final series = Series(
      id: const SeriesId('legacy-series'),
      title: 'Legacy Series',
    );
    final publication = Publication(
      id: publicationId,
      seriesId: series.id,
      title: 'Volume 1',
    );
    final catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: series,
        publication: publication,
        document: Document(
          id: documentId,
          format: DocumentFormat.cbz,
          pageCount: 2,
        ),
        replica: DocumentReplica(
          id: const DocumentReplicaId('legacy-replica'),
          documentId: documentId,
          sourceId: const SourceId('local'),
          location: '/legacy.cbz',
          kind: DocumentReplicaKind.managedLocal,
        ),
      ),
    ]);
    final annotationStore = MemoryAnnotationStore([
      Annotation(
        id: 'legacy-annotation',
        documentId: documentId,
        pageId: const PageId('legacy-0'),
        publicationId: publicationId,
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: 'Existing note',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    ]);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        annotationStore: annotationStore,
        openDocument:
            (
              path,
              DocumentId id,
              List<DocumentPage> pages,
              fingerprint,
            ) async => _TestDocument(path, id: id),
      ),
    );

    await tester.tap(find.text('Legacy Series'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Volume 1'));
    await tester.pumpAndSettle();

    expect(
      annotationStore.forDocument(documentId).single.pageId,
      const PageId('test-page-1'),
    );
    expect(
      catalog.pagesForDocument(documentId).first.id,
      const PageId('test-page-1'),
    );
  });

  testWidgets('imports CBZ pages, opens the reader, and saves progress', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final catalog = MemoryLibraryCatalog();
    const cbzPath = '/fixtures/sample.cbz';
    const managedDirectory = '/managed';
    var pickerCalls = 0;
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        documentsDirectory: managedDirectory,
        selectCbzPath: () async {
          pickerCalls++;
          return cbzPath;
        },
        importCbz: (source, managed, DocumentId id) async =>
            ImportedComicDocument(
              document: _TestDocument('$managed/imported.cbz', id: id),
              replicaLocation: '$managed/imported.cbz',
            ),
        openDocument:
            (
              path,
              DocumentId id,
              List<DocumentPage> pages,
              fingerprint,
            ) async => _TestDocument(path, id: id),
      ),
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Import CBZ'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();

    expect(pickerCalls, 1);

    final entry = catalog.entries.single;
    expect(entry.document.pageCount, 2);
    expect(entry.replica?.location, isNot(cbzPath));
    expect(find.text('2 pages · unread'), findsOneWidget);

    await tester.tap(find.text('sample').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'sample'));
    await tester.pumpAndSettle();
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
    expect(find.text('1 / 2'), findsOneWidget);
    final nextButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Next page',
      ),
    );
    nextButton.onPressed!.call();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    expect(find.text('2 / 2'), findsOneWidget);
    expect(catalog.entries.single.progress?.pageIndex, 1);
    await tester.pageBack();
    await tester.pump();
    expect(find.text('Page 2 of 2'), findsOneWidget);

    await tester.tap(find.byTooltip('Import CBZ'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
    expect(catalog.entries, hasLength(2));
    expect(
      catalog.entries.map((entry) => entry.series.id).toSet(),
      hasLength(1),
    );
    expect(catalog.seriesSummaries, hasLength(1));
    expect(catalog.seriesSummaries.single.publicationCount, 2);
  });

  testWidgets('creates and restores a region note on an imported CBZ page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final catalog = MemoryLibraryCatalog();
    final annotationStore = SqliteAnnotationStore(database);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        annotationStore: annotationStore,
        documentsDirectory: '/managed',
        selectCbzPath: () async => '/fixtures/notes.cbz',
        importCbz: (source, managed, DocumentId id) async =>
            ImportedComicDocument(
              document: _TestDocument(
                '$managed/notes.cbz',
                id: id,
                width: 800,
                height: 1000,
              ),
              replicaLocation: '$managed/notes.cbz',
            ),
        openDocument:
            (
              path,
              DocumentId id,
              List<DocumentPage> pages,
              fingerprint,
            ) async => _TestDocument(path, id: id, width: 800, height: 1000),
      ),
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Import CBZ'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
    await tester.tap(find.text('notes').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'notes'));
    await tester.pumpAndSettle();
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
    expect(find.text('1 / 2'), findsOneWidget);

    final noteModeButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.tooltip == 'Select a region for a note',
      ),
    );
    noteModeButton.onPressed!.call();
    await tester.pump();
    final readerBeforeNote = tester.widget<ComicReaderScreen>(
      find.byType(ComicReaderScreen),
    );
    final noteFuture = readerBeforeNote.onRegionCreated!.call(
      0,
      const PageId('test-page-1'),
      NormalizedRect(.2, .2, .7, .65),
    );
    await tester.pump();

    expect(find.text('Add note'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Character reveal');
    await tester.tap(find.text('Save note'));
    await tester.pump();
    await noteFuture;

    final saved = annotationStore.forPublication(
      catalog.entries.single.publication.id.value,
    );
    expect(saved, hasLength(1));
    expect(saved.single.body, 'Character reveal');
    expect(saved.single.pageIndex, 0);
    expect(saved.single.region, isNotNull);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('notes').first);
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'notes'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pumpAndSettle();

    final reader = tester.widget<ComicReaderScreen>(
      find.byType(ComicReaderScreen),
    );
    expect(reader.annotations, hasLength(1));
    expect(reader.annotations.single.body, 'Character reveal');
    final canvas = tester.widget<AnnotationCanvas>(
      find.byType(AnnotationCanvas),
    );
    expect(canvas.regions.map((region) => region.toJson()).toList(), [
      saved.single.region!.toJson(),
    ]);
  });
}

class _TestDocument extends ComicDocument {
  _TestDocument(String _, {DocumentId? id, this.width = 2, this.height = 2})
    : _id = id ?? const DocumentId('test-document');

  final DocumentId _id;
  final int width;
  final int height;

  @override
  DocumentId get id => _id;

  @override
  String get fingerprint => 'test-fingerprint';

  @override
  List<DocumentPage> get documentPages => const [
    DocumentPage(
      id: PageId('test-page-1'),
      pageIndex: 0,
      sourceName: 'page1.png',
      locator: SourcePageLocator(
        entryName: 'page1.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 4,
        crc32: 0,
      ),
    ),
    DocumentPage(
      id: PageId('test-page-2'),
      pageIndex: 1,
      sourceName: 'page2.png',
      locator: SourcePageLocator(
        entryName: 'page2.png',
        entryOccurrence: 0,
        archiveOrder: 1,
        uncompressedSize: 4,
        crc32: 0,
      ),
    ),
  ];

  @override
  List<ComicPage> get pages => const [
    ComicPage(
      id: PageId('test-page-1'),
      index: 0,
      name: 'page1.png',
      size: 4,
      locator: SourcePageLocator(
        entryName: 'page1.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 4,
        crc32: 0,
      ),
    ),
    ComicPage(
      id: PageId('test-page-2'),
      index: 1,
      name: 'page2.png',
      size: 4,
      locator: SourcePageLocator(
        entryName: 'page2.png',
        entryOccurrence: 0,
        archiveOrder: 1,
        uncompressedSize: 4,
        crc32: 0,
      ),
    ),
  ];

  @override
  Future<Uint8List> readPage(int index) async => Uint8List.fromList(
    img.encodePng(img.Image(width: width, height: height)),
  );

  @override
  void close() {}
}
