import 'dart:io';
import 'package:comicnotes/main.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets(
    'notes gallery searches, previews and opens the stable annotated page',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final series = Series(
        id: const SeriesId('gallery-series'),
        title: 'Gallery Comic',
      );
      final id = const DocumentId('gallery-doc');
      final catalog = MemoryLibraryCatalog([
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('gallery-volume'),
            seriesId: series.id,
            title: 'Volume 1',
          ),
          document: Document(id: id, format: DocumentFormat.cbz, pageCount: 2),
          progress: DocumentProgress(
            documentId: id,
            pageId: const PageId('test-page-1'),
            pageIndex: 0,
            updatedAt: DateTime.utc(2026),
          ),
        ),
      ]);
      final note = Annotation(
        id: 'gallery-note',
        documentId: id,
        pageId: const PageId('test-page-2'),
        pageIndex: 0,
        kind: AnnotationKind.region,
        region: NormalizedRect(.1, .1, .8, .8),
        body: 'An interesting composition',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final store = MemoryAnnotationStore([note]);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          annotationStore: store,
          openDocument: (id) async => _TestDocument('gallery', id: id),
        ),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '笔记');
      await tester.pumpAndSettle();
      expect(find.text('笔记工作区'), findsOneWidget);
      expect(find.text(note.body), findsOneWidget);
      expect(catalog.entries.single.progress!.pageIndex, 0);
      await tester.enterText(
        find.byKey(const ValueKey('note-search')),
        'missing',
      );
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(find.text('没有找到匹配的笔记'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('note-search')),
        'Gallery Comic',
      );
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      await tester.tap(find.text(note.body));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('回到漫画'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(store.forDocument(id).single.body, note.body);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('notes text survives unavailable remote previews', (
    tester,
  ) async {
    final series = Series(id: const SeriesId('s'), title: 'Offline Comic');
    final entry = LibraryEntry(
      series: series,
      publication: Publication(
        id: const PublicationId('p'),
        seriesId: series.id,
        title: 'Volume',
      ),
      document: Document(
        id: const DocumentId('d'),
        format: DocumentFormat.cbz,
        pageCount: 2,
      ),
    );
    final note = Annotation(
      id: 'n',
      documentId: entry.document.id,
      pageId: const PageId('test-page-1'),
      kind: AnnotationKind.pageNote,
      body: 'Still readable',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotesGallery(
            catalog: MemoryLibraryCatalog([entry]),
            store: MemoryAnnotationStore([note]),
            openDocument: (_) async => throw StateError('offline'),
            onRead: (_, _) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Still readable'), findsOneWidget);
    expect(find.text('预览暂不可用'), findsOneWidget);
    await tester.tap(find.text('Still readable'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('note-body')),
      'Edited note',
    );
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭详情'));
    await tester.pumpAndSettle();
    expect(find.text('Edited note'), findsOneWidget);
    await tester.tap(find.text('Edited note'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多笔记操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入回收站…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入回收站'));
    await tester.pumpAndSettle();
    expect(find.text('Edited note'), findsNothing);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.text('Edited note'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'volume switching restores independent progress and series settings',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final series = Series(id: const SeriesId('s'), title: 'Series');
      final catalog = MemoryLibraryCatalog([
        for (final i in [2, 1])
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('v$i'),
              seriesId: series.id,
              title: 'Volume $i',
              sortOrder: i,
            ),
            document: Document(
              id: DocumentId('d$i'),
              format: DocumentFormat.cbz,
              pageCount: 2,
            ),
            progress: i == 2
                ? DocumentProgress(
                    documentId: const DocumentId('d2'),
                    pageId: const PageId('test-page-2'),
                    pageIndex: 1,
                    updatedAt: DateTime.utc(2026),
                  )
                : null,
          ),
      ]);
      final preferences = ReaderPreferencesStore();
      final appPreferences = AppPreferencesStore()
        ..setReaderControlsAutoHideSeconds(5);
      addTearDown(appPreferences.dispose);
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        preferences: preferences,
        appPreferences: appPreferences,
        openDocument: (id) async => _TestDocument('test', id: id),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => launcher.open(context, const DocumentId('d1')),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final reader = find.byType(ComicReaderScreen);
      expect(
        tester.widget<ComicReaderScreen>(reader).controlsAutoHideSeconds,
        5,
      );
      appPreferences.setReaderControlsAutoHideSeconds(10);
      await tester.pump();
      expect(
        tester.widget<ComicReaderScreen>(reader).controlsAutoHideSeconds,
        10,
      );
      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('垂直翻页'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('继续阅读：Volume 2'), findsOneWidget);
      await _pumpImportUntil(
        tester,
        () => catalog.entries.every((entry) => entry.progress?.pageIndex == 1),
      );
      await tester.tap(find.text('继续阅读下一本'));
      await _pumpReaderVolume(tester, 'Volume 2');
      expect(
        tester.widget<ComicReaderScreen>(reader).controlsAutoHideSeconds,
        10,
      );
      expect(find.text('Volume 2'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(
        tester.widget<PageView>(find.byType(PageView)).scrollDirection,
        Axis.vertical,
      );
      await tester.tap(find.byTooltip('上一卷'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从上次位置打开'));
      await _pumpReaderVolume(tester, 'Volume 1');
      expect(find.text('Volume 1'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(
        catalog.entries.map((e) => e.progress?.pageIndex),
        everyElement(1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'two named volumes share a series and retain independent identities',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('named-volumes-');
      addTearDown(() => root.deleteSync(recursive: true));
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = SqliteLibraryCatalog(database);
      var volume = 1;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          documentsDirectory: '${root.path}/managed',
          selectCbzPath: () async => '/fixtures/我内心的糟糕念头（台版）第0${volume++}卷.cbz',
          importCbz: (source, managed, id) async => ImportedComicDocument(
            document: _TestDocument(source, id: id),
            replicaLocation: '$managed/${id.value}.cbz',
          ),
          openDocument: (id) async => _TestDocument('synthetic', id: id),
        ),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await _chooseLocalFileImport(tester);
        if (i == 1) {
          final acceptMatch = find.widgetWithText(TextButton, '按识别结果导入');
          await _pumpImportUntil(
            tester,
            () => acceptMatch.evaluate().isNotEmpty,
          );
          expect(find.text('可能重复或属于已有系列'), findsOneWidget);
          await tester.runAsync(() => tester.tap(acceptMatch));
        }
        await _pumpImportUntil(
          tester,
          () =>
              catalog.entries.length == i + 1 &&
              find.textContaining('已导入 ').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
      }
      final entries = catalog.entries;
      expect(entries, hasLength(2));
      expect(entries.map((e) => e.series.id).toSet(), hasLength(1));
      expect(entries.map((e) => e.document.id).toSet(), hasLength(2));
      expect(entries.map((e) => e.publication.number).toSet(), {1, 2});
      expect(entries.first.series.title, '我内心的糟糕念头');
      expect(entries.map((e) => e.publication.title).toSet(), {
        '台版 · 第 1 卷',
        '台版 · 第 2 卷',
      });
      expect(catalog.seriesSummaries.single.publicationCount, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'library follows system brightness without recreating its catalog',
    (tester) async {
      final catalog = MemoryLibraryCatalog();
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      final sidebar = find.byType(CNSidebar);
      expect(Theme.of(tester.element(sidebar)).brightness, Brightness.light);
      expect(
        CNPalette.of(tester.element(sidebar)).textPrimary.computeLuminance(),
        lessThan(.1),
      );
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(Theme.of(tester.element(sidebar)).brightness, Brightness.dark);
      expect(
        CNPalette.of(tester.element(sidebar)).textPrimary.computeLuminance(),
        greaterThan(.8),
      );
      expect(catalog.entries, isEmpty);
    },
  );

  testWidgets('shows an empty library before the first import', (tester) async {
    await tester.pumpWidget(ComicNotesApp(catalog: MemoryLibraryCatalog()));
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    expect(find.text('把喜欢的漫画放进书库'), findsOneWidget);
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
      number: 1,
      sortOrder: 1,
    );
    final secondPublication = Publication(
      id: const PublicationId('publication-2'),
      seriesId: series.id,
      title: 'Volume 2',
      number: 2,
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
        edition: '日版',
      ),
    ]);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        openDocument: (DocumentId id) async =>
            _TestDocument('synthetic', id: id),
      ),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();

    expect(find.text('Shared Series'), findsOneWidget);
    await tester.tap(find.text('Shared Series'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('全部版本'));
    await tester.tap(find.text('全部版本'));
    await tester.pumpAndSettle();
    for (final (document, label) in [
      (firstDocument, '第 1 卷'),
      (alternateDocument, '第 1 卷'),
      (secondDocument, '第 2 卷'),
    ]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey(document.id)),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    final alternate = find.byKey(ValueKey(alternateDocument.id));
    for (final label in ['日', '2 页']) {
      expect(
        find.descendant(of: alternate, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: alternate, matching: find.byTooltip('日版')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey(alternateDocument.id)),
        matching: find.byTooltip('第 1 卷\nVolume 1 Japanese edition'),
      ),
      findsOneWidget,
    );
    expect(find.text('重新阅读'), findsOneWidget);

    await tester.tap(find.text('重新阅读'));
    await tester.pumpAndSettle();
    await tester.pump();
    // Stable PageId wins over the stale persisted index.
    expect(find.text('1 / 2'), findsOneWidget);
    expect(
      Theme.of(
        tester.element(find.byType(ComicReaderScreen)),
      ).colorScheme.primary,
      CNTheme.light().colorScheme.primary,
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
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shelf Series'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收藏到书架'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建书架…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(catalog.shelves, isEmpty);

    await tester.tap(find.byTooltip('收藏到书架'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建书架…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Favorites');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    final shelf = catalog.shelves.single;
    expect(shelf.title, 'Favorites');
    expect(catalog.seriesOnShelf(shelf.id).single.id, series.id);
    expect(find.text('作品详情'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('管理书架'), findsNothing);
    await tester.longPress(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(find.text('重命名书架'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CNSidebarItem, 'Favorites'));
    await tester.pumpAndSettle();
    expect(find.text('Shelf Series'), findsOneWidget);

    await tester.tap(find.byTooltip('管理书架'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更换书架图标…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shelf-icon-star')));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final favorites = find.widgetWithText(CNSidebarItem, 'Favorites');
    expect(tester.widget<CNSidebarItem>(favorites).icon, CupertinoIcons.star);
    expect(
      tester.widget<CNSidebarItem>(librarySidebarItem('笔记')).icon,
      CupertinoIcons.doc_text,
    );
    await tester.tap(find.byTooltip('管理书架'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除书架'));
    await tester.pumpAndSettle();
    expect(catalog.shelves, isEmpty);
  });

  testWidgets('metadata-only publication does not fake reading progress', (
    tester,
  ) async {
    final catalog = MemoryLibraryCatalog();
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('导入漫画'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动创建条目…'));
    await tester.pump();
    await tester.enterText(find.byType(TextFormField).at(0), 'Blue Period');
    await tester.enterText(find.byType(TextFormField).at(1), 'Volume 1');
    await tester.enterText(find.byType(TextFormField).at(3), '180');
    await tester.tap(find.text('添加到书库'));
    await tester.pumpAndSettle();

    expect(catalog.entries.single.series.title, 'Blue Period');
    await tester.tap(librarySectionManagement);
    await tester.pumpAndSettle();
    expect(find.text('共 1 卷'), findsOneWidget);
    expect(find.text('系列未读'), findsOneWidget);
    await tester.tap(find.text('Blue Period').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '第 1 卷'));
    await tester.pumpAndSettle();

    expect(catalog.entries.single.progress, isNull);
    expect(find.text('Page 1 of 180'), findsNothing);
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
        openDocument: (DocumentId id) async =>
            _TestDocument('synthetic', id: id),
      ),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Legacy Series'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '第 1 卷'));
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
    final root = Directory.systemTemp.createTempSync('reader-import-');
    addTearDown(() => root.deleteSync(recursive: true));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final managedDirectory = '${root.path}/managed';
    var pickerCalls = 0;
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        documentsDirectory: managedDirectory,
        selectCbzPath: () async {
          pickerCalls++;
          return cbzPath;
        },
        importCbz: (source, managed, DocumentId id) async {
          final replica = File('$managed/imported.cbz');
          replica.parent.createSync(recursive: true);
          replica.writeAsBytesSync([0]);
          return ImportedComicDocument(
            document: _TestDocument(replica.path, id: id),
            replicaLocation: replica.path,
          );
        },
        openDocument: (DocumentId id) async =>
            _TestDocument('synthetic', id: id),
      ),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();

    await _chooseLocalFileImport(tester);
    await _pumpImportUntil(
      tester,
      () =>
          catalog.entries.isNotEmpty &&
          find.textContaining('已导入 ').evaluate().isNotEmpty,
    );

    expect(pickerCalls, 1);

    final entry = catalog.entries.single;
    expect(entry.document.pageCount, 2);
    expect(entry.replica?.location, isNot(cbzPath));
    await tester.tap(librarySectionManagement);
    await tester.pumpAndSettle();
    expect(find.text('共 1 卷'), findsOneWidget);
    expect(find.text('系列未读'), findsOneWidget);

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
        (widget) => widget is IconButton && widget.tooltip == '下一页',
      ),
    );
    nextButton.onPressed!.call();
    await _pumpImportUntil(
      tester,
      () => catalog.entries.single.progress?.pageIndex == 1,
    );

    expect(find.text('2 / 2'), findsOneWidget);
    expect(catalog.entries.single.progress?.pageIndex, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('系列 · 1 卷'), findsOneWidget);

    await _chooseLocalFileImport(tester);
    final reuse = find.widgetWithText(FilledButton, '使用书库文件');
    await _pumpImportUntil(tester, () => reuse.evaluate().isNotEmpty);
    expect(find.text('书库中已有相同文件'), findsOneWidget);
    await tester.runAsync(() => tester.tap(reuse));
    await _pumpImportUntil(
      tester,
      () => find.text('这本漫画已在书库中。').evaluate().isNotEmpty,
    );
    expect(pickerCalls, 2);
    expect(catalog.entries, hasLength(1));
    expect(catalog.entries.single.document.id, entry.document.id);
    expect(catalog.entries.single.progress?.pageIndex, 1);
    expect(find.text('这本漫画已在书库中。'), findsOneWidget);
    expect(
      catalog.entries.map((entry) => entry.series.id).toSet(),
      hasLength(1),
    );
    expect(catalog.seriesSummaries, hasLength(1));
    expect(catalog.seriesSummaries.single.publicationCount, 1);
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.value());
    expect(tester.takeException(), isNull);
  });

  for (final nativeEditor in [false, true]) {
    testWidgets('creates and restores a region note (native: $nativeEditor)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final attachmentRoot = Directory.systemTemp.createTempSync(
        'note-widget-',
      );
      addTearDown(() => attachmentRoot.deleteSync(recursive: true));
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = MemoryLibraryCatalog();
      final annotationStore = SqliteAnnotationStore(database);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          annotationStore: annotationStore,
          documentsDirectory: '${attachmentRoot.path}/documents',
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
          openDocument: (DocumentId id) async =>
              _TestDocument('synthetic', id: id, width: 800, height: 1000),
        ),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();

      await _chooseLocalFileImport(tester);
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

      await tester.tap(find.byTooltip('添加笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('画面笔记'));
      await tester.pumpAndSettle();
      await tester.pump();
      final canvasBeforeNote = tester.widget<AnnotationCanvas>(
        find.byType(AnnotationCanvas).first,
      );
      // Both capability branches now use the same draft and side editor. Reset
      // before rendering: native platform views themselves belong to host tests.
      CNNativeGlass.available = nativeEditor;
      try {
        canvasBeforeNote.onRegionCreated!(NormalizedRect(.2, .2, .7, .65));
      } finally {
        CNNativeGlass.available = false;
      }
      await tester.pump();
      expect(find.byKey(const ValueKey('note-body')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNotNull,
        reason: 'A picture collection can be saved without a body',
      );
      expect(
        annotationStore.forDocument(catalog.entries.single.document.id),
        isEmpty,
      );
      await tester.enterText(
        find.byKey(const ValueKey('note-body')),
        'Character reveal',
      );
      await tester.enterText(find.byKey(const ValueKey('note-tags')), '表情, 构图');
      // Let the import snackbar clear before using the bottom editor actions.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('取消'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-body')))
            .controller!
            .text,
        'Character reveal',
      );
      expect(
        annotationStore.forDocument(catalog.entries.single.document.id),
        isEmpty,
      );
      // Start the save in real async time as well: its file and isolate
      // continuations must not remain scheduled on the widget fake clock.
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, '保存'));
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (annotationStore
                .forDocument(catalog.entries.single.document.id)
                .isEmpty &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pumpAndSettle();

      final saved = annotationStore.forPublication(
        catalog.entries.single.publication.id.value,
      );
      expect(saved, hasLength(1));
      expect(saved.single.body, 'Character reveal');
      expect(saved.single.pageIndex, 0);
      expect(saved.single.region, isNotNull);
      expect(saved.single.pageId, const PageId('test-page-1'));
      expect(saved.single.kind, AnnotationKind.region);
      expect(saved.single.tags, ['构图', '表情']);
      expect(
        saved.single.region!.toJson(),
        NormalizedRect(.2, .2, .7, .65).toJson(),
      );
      expect(
        SqliteAnnotationStore(
          database,
        ).forDocument(saved.single.documentId).single.toJson(),
        saved.single.toJson(),
      );

      expect(
        Directory(
          '${attachmentRoot.path}/note-attachments',
        ).listSync().whereType<Directory>(),
        hasLength(1),
      );

      final savedAttachment = Directory(
        '${attachmentRoot.path}/note-attachments',
      ).listSync().whereType<Directory>().single;
      final crop = img.decodePng(
        File('${savedAttachment.path}/image.png').readAsBytesSync(),
      )!;
      expect(crop.width, 400);
      expect(crop.height, 450);
      expect(
        File('${savedAttachment.path}/source.json').readAsStringSync(),
        contains('test-page-1'),
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('notes').first);
      await tester.pump();
      // Reopening can read the attachment metadata before pushing the reader.
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(ListTile, 'notes'));
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (find.byType(ComicReaderScreen).evaluate().isEmpty &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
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
}

Future<void> _chooseLocalFileImport(WidgetTester tester) async {
  await tester.runAsync(() => tester.tap(find.byTooltip('导入漫画')));
  await tester.pumpAndSettle();
  await tester.runAsync(() => tester.tap(find.text('导入本地文件…')));
}

Future<void> _pumpImportUntil(
  WidgetTester tester,
  bool Function() ready,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
  expect(
    ready(),
    isTrue,
    reason: tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data)
        .whereType<String>()
        .join(' · '),
  );
}

Future<void> _pumpReaderVolume(WidgetTester tester, String title) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (find.text(title).evaluate().isNotEmpty) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Reader did not open $title');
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
