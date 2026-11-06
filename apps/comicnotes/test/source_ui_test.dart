import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/app/app_dependencies.dart' show validatePageImage;
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:sqlite3/sqlite3.dart';
import 'remote_fixture.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';

Future<void> pumpReal(WidgetTester tester) async {
  // Finish genuine image-engine work, not a fake-clock spinner wait.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 150)),
  );
  await tester.pump();
  final images = tester.elementList(find.byType(Image)).toList();
  await tester.runAsync(() async {
    for (final element in images) {
      Object? error;
      await precacheImage(
        (element.widget as Image).image,
        element,
        onError: (e, _) => error = e,
      ).timeout(const Duration(seconds: 5));
      if (error != null) throw StateError('Image failed to decode');
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'D01 distinguishes restoring, no account and unavailable account without opening files',
    (tester) async {
      final remote = RemoteFixture(remoteArchive(count: 1));
      final registry = SourceRegistry();
      final catalog = MemoryLibraryCatalog();
      var restoring = true;
      final status = ValueNotifier<int>(0);
      final descriptors = <BrowseSourceInfo>[];
      final sources = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        ),
        describeSources: () => descriptors,
        isRestoring: () => restoring,
        accountChanges: status,
      );
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, sources: sources),
      );
      await tester.tap(find.text('网盘来源'));
      await tester.pumpAndSettle();
      expect(find.text('正在恢复来源，请稍候…'), findsOneWidget);
      restoring = false;
      status.value++;
      await tester.pump();
      expect(find.text('在设置中连接网盘账号后即可浏览漫画。'), findsOneWidget);
      descriptors.add(
        BrowseSourceInfo(
          remote.id,
          'Unavailable',
          SourceLocator('opaque-root'),
          '需要重新授权',
        ),
      );
      status.value++;
      await tester.pump();
      await tester.tap(find.text('Unavailable · 需要重新授权'));
      await tester.pumpAndSettle();
      expect(find.text('需要重新授权'), findsOneWidget);
      expect(remote.opens, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      sources.dispose();
      status.dispose();
    },
  );
  testWidgets('search, select, confirm and report batch import', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final remote = RemoteFixture(remoteArchive(count: 1));
    final root = SourceLocator('opaque-root');
    remote.directories[root] = [
      for (var i = 1; i <= 2; i++)
        SourceEntry(
          locator: SourceLocator('file-$i'),
          name: '漫画 第$i卷.cbz',
          kind: SourceEntryKind.file,
        ),
      SourceEntry(
        locator: SourceLocator('pdf'),
        name: '说明.pdf',
        kind: SourceEntryKind.file,
      ),
    ];
    final catalog = MemoryLibraryCatalog();
    final sources = SourcesController(
      registry: SourceRegistry([remote]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      describeSources: () => [
        BrowseSourceInfo(remote.id, 'Synthetic', root, ''),
      ],
    );
    await sources.select(sources.sources.single);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourcesScreen(
            controller: sources,
            onShow: (_) => fail('batch stays in browser'),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '漫画');
    await tester.pump();
    expect(find.text('说明.pdf'), findsNothing);
    await tester.tap(find.text('选择可导入漫画'));
    await tester.pump();
    await tester.tap(find.text('导入所选 2 本'));
    await tester.pumpAndSettle();
    expect(find.text('导入 2 本漫画'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '卷册标题'), findsNothing);
    expect(find.text('漫画 · 第 1 卷'), findsOneWidget);
    expect(find.textContaining('原文件：漫画 第1卷.cbz'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, '新系列标题'), '自选系列');
    await tester.pump();
    expect(find.text('自选系列 · 第 1 卷'), findsOneWidget);
    await tester.tap(find.text('加入书库'));
    await tester.pumpAndSettle();
    expect(find.text('导入结果'), findsOneWidget);
    expect(find.textContaining('新增 2 本'), findsOneWidget);
    expect(find.textContaining('自选系列 · 第 1 卷'), findsOneWidget);
    expect(catalog.seriesSummaries.single.series.title, '自选系列');
    expect(catalog.entries, hasLength(2));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('导入所选 2 本'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    sources.dispose();
  });

  testWidgets('imports a remote folder and its subfolders from the browser', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final root = SourceLocator('opaque-root');
    final nested = SourceEntry(
      locator: SourceLocator('nested-folder'),
      name: '特典',
      kind: SourceEntryKind.directory,
    );
    final first = SourceEntry(
      locator: SourceLocator('first-volume'),
      name: '01.cbz',
      kind: SourceEntryKind.file,
    );
    final second = SourceEntry(
      locator: SourceLocator('second-volume'),
      name: '02.CBZ',
      kind: SourceEntryKind.file,
    );
    final unsupported = SourceEntry(
      locator: SourceLocator('readme'),
      name: '说明.txt',
      kind: SourceEntryKind.file,
    );
    final remote = RemoteFixture(remoteArchive(count: 2));
    remote.directories[childDirectory.locator] = [first, nested, unsupported];
    remote.directories[nested.locator] = [first, second];
    final catalog = MemoryLibraryCatalog();
    final registry = SourceRegistry([remote]);
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: checkImage,
    );
    final saved = (await importer.execute(
      binding: SourceBinding(registry, remote),
      entry: first,
      title: '原卷册',
      newSeriesTitle: '原系列',
      cancellation: CancellationController().token,
    )).entry;
    final pageId = catalog.pagesForDocument(saved.document.id).last.id;
    catalog.updateProgress(
      DocumentProgress(
        documentId: saved.document.id,
        pageId: pageId,
        pageIndex: 1,
        updatedAt: DateTime.utc(2026),
      ),
    );
    final sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: importer,
      deferredImport: true,
      describeSources: () => [
        BrowseSourceInfo(remote.id, 'Synthetic', root, ''),
      ],
    );
    await sources.select(sources.sources.single);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourcesScreen(
            controller: sources,
            onShow: (_) => fail('folder import stays in browser'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('导入文件夹'));
    await tester.pumpAndSettle();
    expect(sources.path.single.locator, root);
    expect(remote.listed, [root, childDirectory.locator, nested.locator]);
    expect(find.text('导入 2 本漫画'), findsOneWidget);
    expect(find.textContaining('原文件：02.CBZ'), findsOneWidget);
    expect(find.textContaining('说明.txt'), findsNothing);
    expect(catalog.entries, hasLength(1));
    await tester.enterText(find.widgetWithText(TextFormField, '新系列标题'), '自选系列');
    await tester.pump();
    expect(find.text('自选系列 · 第 2 卷'), findsOneWidget);
    await tester.tap(find.text('加入书库'));
    await tester.pumpAndSettle();
    expect(find.text('导入结果'), findsOneWidget);
    expect(find.textContaining('新增 1 本，已在资料库 1 本'), findsOneWidget);
    expect(catalog.entries, hasLength(2));
    final existing = catalog.findRemote(remote.id, first.locator)!;
    expect(existing.document.id, saved.document.id);
    expect(existing.series.id, saved.series.id);
    expect(existing.progress?.pageId, pageId);
    final added = catalog.findRemote(remote.id, second.locator)!;
    expect(added.series.title, '自选系列');
    expect(added.publication.number, 2);
    expect(catalog.findRemote(remote.id, unsupported.locator), isNull);
    expect(remote.opens, 1);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(childDirectory.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入当前文件夹'));
    await tester.pumpAndSettle();
    expect(find.text('导入 2 本漫画'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(catalog.entries, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    sources.dispose();
  });

  testWidgets(
    'D02 long names resize safely and Escape cancels add confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final remote = RemoteFixture(remoteArchive(count: 1));
      final longName = '${List.filled(12, 'Long title ').join()}.cbz';
      remote.directories[SourceLocator('opaque-root')] = [
        SourceEntry(
          locator: candidate.locator,
          name: longName,
          kind: SourceEntryKind.file,
        ),
      ];
      final catalog = MemoryLibraryCatalog(),
          registry = SourceRegistry([remote]);
      final sources = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        ),
        describeSources: () => [
          BrowseSourceInfo(
            remote.id,
            'Synthetic',
            SourceLocator('opaque-root'),
            'configured',
          ),
        ],
      );
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, sources: sources),
      );
      await tester.tap(find.text('网盘来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic · 可浏览'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(760, 700);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('加入资料库'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('加入书库'), findsNothing);
      expect(catalog.entries, isEmpty);
      expect(remote.opens, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      sources.dispose();
    },
  );

  testWidgets(
    'D01 D14 D15 D17 production browse-confirm-add-reader-note and SQLite restart',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('comicnotes-ui-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final dbPath = '${dir.path}/library.sqlite';
      var db = sqlite3.open(dbPath);
      var catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 3));
      var session = SourceSession();
      var registry = SourceRegistry([SessionStorageSource(remote, session)]);
      SourcesController controller() => SourcesController(
        registry: registry,
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: validatePageImage,
          cacheBlockSize: 32768,
        ),
        describeSources: () => [
          BrowseSourceInfo(
            remote.id,
            'Synthetic',
            SourceLocator('opaque-root'),
            '已断开',
          ),
        ],
      );
      var sources = controller();
      Future<ComicDocument> open(DocumentId id) {
        final store = SqliteDocumentStore(db);
        return OpenDocumentUseCase(
          documents: store,
          replicas: store,
          pageMaps: catalog,
          sources: registry,
        ).execute(id);
      }

      Widget app() => ComicNotesApp(
        catalog: catalog,
        annotationStore: SqliteAnnotationStore(db),
        sources: sources,
        openDocument: open,
      );
      await tester.pumpWidget(app());
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('网盘来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic · 可浏览'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Folder'));
      await tester.pumpAndSettle();
      expect(catalog.entries, isEmpty);
      expect(remote.opens, 0);
      await tester.tap(find.text('Volume.cbz'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, '新系列标题'),
        'Remote Series',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, '卷册标题'),
        'Remote Volume',
      );
      await tester.tap(find.text('加入书库'));
      await tester.pump();
      await pumpReal(tester);
      expect(catalog.entries, hasLength(1));
      expect(find.text('Remote Series'), findsWidgets);
      expect(find.widgetWithText(ListTile, 'Remote Volume'), findsOneWidget);
      final entry = catalog.entries.single;
      expect(entry.progress, isNull);
      await tester.tap(find.widgetWithText(ListTile, 'Remote Volume'));
      await tester.pump();
      await pumpReal(tester);
      expect(find.byType(ComicReaderScreen), findsOneWidget);
      await tester.tap(find.byTooltip('下一页'));
      await pumpReal(tester);
      expect(
        catalog.entries.single.progress!.pageId,
        entry.documentPages[1].id,
      );
      await tester.tap(find.byTooltip('添加笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('画面笔记'));
      await tester.pumpAndSettle();
      await pumpReal(tester);
      final canvas = find.byType(AnnotationCanvas).hitTestable().first;
      final rect = tester.getRect(canvas);
      expect(rect.width, greaterThan(0));
      final gesture = await tester.startGesture(
        rect.topLeft + Offset(rect.width * .2, rect.height * .2),
      );
      await gesture.moveTo(
        rect.topLeft + Offset(rect.width * .4, rect.height * .4),
      );
      await gesture.moveTo(
        rect.topLeft + Offset(rect.width * .7, rect.height * .7),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('note-body')),
        'Remote note',
      );
      await tester.enterText(find.byKey(const ValueKey('note-tags')), '远程, 构图');
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, '保存'));
        await Future<void>.delayed(const Duration(milliseconds: 25));
      });
      await pumpReal(tester);
      expect(
        SqliteAnnotationStore(db).forDocument(entry.document.id),
        hasLength(1),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Remote Series'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      sources.dispose();
      session.revoke();
      db.dispose();
      db = sqlite3.open(dbPath);
      catalog = SqliteLibraryCatalog(db);
      session = SourceSession();
      registry = SourceRegistry([SessionStorageSource(remote, session)]);
      sources = controller();
      await tester.pumpWidget(app());
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      // Real SQLite returns different LibraryEntry instances on every query.
      expect(find.text('Remote Series'), findsOneWidget);
      await tester.tap(find.text('Remote Series'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Remote Volume'));
      await tester.pump();
      await pumpReal(tester);
      expect(find.text('2 / 3'), findsOneWidget);
      expect(
        SqliteAnnotationStore(db).forDocument(entry.document.id).single.pageId,
        entry.documentPages[1].id,
      );
      expect(
        SqliteAnnotationStore(db).forDocument(entry.document.id).single.body,
        'Remote note',
      );
      expect(
        SqliteAnnotationStore(db).forDocument(entry.document.id).single.tags,
        ['构图', '远程'],
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      sources.dispose();
      db.dispose();
    },
  );

  testWidgets(
    'D17 SQLite two volumes show one series card and both detail rows',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 1));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final first = await importer.execute(
        binding: SourceBinding(registry, remote),
        entry: candidate,
        title: 'First',
        newSeriesTitle: 'One Series',
        cancellation: CancellationController().token,
      );
      await importer.execute(
        binding: SourceBinding(registry, remote),
        entry: SourceEntry(
          locator: SourceLocator('another'),
          name: 'Same.cbz',
          kind: SourceEntryKind.file,
        ),
        title: 'Second',
        seriesId: first.entry.series.id,
        cancellation: CancellationController().token,
      );
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      expect(find.text('One Series'), findsOneWidget);
      expect(find.text('2 卷 · 未读'), findsOneWidget);
      await tester.tap(find.text('One Series'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'First'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Second'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      db.dispose();
    },
  );

  testWidgets(
    'D13 document completing after launcher context disposal closes exactly once',
    (tester) async {
      final remote = RemoteFixture(remoteArchive(count: 1));
      final registry = SourceRegistry([remote]);
      final catalog = MemoryLibraryCatalog();
      final result =
          await AddRemotePublication(
            catalog: catalog,
            validateFirstPage: checkImage,
          ).execute(
            binding: SourceBinding(registry, remote),
            entry: candidate,
            title: 'V',
            newSeriesTitle: 'S',
            cancellation: CancellationController().token,
          );
      final opened = await const DefaultDocumentFactory().inspect(
        id: result.entry.document.id,
        format: DocumentFormat.cbz,
        source: await remote.openRandomAccess(candidate.locator),
      );
      final pending = Completer<ComicDocument>();
      Future<void>? launching;
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        openDocument: (_) => pending.future,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                launching = launcher.open(context, result.entry.document.id);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpWidget(const SizedBox.shrink());
      pending.complete(opened);
      await tester.pump();
      await launching;
      expect(remote.closes, 2);
      expect(find.byType(ComicReaderScreen), findsNothing);
    },
  );
}
