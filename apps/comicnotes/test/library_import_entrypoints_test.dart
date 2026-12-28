import 'dart:io';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/app/ipad_comicnotes_app.dart';
import 'package:comicnotes/features/catalogs/online_catalog_screen.dart';
import 'package:comicnotes/features/catalogs/online_catalog_service.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_account.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_api.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/folders/folder_settings_scope.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/library/local_import_dialog.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixtures/library_navigation.dart';
import 'online_catalog_test_fixture.dart';
import 'remote_fixture.dart';
import 'support/cloud_fixtures.dart';

class _LibraryAccountApi extends Fake implements CloudApi {
  @override
  String get origin => 'https://account.example.invalid';

  @override
  Future<CloudOptions> loadOptions() async =>
      (emailEnabled: false, inviteRequired: true);

  @override
  Future<CloudSession> signIn(String username, String password) async => (
    accountId: '0dfb5072-7f30-436d-a886-b38c3780e5aa',
    username: username,
    token: 'a' * 64,
    expiresAt: DateTime.now()
        .add(const Duration(days: 1))
        .millisecondsSinceEpoch,
  );

  @override
  void close() {}
}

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
    'home sidebar opens online comics with all built-in website entries',
    (tester) async {
      _view(tester);
      const work = WebFavorite(
        source: 'retired',
        sourceName: '示例书源',
        comic: 'book',
        title: '收藏的作品',
      );
      final storePath = p.join(temporary.path, 'web-comics.sqlite');
      final saved = WebComicStore(storePath);
      try {
        saved.favorites.save(work);
        saved.remember(
          work.source,
          work.comic,
          'c',
          work.title,
          '第一话',
          'v1',
          6,
        );
      } finally {
        saved.close();
      }
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          documentsDirectory: p.join(temporary.path, 'documents'),
        ),
      );
      await tester.pumpAndSettle();
      await tapLibrarySidebar(tester, '在线漫画');
      await tester.pumpAndSettle();
      expect(find.text('拷贝漫画（国内）'), findsOneWidget);
      expect(find.text('拷贝漫画（海外）'), findsOneWidget);
      expect(find.text('包子漫画'), findsOneWidget);
      expect(find.text('コミックエッセイ劇場'), findsOneWidget);
      expect(find.text('ツイ４（星海社）'), findsOneWidget);
      expect(find.text('MangaDex'), findsOneWidget);
      expect(find.text('导入书源'), findsOneWidget);
      await tester.tap(find.byTooltip('打开作品链接'));
      await tester.pumpAndSettle();
      final open = find.widgetWithText(FilledButton, '打开');
      await tester.enterText(
        find.byType(TextField),
        'https://www.baozimh.com.example.org/comic/other',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(open).onPressed, isNull);
      await tester.enterText(
        find.byType(TextField),
        'https://www.baozimh.com/comic/yuanzun-weitianchuanmei_q3py2w',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(open).onPressed, isNotNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('拷贝漫画'), findsNothing);
      await tapLibrarySidebar(tester, '在线收藏');
      await tester.pumpAndSettle();
      expect(find.text('收藏的作品'), findsOneWidget);
      expect(
        find.textContaining('示例书源 · 第一话 · 第 7 页 · 需重新导入书源'),
        findsOneWidget,
      );
      expect(find.text('包子漫画'), findsNothing);
      expect(find.byTooltip('在线续读'), findsNothing);
      await tester.tap(find.byTooltip('取消收藏'));
      await tester.pumpAndSettle();
      expect(find.text('还没有在线收藏'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final reopened = WebComicStore(storePath);
      try {
        expect(reopened.favorites.contains(work), isFalse);
        expect(reopened.history().single.page, 6);
      } finally {
        reopened.close();
      }
    },
  );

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
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      expect(find.byTooltip('添加漫画'), findsNothing);
      expect(find.byTooltip('导入漫画'), findsOneWidget);
      await tester.tap(find.byTooltip('导入漫画'));
      await tester.pumpAndSettle();
      for (final title in ['导入本地文件…', '导入本地文件夹…', '浏览网盘漫画…', '手动创建条目…']) {
        expect(find.text(title), findsOneWidget);
      }
      final dialog = tester.element(find.text('导入本地文件夹…'));
      expect(
        dialog.getInheritedWidgetOfExactType<FolderSettingsScope>()!.store,
        same(preferences),
      );
      await tester.tap(find.text('浏览网盘漫画…'));
      await tester.pumpAndSettle();
      expect(find.byType(SourcesScreen), findsOneWidget);
      expect(find.text('测试网盘'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'desktop local copy tools do not import or overwrite on launch',
    (tester) async {
      _view(tester);
      final catalog = MemoryLibraryCatalog();
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          documentsDirectory: p.join(temporary.path, 'documents'),
        ),
      );
      await tester.pumpAndSettle();
      for (final title in ['CBR 转为 CBZ', '编辑 Kindle 书目']) {
        if (title == 'CBR 转为 CBZ' &&
            defaultTargetPlatform != TargetPlatform.macOS) {
          continue;
        }
        await tester.tap(find.byTooltip('导入漫画'));
        await tester.pumpAndSettle();
        expect(
          find.text('CBR 转为 CBZ…'),
          defaultTargetPlatform == TargetPlatform.macOS
              ? findsOneWidget
              : findsNothing,
        );
        await tester.tap(find.text('$title…'));
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        expect(find.text('选择文件…'), findsOneWidget);
        expect(find.text('选择输出文件夹并保存…'), findsNothing);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(catalog.entries, isEmpty);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'the named toolbar button and import menu both open the built-in OPDS library',
    (tester) async {
      final phone = defaultTargetPlatform == TargetPlatform.android;
      final touch = phone || defaultTargetPlatform == TargetPlatform.iOS;
      _view(tester, phone ? const Size(375, 830) : const Size(1150, 860));
      final fixture = (await tester.runAsync(CatalogTestFixture.create))!;
      addTearDown(fixture.close);
      fixture.service.attach();
      final account = CloudAccount(
        api: _LibraryAccountApi(),
        progress: cloudTestLibrary(),
        credentials: MemoryLogin(),
      );
      await account.signIn('reader', 'sample-password');
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: fixture.catalog,
          manjianAccount: account,
          androidTablet: phone,
        ),
      );
      await tester.pumpAndSettle();
      final action = find.byKey(const ValueKey('manjian-cloud-library-button'));
      expect(action.hitTestable(), findsOneWidget);
      if (!touch) {
        final symbol = tester.widget<CNSystemSymbol>(
          find.descendant(of: action, matching: find.byType(CNSystemSymbol)),
        );
        expect(symbol.name, 'building.columns.fill');
        expect(symbol.fallback, Icons.account_balance_rounded);
      }
      expect(find.byTooltip('漫笺云端漫画库'), findsOneWidget);
      expect(find.text(touch ? '云书库' : '云端漫画库'), findsOneWidget);
      if (touch) expect(tester.getSize(action), const Size.square(44));
      Future<void> checkBuiltin() async {
        await tester.pumpAndSettle();
        final screen = tester.widget<OnlineCatalogScreen>(
          find.byType(OnlineCatalogScreen),
        );
        expect(screen.builtinCloudOnly, isTrue);
        expect(
          screen.initialConnectionId,
          OnlineCatalogService.builtinCloudConnectionId,
        );
        expect(account.autoSync, isFalse);
        expect(account.autoLibrary, isFalse);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tester.tap(action);
      await checkBuiltin();
      await tester.tap(find.byKey(const ValueKey('library-import-menu')));
      await tester.pumpAndSettle();
      expect(find.text('在线书库（OPDS）…'), findsOneWidget);
      await tester.tap(find.text('漫笺云端漫画库'));
      await checkBuiltin();
      if (!touch) {
        tester.view.physicalSize = const Size(520, 800);
        await tester.pumpAndSettle();
        expect(find.text('云书库').hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'the built-in library waits for a successful login and leaves sync off',
    (tester) async {
      _view(tester);
      final fixture = (await tester.runAsync(CatalogTestFixture.create))!;
      addTearDown(fixture.close);
      fixture.service.attach();
      final account = CloudAccount(
        api: _LibraryAccountApi(),
        progress: cloudTestLibrary(),
        credentials: MemoryLogin(),
      );
      await tester.pumpWidget(
        ComicNotesApp(catalog: fixture.catalog, manjianAccount: account),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('云端漫画库'));
      await tester.pumpAndSettle();
      expect(find.text('登录'), findsWidgets);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(OnlineCatalogScreen), findsNothing);
      expect(fixture.service.store.connections, isEmpty);
      expect(account.signedIn, isFalse);
      await tester.tap(find.text('云端漫画库'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'reader');
      await tester.enterText(find.byType(TextField).last, 'sample-password');
      await tester.tap(find.widgetWithText(FilledButton, '登录'));
      await tester.pumpAndSettle();
      expect(account.signedIn, isTrue);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OnlineCatalogScreen>(find.byType(OnlineCatalogScreen))
            .builtinCloudOnly,
        isTrue,
      );
      expect(account.autoSync, isFalse);
      expect(account.autoLibrary, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('the import menu opens OPDS without a cloud account', (
    tester,
  ) async {
    _view(tester);
    final fixture = (await tester.runAsync(CatalogTestFixture.create))!;
    addTearDown(fixture.close);
    fixture.service.attach();
    await tester.pumpWidget(ComicNotesApp(catalog: fixture.catalog));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('导入漫画'));
    await tester.pumpAndSettle();
    expect(find.text('漫笺云端漫画库'), findsNothing);
    await tester.tap(find.text('在线书库（OPDS）…'));
    await tester.pumpAndSettle();
    expect(find.byType(OnlineCatalogScreen), findsOneWidget);
    expect(find.text('添加第一个连接'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(OnlineCatalogScreen), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      await tapLibrarySidebar(tester, '漫画');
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

  for (final (route, useFolder, chooseOriginal) in [
    ('file', false, true),
    ('folder', true, true),
    ('copy by default', false, false),
  ]) {
    testWidgets(
      'Apple local import honors the selected mode for $route',
      (tester) async {
        _view(tester, const Size(820, 1000));
        final folder = Directory(p.join(temporary.path, '漫画原件'));
        final managed = Directory(p.join(temporary.path, '受管文件'));
        final files = [
          File(p.join(folder.path, '风之谷 第1卷.cbz')),
          if (useFolder) File(p.join(folder.path, '风之谷 第2卷.cbz')),
        ];
        await tester.runAsync(() async {
          await folder.create();
          final archive = remoteArchive(count: 1);
          for (final file in files) {
            await file.writeAsBytes(archive);
          }
        });

        final originals = <String, String>{};
        final opened = <String>[];
        final openFiles = <String, File>{};
        final readLeases = <String>{};
        final closed = <String>[];
        final released = <String>[];
        final copied = <String>[];
        const selectionLease = '原件选择';
        final mac = defaultTargetPlatform == TargetPlatform.macOS;
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'ready':
              return <Object>[];
            case 'pickFiles':
            case 'pickFolder':
              expect(call.method, useFolder ? 'pickFolder' : 'pickFiles');
              return {
                'paths': [useFolder ? folder.path : files.single.path],
                'lease': selectionLease,
                'canReference': true,
              };
            case 'listDirectory':
              expect(call.arguments, folder.path);
              return [
                for (final file in files)
                  {'path': file.path, 'directory': false},
              ];
            case 'release':
              released.add(call.arguments as String);
              return null;
            case 'bookmarkImportFolder':
              expect(mac && useFolder, isTrue);
              expect(call.arguments, selectionLease);
              expect(released, isEmpty);
              return Uint8List.fromList([1, 2, 3]);
            case 'createOriginalReference':
              final args = call.arguments as Map;
              expect(args['lease'], selectionLease);
              expect(released, isEmpty);
              final path = args['path'] as String;
              final index = files.indexWhere((file) => file.path == path);
              expect(index, greaterThanOrEqualTo(0));
              final locator =
                  '${mac ? 'macos' : 'ios'}-bookmark:00000000-0000-4000-8000-00000000000$index';
              originals[locator] = path;
              return locator;
            case 'openOriginalReference':
              final locator = call.arguments as String;
              final file = File(originals[locator]!);
              opened.add(locator);
              final lease = '读取 ${opened.length}';
              openFiles[lease] = file;
              return {
                'path': file.path,
                'lease': lease,
                'size': await file.length(),
              };
            case 'readOriginalReference':
              final args = call.arguments as Map;
              final lease = args['lease'] as String;
              final file = openFiles[lease]!;
              readLeases.add(lease);
              final handle = await file.open();
              try {
                await handle.setPosition(args['offset'] as int);
                return await handle.read(args['length'] as int);
              } finally {
                await handle.close();
              }
            case 'closeOriginalReference':
              final lease = call.arguments as String;
              expect(openFiles.remove(lease), isNotNull);
              closed.add(lease);
              return null;
            case 'copyFile':
              final args = call.arguments as Map;
              final source = args['source'] as String;
              copied.add(source);
              await File(source).copy(args['target'] as String);
              return null;
            default:
              return null;
          }
        });

        final catalog = MemoryLibraryCatalog();
        await tester.pumpWidget(
          ComicNotesApp(catalog: catalog, documentsDirectory: managed.path),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('导入漫画'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(useFolder ? '导入本地文件夹…' : '导入本地文件…'));
        await _until(
          tester,
          () =>
              find.text('直接读取原文件').evaluate().isNotEmpty &&
              (!useFolder || find.text('扫描完成 · 2 本漫画').evaluate().isNotEmpty),
        );
        expect(find.text('保存一份本机副本，可离线阅读。'), findsOneWidget);
        if (chooseOriginal) {
          await tester.tap(find.text('直接读取原文件'));
          await tester.pumpAndSettle();
          expect(
            find.text(
              mac
                  ? '引用原文件，无需复制。若移动、改名或失去访问权限，可重新关联同一版本。'
                  : '使用原位置。离线阅读取决于原文件是否已下载。',
            ),
            findsOneWidget,
          );
        }
        await tester.runAsync(
          () => tester.tap(find.text(useFolder ? '导入所选 2 本' : '导入')),
        );
        if (useFolder) {
          await _until(
            tester,
            () => find.text('本轮完成 · 已导入 2 本 · 失败 0 次').evaluate().isNotEmpty,
          );
          await tester.tap(find.text('完成'));
        }
        await _until(tester, () => released.isNotEmpty);
        expect(catalog.entries, hasLength(files.length));
        expect(released, [selectionLease]);
        if (chooseOriginal) {
          expect(copied, isEmpty);
          expect(await tester.runAsync(managed.exists), isFalse);
          expect(
            originals.values,
            unorderedEquals(files.map((file) => file.path)),
          );
          expect(opened, unorderedEquals(originals.keys));
          expect(closed, hasLength(files.length));
          expect(readLeases, unorderedEquals(closed));
          expect(openFiles, isEmpty);
          expect(
            catalog.entries.map((entry) => entry.replica!.location),
            unorderedEquals(originals.keys),
          );
        } else {
          expect(originals, isEmpty);
          expect(readLeases, isEmpty);
          expect(copied, [files.single.path]);
          expect(
            p.isWithin(managed.path, catalog.entries.single.replica!.location),
            isTrue,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }),
    );
  }

  testWidgets(
    'Windows rescan remembers reference mode after restart and lists only new imports',
    (tester) async {
      _view(tester, const Size(1050, 850));
      final folder = Directory(p.join(temporary.path, 'originals'));
      final managed = Directory(p.join(temporary.path, 'documents'));
      final first = File(p.join(folder.path, '测试漫画 第1卷.cbz'));
      final second = File(p.join(folder.path, '测试漫画 第2卷.cbz'));
      var releaseCount = 0;
      nativeFiles(folder: folder.path, onRelease: () => releaseCount++);
      await tester.runAsync(() async {
        await folder.create();
        await first.writeAsBytes(remoteArchive(count: 1));
      });
      final catalog = MemoryLibraryCatalog();

      Future<void> startApp() async {
        await tester.pumpWidget(
          ComicNotesApp(catalog: catalog, documentsDirectory: managed.path),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('导入漫画'));
        await tester.pumpAndSettle();
      }

      await startApp();
      await tester.tap(find.text('导入本地文件夹…'));
      await _until(
        tester,
        () => find.text('扫描完成 · 1 本漫画').evaluate().isNotEmpty,
      );
      expect(find.text('保存一份本机副本，可离线阅读。'), findsOneWidget);
      await tester.tap(find.text('直接读取原文件'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => tester.tap(find.text('导入所选 1 本')));
      await _until(
        tester,
        () => find.text('本轮完成 · 已导入 1 本 · 失败 0 次').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('完成'));
      await _until(tester, () => releaseCount == 1);
      final recorded = catalog.entries.single;
      expect(recorded.replica?.kind, DocumentReplicaKind.local);
      expect(recorded.replica?.location, first.path);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() => second.writeAsBytes(remoteArchive(count: 2)));

      await startApp();
      await tester.tap(find.text('重新扫描上次导入的文件夹…'));
      await _until(
        tester,
        () => find.text('扫描完成 · 2 本漫画').evaluate().isNotEmpty,
      );
      expect(find.text('重新扫描导入文件夹'), findsOneWidget);
      expect(find.text('1 本已在书库中，将自动跳过'), findsOneWidget);
      expect(find.text('引用原文件，无需复制。若移动、改名或失去访问权限，可重新关联同一版本。'), findsOneWidget);
      await tester.runAsync(() => tester.tap(find.text('导入所选 1 本')));
      await _until(
        tester,
        () => find.text('本轮完成 · 已导入 1 本 · 失败 0 次').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(catalog.entries, hasLength(2));
      expect(catalog.browseDocument(recorded.document.id), isNotNull);
      expect(
        catalog.entries.map((entry) => entry.replica!.location),
        unorderedEquals([first.path, second.path]),
      );
      expect(await tester.runAsync(managed.exists), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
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
      await tapLibrarySidebar(tester, '漫画');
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
      addTearDown(() async {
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
        deps.contentSearch?.dispose();
        await deps.personalData?.store.dispose();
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
      await tester.tap(find.text('浏览网盘漫画…'));
      await tester.pumpAndSettle();
      expect(find.byType(SourcesScreen), findsOneWidget);
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('media-poster-${entry.series.id.value}')),
      );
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
