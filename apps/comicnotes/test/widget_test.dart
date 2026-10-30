import 'package:comicnotes/main.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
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
    expect(find.text('Volume 1'), findsWidgets);
    await tester.tap(find.text('Volume 1').first);
    await tester.pumpAndSettle();

    expect(catalog.entries.single.progress?.pageIndex, 0);
    expect(find.text('Page 1 of 180'), findsOneWidget);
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
        importCbz: (source, managed) async =>
            _TestDocument('$managed/imported.cbz'),
        openDocument: (path) async => _TestDocument(path),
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
    expect(entry.publication.pageCount, 2);
    expect(entry.publication.filePath, isNot(cbzPath));
    expect(find.text('2 pages · unread'), findsOneWidget);

    await tester.tap(find.text('sample').first);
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
        importCbz: (source, managed) async =>
            _TestDocument('$managed/notes.cbz', width: 800, height: 1000),
        openDocument: (path) async =>
            _TestDocument(path, width: 800, height: 1000),
      ),
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Import CBZ'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
    await tester.tap(find.text('notes').first);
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

class _TestDocument implements ComicDocument {
  _TestDocument(this._path, {this.width = 2, this.height = 2});

  final String _path;
  final int width;
  final int height;

  @override
  String get path => _path;

  @override
  List<ComicPage> get pages => const [
    ComicPage(index: 0, name: 'page1.png', size: 4),
    ComicPage(index: 1, name: 'page2.png', size: 4),
  ];

  @override
  Future<Uint8List> readPage(int index) async => Uint8List.fromList(
    img.encodePng(img.Image(width: width, height: height)),
  );

  @override
  void close() {}
}
