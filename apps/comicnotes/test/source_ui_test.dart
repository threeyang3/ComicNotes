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
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';

import 'fixtures/library_navigation.dart';
import 'remote_fixture.dart';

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
    'iPhone browses cloud folders and imports single or selected books',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final root = SourceLocator('opaque-root');
      final first = RemoteFixture(remoteArchive(count: 1))
        ..directories[childDirectory.locator] = [
          SourceEntry(
            locator: SourceLocator('volume-1'),
            name: '远行 第1卷.cbz',
            kind: SourceEntryKind.file,
          ),
          SourceEntry(
            locator: SourceLocator('volume-2'),
            name: '远行 第2卷.cbz',
            kind: SourceEntryKind.file,
          ),
        ];
      final other = RemoteFixture(first.bytes, id: const SourceId('account-B'));
      final catalog = MemoryLibraryCatalog();
      final sources = SourcesController(
        registry: SourceRegistry([first, other]),
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        ),
        describeSources: () => [
          BrowseSourceInfo(first.id, '漫画网盘', root, '', providerId: 'baidu'),
          BrowseSourceInfo(other.id, '第二个来源', root, '', providerId: 'webdav'),
        ],
      );
      addTearDown(sources.dispose);
      LibraryEntry? shown;
      var accountOpens = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light().copyWith(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: SourcesScreen(
              controller: sources,
              phone: true,
              onSettings: () => accountOpens++,
              onShow: (entry) => shown = entry,
            ),
          ),
        ),
      );
      expect(find.text('网盘'), findsOneWidget);
      final accountButton = find.byTooltip('管理网盘账号');
      expect(
        find.ancestor(of: accountButton, matching: find.byType(CNGlassCapsule)),
        findsOneWidget,
      );
      expect(
        tester.getSize(accountButton).shortestSide,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(accountButton);
      expect(accountOpens, 1);
      await tester.tap(find.text('漫画网盘'));
      await tester.pumpAndSettle();
      expect(find.text('根目录'), findsOneWidget);

      final importFolder = find.byTooltip('导入文件夹');
      expect(
        tester.getSize(importFolder).shortestSide,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(importFolder);
      await tester.pumpAndSettle();
      expect(find.text('导入 2 本漫画'), findsOneWidget);
      expect(find.textContaining('包含子文件夹'), findsOneWidget);
      await tester.tap(find.byTooltip('取消'));
      await tester.pumpAndSettle();
      expect(catalog.entries, isEmpty);

      await tester.tap(find.text('Folder'));
      await tester.pumpAndSettle();
      expect(find.text('远行 第1卷.cbz'), findsOneWidget);
      await tester.tap(find.text('远行 第1卷.cbz'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextFormField, '卷册标题'));
      tester.view.physicalSize = const Size(667, 375);
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(375, 812);
      tester.view.viewInsets = const FakeViewPadding(bottom: 290);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入书库'));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(shown?.series.title, '远行');
      expect(catalog.entries, hasLength(1));
      expect(find.textContaining('已入库'), findsOneWidget);

      await tester.tap(find.text('选择'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择 远行 第2卷.cbz'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入所选 1 本'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入书库'));
      await tester.pumpAndSettle();
      expect(find.textContaining('新增 1 本'), findsOneWidget);
      expect(catalog.entries, hasLength(2));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('上一级'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换网盘'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第二个来源'));
      await tester.pumpAndSettle();
      expect(sources.selected, other.id);
      expect(other.listed, [root]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('directory recovery distinguishes expired access from offline', (
    tester,
  ) async {
    Object problem = const SourceException(
      kind: SourceErrorKind.unauthorized,
      message: 'Private provider response',
      retryable: false,
    );
    final remote = RemoteFixture(remoteArchive(count: 1))
      ..listOverride = (_) async => throw problem;
    final registry = SourceRegistry([remote]);
    final catalog = MemoryLibraryCatalog();
    final sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      describeSources: () => [
        BrowseSourceInfo(remote.id, '测试账号', SourceLocator('opaque-root'), ''),
      ],
    );
    addTearDown(sources.dispose);
    var accountOpens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourcesScreen(
            controller: sources,
            onSettings: () => accountOpens++,
            onShow: (_) => fail('Directory recovery does not open a book'),
          ),
        ),
      ),
    );
    await tester.tap(find.widgetWithText(TextButton, '测试账号'));
    await tester.pumpAndSettle();
    expect(find.text('需要重新授权，请打开账号管理。'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, '管理网盘账号'));
    expect(accountOpens, 1);
    expect(remote.lists, 1);

    problem = const AccountException(AccountProblem.repairRequired);
    await tester.tap(find.byTooltip('刷新目录'));
    await tester.pumpAndSettle();
    expect(find.text('无法确认续期结果，请在账号管理更新授权。'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(find.widgetWithText(TextButton, '管理网盘账号'), findsOneWidget);

    problem = const SourceException(
      kind: SourceErrorKind.offline,
      message: 'Private network error',
      retryable: true,
    );
    await tester.tap(find.byTooltip('刷新目录'));
    await tester.pumpAndSettle();
    expect(find.text('网络离线，目录和资料保留，请重试。'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '管理网盘账号'), findsNothing);
    remote.listOverride = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('Folder'), findsOneWidget);
    expect(remote.lists, 4);
    expect(accountOpens, 1);
  });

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
      await tapLibraryDestination(tester, '网盘来源');
      await tester.pumpAndSettle();
      expect(find.text('正在恢复来源，请稍候…'), findsOneWidget);
      restoring = false;
      status.value++;
      await tester.pump();
      expect(find.text('连接网盘账号后即可浏览漫画。'), findsOneWidget);
      descriptors.add(
        BrowseSourceInfo(
          remote.id,
          'Unavailable',
          SourceLocator('opaque-root'),
          '需要重新授权',
          providerId: 'quark',
          providerLabel: '夸克网盘',
        ),
      );
      status.value++;
      await tester.pump();
      final unavailable = find.widgetWithText(TextButton, 'Unavailable');
      expect(
        find.descendant(of: unavailable, matching: find.text('夸克网盘')),
        findsOneWidget,
      );
      expect(find.byTooltip('Unavailable：需要重新授权'), findsOneWidget);
      await tester.tap(unavailable);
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

  testWidgets('adding or updating a cloud account keeps valid folder choices', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final archive = remoteArchive(count: 1);
    final removed = SourceEntry(
      locator: SourceLocator('removed'),
      name: 'Removed.cbz',
      kind: SourceEntryKind.file,
    );
    final first = RemoteFixture(archive)
      ..directories[childDirectory.locator] = [candidate, removed];
    final firstSession = SourceSession();
    final renewed = RemoteFixture(archive, id: first.id);
    final recovered = RemoteFixture(archive, id: first.id);
    final second = RemoteFixture(archive, id: const SourceId('account-B'));
    var repairRequired = false;
    var disconnected = false;
    final accountActivity = ValueNotifier(0);
    addTearDown(accountActivity.dispose);
    final registry = SourceRegistry([
      SessionStorageSource(first, firstSession),
    ]);
    final catalog = MemoryLibraryCatalog();
    final sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      accountChanges: accountActivity,
      describeSources: () => [
        for (final source in [first, second])
          if (registry.contains(source.id) ||
              (source.id == first.id && (repairRequired || disconnected)))
            BrowseSourceInfo(
              source.id,
              source.id.value,
              SourceLocator('opaque-root'),
              '',
              providerId: '115',
              requiresReauthorization: source.id == first.id && repairRequired,
              disconnected: source.id == first.id && disconnected,
            ),
      ],
    );
    await sources.select(sources.sources.single);
    await sources.enter(childDirectory);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: SourcesScreen(
              controller: sources,
              onShow: (_) => fail('adding an account does not import a book'),
              onSettings: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  actions: [
                    TextButton(
                      onPressed: () {
                        registry.register(second);
                        Navigator.pop(context);
                      },
                      child: const Text('连接另一账号'),
                    ),
                    TextButton(
                      onPressed: () {
                        if (repairRequired) {
                          repairRequired = false;
                          registry.register(recovered);
                        } else {
                          firstSession.revoke();
                          registry.unregister(first.id);
                          registry.register(renewed);
                        }
                        Navigator.pop(context);
                      },
                      child: const Text('更新原账号授权'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('选择可导入漫画'));
    await tester.pump();
    expect(find.text('导入所选 2 本'), findsOneWidget);
    await tester.tap(find.byTooltip('管理网盘账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('连接另一账号'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'account-B'), findsOneWidget);
    expect(sources.selected, first.id);
    expect(sources.path.last.locator, childDirectory.locator);
    expect(find.text('导入所选 2 本'), findsOneWidget);

    await tester.tap(find.byTooltip('管理网盘账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新原账号授权'));
    await tester.pumpAndSettle();
    expect(sources.selected, first.id);
    expect(sources.path.last.locator, childDirectory.locator);
    expect(renewed.listed, [childDirectory.locator]);
    expect(find.text('导入所选 1 本'), findsOneWidget);
    expect(find.text('Removed.cbz'), findsNothing);

    repairRequired = true;
    registry.unregister(first.id);
    await tester.pumpAndSettle();
    expect(sources.browsingBinding, isNull);
    expect(sources.path.last.locator, childDirectory.locator);
    expect(find.text('Folder'), findsOneWidget);
    expect(find.text(candidate.name), findsNothing);
    expect(find.text('导入所选 1 本'), findsNothing);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '刷新目录',
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.widgetWithText(TextButton, '管理网盘账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新原账号授权'));
    await tester.pumpAndSettle();
    expect(recovered.listed, [childDirectory.locator]);
    expect(find.text('导入所选 1 本'), findsOneWidget);

    repairRequired = true;
    registry.unregister(first.id);
    await tester.pumpAndSettle();
    expect(sources.selected, first.id);
    repairRequired = false;
    disconnected = true;
    accountActivity.value++;
    await tester.pumpAndSettle();
    expect(sources.selected, isNull);
    expect(sources.path, isEmpty);
    expect(find.text('导入所选 1 本'), findsNothing);
    disconnected = false;
    registry.register(recovered);
    await tester.pumpAndSettle();
    expect(sources.selected, isNull);
    expect(recovered.listed, [childDirectory.locator]);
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
      await tapLibraryDestination(tester, '网盘来源');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Synthetic'));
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
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '网盘来源');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Synthetic'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Folder'));
      await tester.pumpAndSettle();
      expect(catalog.entries, isEmpty);
      expect(remote.opens, 0);
      await tester.tap(find.text('Volume.cbz'));
      await tester.pump();
      await pumpReal(tester);
      final temporary = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(temporary.document.pageCount, 3);
      expect(temporary.onProgressChanged, isNull);
      expect(temporary.onSaveAnnotation, isNull);
      expect(catalog.entries, isEmpty);
      expect(remote.opens, 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(remote.closes, 1);
      expect(find.text('Volume.cbz'), findsOneWidget);
      await tester.tap(find.text('加入资料库'));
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
      expect(seriesDetailTitle('Remote Series'), findsOneWidget);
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
      await tapLibrarySidebar(tester, '漫画');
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
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      expect(find.text('One Series'), findsOneWidget);
      expect(find.text('共 2 卷'), findsOneWidget);
      expect(find.text('系列未读'), findsOneWidget);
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
