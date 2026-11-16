import 'dart:io';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/app/ipad_comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/folders/folder_settings_scope.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/library/local_import_dialog.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'remote_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  const channel = MethodChannel('comicnotes/file-access');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void nativeFiles({String? folder, VoidCallback? onRelease}) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'ready':
          return <Object>[];
        case 'pickFolder':
          return folder == null
              ? null
              : {
                  'paths': [folder],
                  'lease': 'folder-lease',
                };
        case 'listDirectory':
          final items = await Directory(
            call.arguments as String,
          ).list(followLinks: false).toList();
          return [
            for (final item in items)
              if (item is! Link)
                {'path': item.path, 'directory': item is Directory},
          ];
        case 'copyFile':
          await File(
            call.arguments['source'] as String,
          ).copy(call.arguments['target'] as String);
          return null;
        case 'release':
          onRelease?.call();
          return null;
        default:
          return null;
      }
    });
  }

  setUp(() {
    temporary = Directory.systemTemp.createTempSync(
      'manjian-import-entrypoints-',
    );
    nativeFiles();
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    temporary.deleteSync(recursive: true);
  });

  testWidgets(
    'window import menu offers every route without a duplicate library action',
    (tester) async {
      _view(tester);
      final catalog = MemoryLibraryCatalog();
      final preferences = ReaderPreferencesStore();
      final remote = RemoteFixture(remoteArchive(count: 1));
      final sources = SourcesController(
        registry: SourceRegistry([remote]),
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        ),
        describeSources: () => [
          BrowseSourceInfo(
            remote.id,
            '测试网盘',
            SourceLocator('opaque-root'),
            '',
            providerId: 'quark',
            accountId: 'account-a',
          ),
        ],
      );
      addTearDown(sources.dispose);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          sources: sources,
          readerPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('添加漫画'), findsNothing);
      expect(find.byTooltip('导入漫画'), findsOneWidget);
      await tester.tap(find.byTooltip('导入漫画'));
      await tester.pumpAndSettle();
      for (final title in ['导入本地文件…', '导入本地文件夹…', '从网盘添加…', '手动创建条目…']) {
        expect(find.text(title), findsOneWidget);
      }
      final dialog = tester.element(find.text('导入本地文件夹…'));
      expect(
        dialog.getInheritedWidgetOfExactType<FolderSettingsScope>()!.store,
        same(preferences),
      );
      await tester.tap(find.text('从网盘添加…'));
      await tester.pumpAndSettle();
      expect(find.byType(SourcesScreen), findsOneWidget);
      expect(find.text('测试网盘'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local folder route imports recognized volumes and keeps parent presets',
    (tester) async {
      _view(tester);
      final folder = Directory(p.join(temporary.path, '风之谷'));
      final edition = Directory(p.join(folder.path, '日版', 'CBZ'));
      await tester.runAsync(() async {
        await edition.create(recursive: true);
        final archive = remoteArchive(count: 1);
        await File(p.join(edition.path, '01.cbz')).writeAsBytes(archive);
        await File(p.join(edition.path, '02.cbz')).writeAsBytes(archive);
      });
      var releases = 0;
      nativeFiles(folder: folder.path, onRelease: () => releases++);
      final catalog = MemoryLibraryCatalog();
      final preferences = ReaderPreferencesStore();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          documentsDirectory: p.join(temporary.path, 'managed'),
          readerPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('导入漫画'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入本地文件夹…'));
      await _until(
        tester,
        () => find.text('扫描完成 · 2 本漫画').evaluate().isNotEmpty,
      );
      expect(find.textContaining('风之谷 · 日版 · 第 1 卷'), findsOneWidget);
      expect(find.textContaining('风之谷 · 日版 · 第 2 卷'), findsOneWidget);
      await tester.tap(find.text('文件夹设置…'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('folder-reading-preset'));
      expect(
        tester
            .element(field)
            .getInheritedWidgetOfExactType<FolderSettingsScope>()!
            .store,
        same(preferences),
      );
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text('条漫 · 纵向连续').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => tester.tap(find.text('导入所选 2 本')));
      await _until(
        tester,
        () => find.text('本轮完成 · 已导入 2 本 · 失败 0 次').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('完成'));
      await _until(tester, () => releases == 1);
      expect(catalog.seriesSummaries, hasLength(1));
      expect(catalog.seriesSummaries.single.series.title, '风之谷');
      expect(catalog.entries.map((entry) => entry.publication.title), [
        '日版 · 第 1 卷',
        '日版 · 第 2 卷',
      ]);
      for (final entry in catalog.entries) {
        expect(preferences.folderForEntry(entry)!.locator, edition.path);
        expect(
          preferences
              .forSeries(
                entry.series.id.value,
                documentId: entry.document.id.value,
              )
              .layout,
          'continuous',
        );
      }
      final series = catalog.seriesSummaries.single.series.id.value;
      preferences.save(
        series,
        const ReaderPreferences(direction: 'rightToLeft'),
      );
      expect(
        preferences
            .forSeries(
              series,
              documentId: catalog.entries.first.document.id.value,
            )
            .direction,
        'rightToLeft',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('native folder access failure leaves a closable review dialog', (
    tester,
  ) async {
    _view(tester);
    final importer = LocalComicImporter(
      catalog: MemoryLibraryCatalog(),
      directory: temporary.path,
      listDirectory: (_) async => throw PlatformException(code: 'readFailed'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLocalImportDialog(
                context,
                importer: importer,
                folder: temporary.path,
              ),
              child: const Text('扫描'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('扫描'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法读取目录'), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);
    expect(find.text('停止'), findsNothing);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('导入本地文件夹'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'desktop series and volume remarks are reachable from the real library',
    (tester) async {
      _view(tester);
      final entry = _entry();
      final catalog = MemoryLibraryCatalog([entry]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ComicCover).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('添加备注'));
      await tester.tap(find.byTooltip('添加备注'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('library-remark-field')),
        '系列待补第二卷',
      );
      await tester.tap(find.text('保存备注'));
      await tester.pumpAndSettle();
      expect(
        catalog.remarkFor(LibraryRemarkTarget.series(entry.series.id)),
        '系列待补第二卷',
      );
      final volume = find.byType(ListTile).last;
      await tester.ensureVisible(volume);
      await tester.longPress(volume);
      await tester.pumpAndSettle();
      await tester.tap(find.text('整理卷册…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卷册备注…'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('library-remark-field')),
        '本卷缺第 4 页',
      );
      await tester.tap(find.text('保存备注'));
      await tester.pumpAndSettle();
      expect(
        catalog.remarkFor(
          LibraryRemarkTarget.publication(entry.publication.id),
        ),
        '本卷缺第 4 页',
      );
      expect(
        catalog.remarkFor(LibraryRemarkTarget.series(entry.series.id)),
        '系列待补第二卷',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'iPad plus, remarks and old-local-folder settings stay visible across routes',
    (tester) async {
      _view(tester, const Size(820, 1000));
      final deps = (await tester.runAsync(
        () => openAppDependencies(isolatedTestDirectory: temporary),
      ))!;
      deps.preparations.setWindowHidden(true);
      deps.nutstoreSync.setPollingPaused(true);
      addTearDown(() {
        deps.sources.dispose();
        deps.downloadQueue.dispose();
        deps.preparations.dispose();
        deps.readingProgressSync.dispose();
        deps.nutstoreSync.dispose();
        deps.baiduImportUpload.dispose();
        deps.accounts.dispose();
        deps.agentSettings.dispose();
        deps.readingStatistics.dispose();
        deps.personalReviews.dispose();
        deps.appPreferences.dispose();
        deps.readerPreferences.dispose();
        deps.database.dispose();
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });
      final path = p.join(temporary.path, '原目录', '作品', '01.cbz');
      final entry = _entry(origin: path);
      deps.catalog.add(entry);
      await tester.pumpWidget(IPadComicNotesApp(dependencies: deps));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('导入漫画'));
      await tester.pumpAndSettle();
      expect(find.text('导入本地文件…'), findsOneWidget);
      expect(find.text('导入本地文件夹…'), findsOneWidget);
      expect(find.text('手动创建条目…'), findsOneWidget);
      await tester.tap(find.text('从网盘添加…'));
      await tester.pumpAndSettle();
      expect(find.byType(SourcesScreen), findsOneWidget);
      await tester.tap(find.widgetWithText(CNSidebarItem, '全部'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.series.title).hitTestable());
      await tester.pumpAndSettle();
      final addRemark = find.byTooltip('添加备注');
      await tester.ensureVisible(addRemark);
      await tester.tap(addRemark);
      await tester.pumpAndSettle();
      final remarkField = find.byKey(const ValueKey('library-remark-field'));
      final scope = tester
          .element(remarkField)
          .getInheritedWidgetOfExactType<FolderSettingsScope>()!;
      await tester.enterText(remarkField, 'iPad 系列记录');
      await tester.tap(find.text('保存备注'));
      await tester.pumpAndSettle();
      expect(
        (deps.catalog as LibraryRemarksStore).remarkFor(
          LibraryRemarkTarget.series(entry.series.id),
        ),
        'iPad 系列记录',
      );
      final volume = find.byType(ListTile).last;
      await tester.ensureVisible(volume);
      await tester.longPress(volume);
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理副本…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('所属文件夹设置…'));
      await tester.pumpAndSettle();
      expect(find.text(p.dirname(path)), findsOneWidget);
      expect(scope.store.folderForEntry(entry)!.locator, p.dirname(path));
      expect(
        tester
            .element(find.byKey(const ValueKey('folder-reading-preset')))
            .getInheritedWidgetOfExactType<FolderSettingsScope>()!
            .store,
        same(scope.store),
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}

void _view(WidgetTester tester, [Size size = const Size(1150, 1000)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _until(WidgetTester tester, bool Function() complete) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 300; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
      if (complete()) return;
    }
    fail('Expected asynchronous import state did not appear');
  });
  await tester.pumpAndSettle();
}

LibraryEntry _entry({String? origin}) {
  const seriesId = SeriesId('entrypoints-series');
  return LibraryEntry(
    series: Series(id: seriesId, title: '入口验证作品'),
    publication: const Publication(
      id: PublicationId('entrypoints-volume'),
      seriesId: seriesId,
      title: '第 1 卷',
      number: 1,
    ),
    document: Document(
      id: const DocumentId('entrypoints-document'),
      format: DocumentFormat.cbz,
      pageCount: 2,
    ),
    originLocations: [?origin],
  );
}
