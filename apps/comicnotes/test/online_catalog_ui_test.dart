import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/catalogs/online_catalog_screen.dart';
import 'package:comicnotes/features/catalogs/online_catalog_service.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'online_catalog_test_fixture.dart';

class _RealHttp extends HttpOverrides {}

final _connection = CatalogConnection(
  id: 'ui-connection',
  name: '家里的漫画书库',
  uri: Uri.parse('https://catalog.example/opds'),
  accountScope: 'anonymous',
);

Future<CatalogTestFixture> _fixture(WidgetTester tester) async {
  final fixture = (await tester.runAsync(CatalogTestFixture.create))!;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await fixture.close();
  });
  return fixture;
}

Future<void> _mount(
  WidgetTester tester,
  CatalogTestFixture fixture, {
  bool dark = false,
  bool builtinCloudOnly = false,
  bool settle = true,
  double scale = 1,
  Size size = const Size(520, 420),
  Future<void> Function(CatalogReadRequest)? onRead,
  Future<void> Function(DocumentId)? onOpenCollection,
  bool Function(SeriesId)? isSeriesVisible,
  Listenable? visibilityChanges,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
        platform: TargetPlatform.macOS,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: OnlineCatalogScreen(
        builtinCloudOnly: builtinCloudOnly,
        service: fixture.service,
        onRead: onRead ?? (_) async {},
        onOpenCollection: onOpenCollection,
        isSeriesVisible: isSeriesVisible,
        visibilityChanges: visibilityChanges,
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

Future<void> _openSaved(WidgetTester tester, String entryId) async {
  await tester.tap(find.text('外部收藏'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('saved-${_connection.id}-$entryId')));
  await tester.pumpAndSettle();
}

Future<void> _openEntryMenu(WidgetTester tester) async {
  final more = find.byTooltip('更多条目操作');
  await tester.ensureVisible(more);
  await tester.tap(more);
  await tester.pumpAndSettle();
}

ButtonStyleButton _button(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(
      find
          .ancestor(of: find.text(label), matching: find.byType(TextButton))
          .first,
    );

FilledButton _readButton(WidgetTester tester, {String label = '阅读'}) =>
    tester.widget<FilledButton>(
      find.ancestor(of: find.text(label), matching: find.byType(FilledButton)),
    );

CatalogResource _seedResource(
  CatalogTestFixture fixture, {
  String entryId = 'urn:ui:book',
  String title = '只有标题的漫画',
  bool offline = false,
  bool inCollection = false,
  bool withNote = false,
  bool disconnect = true,
}) {
  final store = fixture.service.store;
  store.saveConnection(_connection);
  final entry = CatalogEntry(
    id: entryId,
    title: title,
    sourceUri: _connection.uri,
  );
  final id = DocumentId('opds-${entryId.replaceAll(':', '-')}');
  final pages = [
    DocumentPage(
      id: PageId('${id.value}-page-0'),
      pageIndex: 0,
      sourceName: '001.png',
      locator: const SourcePageLocator(
        entryName: '001.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 64,
        crc32: 1,
      ),
    ),
  ];
  final resource = store.registerDocument(
    _connection,
    entry,
    resourceKey: 'file:cbz',
    contentVersion: 'ui-version',
    document: Document(
      id: id,
      format: DocumentFormat.cbz,
      fingerprint: 'a' * 64,
      title: title,
      pageCount: 1,
    ),
    pages: pages,
  );
  store.setFavorite(_connection.id, entry.id, true);
  fixture.catalog.updateProgress(
    DocumentProgress(
      documentId: id,
      pageId: pages.first.id,
      pageIndex: 0,
      updatedAt: DateTime.utc(2026, 11, 18),
    ),
  );
  if (offline) {
    // The replica's validated availability is the reader's existing contract;
    // this widget test exercises selecting that record, not archive decoding.
    fixture.documents.saveReplica(
      DocumentReplica(
        id: DocumentReplicaId('cached-${id.value}'),
        documentId: id,
        sourceId: const SourceId('local'),
        location: '${fixture.dir.path}/validated-fixture.cbz',
        kind: DocumentReplicaKind.managedLocal,
        fingerprint: 'a' * 64,
      ),
    );
  }
  if (withNote) {
    SqliteAnnotationStore(fixture.db).save(
      Annotation(
        id: 'note-${id.value}',
        documentId: id,
        pageId: pages.first.id.value,
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: '断开来源之后仍然属于我的笔记。',
        createdAt: DateTime.utc(2026, 11, 18),
        updatedAt: DateTime.utc(2026, 11, 18),
      ),
    );
  }
  if (inCollection) store.promote(id, newSeriesTitle: title);
  if (disconnect) store.disconnect(_connection.id);
  return resource;
}

CatalogResource _addVersion(
  CatalogTestFixture fixture,
  CatalogResource original,
  int version, {
  DocumentFormat format = DocumentFormat.cbz,
  bool progress = false,
}) {
  final saved = fixture.service.store.savedEntry(
    original.connectionId,
    original.entryId,
  )!;
  final id = DocumentId('opds-retained-version-$version');
  final pages = [
    DocumentPage(
      id: PageId('${id.value}-page-0'),
      pageIndex: 0,
      sourceName: '001.png',
      locator: const SourcePageLocator(
        entryName: '001.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 64,
        crc32: 1,
      ),
    ),
  ];
  final resource = fixture.service.store.registerDocument(
    _connection,
    saved.entry,
    resourceKey: 'file:${format.name}',
    contentVersion: 'retained-version-$version',
    document: Document(
      id: id,
      format: format,
      title: saved.title,
      fingerprint: 'a' * 64,
      pageCount: 1,
    ),
    pages: pages,
  );
  if (progress) {
    fixture.catalog.updateProgress(
      DocumentProgress(
        documentId: id,
        pageId: pages.first.id,
        pageIndex: 0,
        updatedAt: DateTime.utc(2026, 11, 19),
      ),
    );
  }
  return resource;
}

void main() {
  testWidgets('initial catalog error is shown once and remains retryable', (
    tester,
  ) async {
    final fixture = await _fixture(tester);
    fixture.service.store.saveConnection(
      CatalogConnection(
        id: _connection.id,
        name: _connection.name,
        uri: _connection.uri,
        accountScope: OnlineCatalogService.accountScope('test'),
      ),
    );
    await _mount(tester, fixture, size: const Size(760, 700));
    final message = find.text('请重新输入此连接的用户名和密码。');
    expect(message, findsOneWidget);
    expect(find.text('暂时无法加载目录'), findsOneWidget);
    final attempts = fixture.secretReads.length;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(fixture.secretReads.length, greaterThan(attempts));
    expect(message, findsOneWidget);
  });

  testWidgets(
    'a sync updates the open catalog and its saved view without contacting the new source',
    (tester) async {
      final fixture = await _fixture(tester);
      await _mount(tester, fixture, size: const Size(1000, 800));
      expect(find.text('从在线书库开始'), findsOneWidget);
      final store = fixture.service.store;
      store.saveConnection(_connection, connected: false);
      fixture.catalog.organizationDidMerge();
      await tester.pumpAndSettle();
      expect(find.text('catalog.example'), findsOneWidget);
      await tester.tap(find.text('重新连接'));
      await tester.pumpAndSettle();
      final address = tester.widget<TextField>(
        find.widgetWithText(TextField, 'OPDS 1.2 地址'),
      );
      expect(address.controller!.text, _connection.uri.toString());
      expect(address.readOnly, isTrue);
      expect(find.widgetWithText(TextField, '密码'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('外部收藏'));
      await tester.pumpAndSettle();
      expect(find.text('还没有外部收藏'), findsOneWidget);
      final resource = _seedResource(fixture);
      fixture.catalog.organizationDidMerge();
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('saved-${_connection.id}-${resource.entryId}')),
      );
      await tester.pumpAndSettle();
      expect(find.text('读到第 1 页'), findsOneWidget);
      expect(_button(tester, '重新连接').onPressed, isNotNull);
      expect(_readButton(tester).onPressed, isNull);
      expect(fixture.secretReads, isEmpty);
      expect(fixture.secretWrites, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a synced HTTP connection requires fresh device consent before reconnecting',
    (tester) async {
      final fixture = await _fixture(tester);
      final local = CatalogConnection(
        id: 'public-catalog',
        name: '本地公开书库',
        uri: Uri.parse('http://books.example/opds'),
        accountScope: 'anonymous',
        allowInsecureHttp: true,
      );
      final source = await _fixture(tester);
      source.service.store.saveConnection(local);
      fixture.service.store.mergeSyncSnapshots([
        source.service.store.syncSnapshot(),
      ]);
      expect(fixture.service.store.connections.single.needsHttpConsent, isTrue);
      await _mount(tester, fixture, size: const Size(1000, 800));
      await tester.tap(find.text('重新连接'));
      await tester.pumpAndSettle();
      final checkbox = find.byType(CNCheckboxListTile);
      expect(tester.widget<CNCheckboxListTile>(checkbox).value, isFalse);
      await tester.tap(find.text('保存并浏览'));
      await tester.pumpAndSettle();
      expect(fixture.service.store.isConnected(local.id), isFalse);
      expect(fixture.secretReads, isEmpty);
      expect(fixture.secretWrites, isEmpty);
      expect(fixture.secretDeletes, isEmpty);
      expect(find.text('允许此连接使用 HTTP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cloud shelf never falls back to another connected source', (
    tester,
  ) async {
    final fixture = await _fixture(tester);
    _seedResource(fixture, disconnect: false);
    await _mount(
      tester,
      fixture,
      builtinCloudOnly: true,
      scale: 1.35,
      size: const Size(375, 700),
    );
    expect(find.text('添加连接'), findsNothing);
    expect(find.byTooltip('连接设置'), findsNothing);
    expect(find.text('请先登录漫笺账号以访问云端漫画库。'), findsOneWidget);
    for (final label in ['外部收藏', '最近阅读']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('只有标题的漫画'), findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved views and an open detail forget a private series', (
    tester,
  ) async {
    final fixture = await _fixture(tester);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    final hidden = _seedResource(
      fixture,
      title: '不应显示在最近阅读',
      inCollection: true,
    );
    _seedResource(fixture, entryId: 'urn:ui:public', title: '公开条目');
    await _mount(
      tester,
      fixture,
      size: const Size(1000, 800),
      isSeriesVisible: (_) => visible.value,
      visibilityChanges: visible,
    );
    await _openSaved(tester, hidden.entryId);
    expect(find.text('读到第 1 页'), findsOneWidget);
    await _openEntryMenu(tester);
    await tester.tap(find.text('选择已保留的阅读版本'));
    await tester.pumpAndSettle();
    expect(find.text('已保留的阅读版本'), findsOneWidget);
    visible.value = false;
    await tester.pumpAndSettle();
    expect(find.text('已保留的阅读版本'), findsNothing);
    expect(find.text('读到第 1 页'), findsNothing);
    expect(find.text('不应显示在最近阅读'), findsNothing);
    expect(find.text('公开条目'), findsWidgets);
    await tester.tap(find.text('最近阅读'));
    await tester.pumpAndSettle();
    expect(find.text('不应显示在最近阅读'), findsNothing);
    expect(find.text('公开条目'), findsWidgets);
    visible.value = true;
    await tester.pumpAndSettle();
    expect(find.text('不应显示在最近阅读'), findsWidgets);
  });

  testWidgets('mixed catalog versions resume only public reading history', (
    tester,
  ) async {
    final fixture = await _fixture(tester);
    final store = fixture.service.store;
    final original = _seedResource(fixture, disconnect: false, offline: true);
    final hidden = _addVersion(fixture, original, 2, progress: true);
    store.promote(hidden.documentId, newSeriesTitle: '私密馆藏');
    store.saveLocalMetadata(_connection.id, original.entryId, title: '私密别名');
    store.disconnect(_connection.id);
    CatalogReadRequest? request;
    await _mount(
      tester,
      fixture,
      size: const Size(1000, 800),
      isSeriesVisible: (_) => false,
      onRead: (value) async {
        request = value;
      },
    );
    await tester.tap(find.text('最近阅读'));
    await tester.pumpAndSettle();
    expect(find.text('私密别名'), findsNothing);
    final row = find.byKey(
      ValueKey('saved-${_connection.id}-${original.entryId}'),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('私密别名'), findsNothing);
    expect(find.text('取消收藏'), findsNothing);
    await _openEntryMenu(tester);
    await tester.tap(find.text('选择已保留的阅读版本'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('retained-${hidden.documentId.value}')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(ValueKey('retained-${original.documentId.value}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('离线阅读'));
    await tester.pumpAndSettle();
    expect(request?.documentId, original.documentId);
  });

  testWidgets(
    'recent reading resumes the actual document beyond the newest resource page',
    (tester) async {
      final fixture = await _fixture(tester);
      final original = _seedResource(
        fixture,
        offline: true,
        withNote: true,
        disconnect: false,
      );
      for (var i = 0; i < 22; i++) {
        _addVersion(
          fixture,
          original,
          i,
          format: i == 21 ? DocumentFormat.pdf : DocumentFormat.cbz,
        );
      }
      fixture.service.store.disconnect(_connection.id);
      expect(
        fixture.service.store
            .resourcesForEntry(original.connectionId, original.entryId)
            .any((resource) => resource.documentId == original.documentId),
        isFalse,
      );
      final opened = <CatalogReadRequest>[];
      await _mount(
        tester,
        fixture,
        onRead: (request) async => opened.add(request),
      );
      await tester.tap(find.text('最近阅读'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          ValueKey('saved-${original.connectionId}-${original.entryId}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(_readButton(tester, label: '离线阅读').onPressed, isNotNull);
      await tester.tap(find.text('离线阅读'));
      await tester.pumpAndSettle();
      expect(opened.single.documentId, original.documentId);
      expect(fixture.catalog.entries, isEmpty);
      expect(
        SqliteAnnotationStore(fixture.db).forDocument(original.documentId),
        hasLength(1),
      );
      expect(fixture.secretReads, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'retained versions are locally paged and an old offline copy stays selectable',
    (tester) async {
      final fixture = await _fixture(tester);
      final original = _seedResource(
        fixture,
        offline: true,
        withNote: true,
        disconnect: false,
      );
      for (var i = 0; i < 22; i++) {
        _addVersion(fixture, original, i, progress: i == 21);
      }
      fixture.service.store.disconnect(_connection.id);
      final opened = <CatalogReadRequest>[];
      await _mount(
        tester,
        fixture,
        dark: true,
        scale: 1.5,
        onRead: (request) async => opened.add(request),
      );
      await _openSaved(tester, original.entryId);
      expect(_readButton(tester).onPressed, isNull);
      final more = find.byTooltip('更多条目操作');
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择已保留的阅读版本'));
      await tester.pumpAndSettle();
      expect(find.text('已保留的阅读版本'), findsOneWidget);
      expect(
        find.byKey(ValueKey('retained-${original.documentId.value}')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      final oldVersion = find.byKey(
        ValueKey('retained-${original.documentId.value}'),
      );
      await tester.scrollUntilVisible(
        oldVersion,
        88,
        scrollable: find.descendant(
          of: find.byType(CNDialog).last,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(oldVersion);
      await tester.pumpAndSettle();
      expect(_readButton(tester, label: '离线阅读').onPressed, isNotNull);
      await tester.tap(find.text('离线阅读'));
      await tester.pumpAndSettle();
      expect(opened.single.documentId, original.documentId);
      expect(fixture.secretReads, isEmpty);
      expect(fixture.secretWrites, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  for (final dark in [false, true]) {
    testWidgets(
      'empty catalog and connection form fit 520x420 with large text in ${dark ? 'dark' : 'light'} theme',
      (tester) async {
        final fixture = await _fixture(tester);
        await _mount(tester, fixture, dark: dark, scale: 1.5);
        expect(find.text('从在线书库开始'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(fixture.secretReads, isEmpty);
        await tester.tap(find.text('添加连接'));
        await tester.pumpAndSettle();
        expect(find.text('添加在线书库'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, '保存并浏览'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(fixture.service.store.connections, isEmpty);
        expect(fixture.secretWrites, isEmpty);
      },
    );
  }

  testWidgets(
    'disconnected title-only favorite keeps a quiet detail and disables unavailable reading',
    (tester) async {
      final fixture = await _fixture(tester);
      fixture.service.store.saveConnection(_connection);
      fixture.service.store.remember(
        _connection,
        CatalogEntry(
          id: 'urn:title:only',
          title: '只有标题的来源条目',
          sourceUri: _connection.uri,
        ),
        favorite: true,
      );
      fixture.service.store.disconnect(_connection.id);
      await _mount(tester, fixture, dark: true, scale: 1.5);
      await _openSaved(tester, 'urn:title:only');
      expect(find.text('家里的漫画书库 · 外部条目'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.textContaining('未知作者'), findsNothing);
      expect(find.textContaining('缺少封面'), findsNothing);
      expect(_readButton(tester).onPressed, isNull);
      expect(_button(tester, '加入馆藏').onPressed, isNull);
      expect(_button(tester, '取消收藏').onPressed, isNotNull);
      expect(tester.takeException(), isNull);
      expect(fixture.secretReads, isEmpty);
      expect(fixture.catalog.entries, isEmpty);
    },
  );

  testWidgets(
    'downloaded external item reads offline without gaining library membership',
    (tester) async {
      final fixture = await _fixture(tester);
      final resource = _seedResource(fixture, offline: true);
      final opened = <CatalogReadRequest>[];
      await _mount(
        tester,
        fixture,
        onRead: (request) async => opened.add(request),
      );
      await _openSaved(tester, resource.entryId);
      expect(find.text('家里的漫画书库 · 外部条目'), findsOneWidget);
      expect(find.text('已有经过校验的完整离线副本。'), findsOneWidget);
      expect(_readButton(tester, label: '离线阅读').onPressed, isNotNull);
      expect(
        fixture.service.store.isInCollection(resource.documentId),
        isFalse,
      );
      await tester.tap(find.text('离线阅读'));
      await tester.pumpAndSettle();
      expect(opened.single.documentId, resource.documentId);
      expect(opened.single.pageIndex, isNull);
      expect(
        fixture.service.store.isInCollection(resource.documentId),
        isFalse,
      );
      expect(fixture.secretReads, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'removing a disconnected favorite preserves its notes and recent reading record',
    (tester) async {
      final fixture = await _fixture(tester);
      final resource = _seedResource(fixture, withNote: true);
      final originalPages = fixture.catalog.pagesForDocument(
        resource.documentId,
      );
      await _mount(tester, fixture, dark: true, scale: 1.5);
      await _openSaved(tester, resource.entryId);
      expect(_readButton(tester).onPressed, isNull);
      await tester.ensureVisible(find.text('取消收藏'));
      await tester.tap(find.text('取消收藏'));
      await tester.pumpAndSettle();
      expect(
        fixture.service.store
            .savedEntry(_connection.id, resource.entryId)!
            .favorite,
        isFalse,
      );
      expect(
        SqliteAnnotationStore(
          fixture.db,
        ).forDocument(resource.documentId).single.body,
        '断开来源之后仍然属于我的笔记。',
      );
      expect(
        fixture.catalog
            .pagesForDocument(resource.documentId)
            .map((page) => page.id),
        originalPages.map((page) => page.id),
      );
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('最近阅读'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('saved-${_connection.id}-${resource.entryId}')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'already linked offline item opens its existing document without creating another',
    (tester) async {
      final fixture = await _fixture(tester);
      final resource = _seedResource(
        fixture,
        offline: true,
        inCollection: true,
      );
      final opened = <CatalogReadRequest>[];
      await _mount(
        tester,
        fixture,
        dark: true,
        onRead: (request) async => opened.add(request),
      );
      await _openSaved(tester, resource.entryId);
      expect(find.text('家里的漫画书库 · 已加入馆藏'), findsOneWidget);
      expect(find.text('加入馆藏'), findsNothing);
      expect(_button(tester, '打开已有馆藏').onPressed, isNotNull);
      await tester.ensureVisible(find.text('打开已有馆藏'));
      await tester.tap(find.text('打开已有馆藏'));
      await tester.pumpAndSettle();
      expect(opened.single.documentId, resource.documentId);
      expect(fixture.catalog.entries, hasLength(1));
      expect(
        fixture.db.select('SELECT COUNT(*) AS n FROM documents').single['n'],
        1,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'linked collection remains reachable offline without opening the reader or changing records',
    (tester) async {
      final fixture = await _fixture(tester);
      final resource = _seedResource(
        fixture,
        inCollection: true,
        withNote: true,
      );
      final originalEntry = fixture.catalog.summaryForDocument(
        resource.documentId,
      )!;
      final originalNote = SqliteAnnotationStore(
        fixture.db,
      ).forDocument(resource.documentId).single.toJson();
      final read = <CatalogReadRequest>[];
      final opened = <DocumentId>[];
      await _mount(
        tester,
        fixture,
        dark: true,
        scale: 1.5,
        onRead: (request) async => read.add(request),
        onOpenCollection: (id) async => opened.add(id),
      );
      await _openSaved(tester, resource.entryId);
      expect(_readButton(tester).onPressed, isNull);
      expect(_button(tester, '打开已有馆藏').onPressed, isNull);
      await _openEntryMenu(tester);
      expect(find.text('查看所属作品'), findsOneWidget);
      await tester.tap(find.text('查看所属作品'));
      await tester.pumpAndSettle();

      expect(opened, [resource.documentId]);
      expect(read, isEmpty);
      expect(find.byType(CNDialog), findsNothing);
      expect(
        find.byKey(ValueKey('saved-${_connection.id}-${resource.entryId}')),
        findsOneWidget,
      );
      final current = fixture.catalog.summaryForDocument(resource.documentId)!;
      expect(current.series.id, originalEntry.series.id);
      expect(current.publication.id, originalEntry.publication.id);
      expect(current.progress!.pageId, originalEntry.progress!.pageId);
      expect(
        SqliteAnnotationStore(
          fixture.db,
        ).forDocument(resource.documentId).single.toJson(),
        originalNote,
      );
      expect(fixture.catalog.entries, hasLength(1));
      expect(fixture.secretReads, isEmpty);
      expect(fixture.secretWrites, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  for (final inCollection in [false, true]) {
    testWidgets(
      'collection destination is hidden without ${inCollection ? 'a host callback' : 'confirmed membership'}',
      (tester) async {
        final fixture = await _fixture(tester);
        final resource = _seedResource(
          fixture,
          offline: true,
          inCollection: inCollection,
        );
        final opened = <DocumentId>[];
        await _mount(
          tester,
          fixture,
          onOpenCollection: inCollection ? null : (id) async => opened.add(id),
        );
        await _openSaved(tester, resource.entryId);
        await _openEntryMenu(tester);
        expect(find.text('查看所属作品'), findsNothing);
        expect(opened, isEmpty);
        expect(
          fixture.service.store.isInCollection(resource.documentId),
          inCollection,
        );
        expect(fixture.secretReads, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'collection navigation follows the selected retained version only',
    (tester) async {
      final fixture = await _fixture(tester);
      final original = _seedResource(
        fixture,
        inCollection: true,
        withNote: true,
        disconnect: false,
      );
      final newer = _addVersion(fixture, original, 1, progress: true);
      fixture.service.store.disconnect(_connection.id);
      final read = <CatalogReadRequest>[];
      final opened = <DocumentId>[];
      await _mount(
        tester,
        fixture,
        onRead: (request) async => read.add(request),
        onOpenCollection: (id) async => opened.add(id),
      );
      await _openSaved(tester, original.entryId);
      expect(find.text('家里的漫画书库 · 外部条目'), findsOneWidget);
      await _openEntryMenu(tester);
      expect(find.text('查看所属作品'), findsNothing);
      await tester.tap(find.text('选择已保留的阅读版本'));
      await tester.pumpAndSettle();
      final oldVersion = find.byKey(
        ValueKey('retained-${original.documentId.value}'),
      );
      await tester.ensureVisible(oldVersion);
      await tester.tap(oldVersion);
      await tester.pumpAndSettle();
      expect(find.text('家里的漫画书库 · 已加入馆藏'), findsOneWidget);
      await _openEntryMenu(tester);
      await tester.tap(find.text('查看所属作品'));
      await tester.pumpAndSettle();
      expect(opened, [original.documentId]);
      expect(read, isEmpty);
      expect(fixture.service.store.isInCollection(newer.documentId), isFalse);
      expect(fixture.service.store.isInCollection(original.documentId), isTrue);
      expect(
        SqliteAnnotationStore(fixture.db).forDocument(original.documentId),
        hasLength(1),
      );
      expect(fixture.secretReads, isEmpty);
      expect(fixture.secretWrites, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'promotion remains a reviewable explicit action and preserves the existing document and notes',
    (tester) async {
      final fixture = await _fixture(tester);
      final resource = _seedResource(fixture, offline: true, withNote: true);
      final originalPages = fixture.catalog.pagesForDocument(
        resource.documentId,
      );
      await _mount(tester, fixture, dark: true, scale: 1.5);
      await _openSaved(tester, resource.entryId);
      await tester.ensureVisible(find.text('加入馆藏'));
      await tester.tap(find.text('加入馆藏'));
      await tester.pumpAndSettle();
      expect(find.text('确认加入馆藏'), findsOneWidget);
      expect(fixture.catalog.entries, isEmpty);
      expect(tester.takeException(), isNull);
      final title = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '作品名称',
      );
      await tester.ensureVisible(title);
      await tester.enterText(title, '我确认的作品名称');
      await tester.tap(find.text('确认加入'));
      await tester.pumpAndSettle();
      final added = fixture.catalog.entries.single;
      expect(added.document.id, resource.documentId);
      expect(added.series.title, '我确认的作品名称');
      expect(added.publication.number, isNull);
      expect(
        fixture.catalog
            .pagesForDocument(resource.documentId)
            .map((page) => page.id),
        originalPages.map((page) => page.id),
      );
      expect(
        SqliteAnnotationStore(fixture.db).forDocument(resource.documentId),
        hasLength(1),
      );
      expect(find.text('打开已有馆藏'), findsOneWidget);
      expect(fixture.secretReads, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'linked item without an available source disables both read actions',
    (tester) async {
      final fixture = await _fixture(tester);
      final resource = _seedResource(
        fixture,
        inCollection: true,
        withNote: true,
      );
      await _mount(tester, fixture);
      await _openSaved(tester, resource.entryId);
      expect(_readButton(tester).onPressed, isNull);
      expect(_button(tester, '打开已有馆藏').onPressed, isNull);
      expect(
        SqliteAnnotationStore(fixture.db).forDocument(resource.documentId),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changed PSE count requires confirmation and opens a new version without moving old notes or progress',
    (tester) async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final fixture = await _fixture(tester);
        final server = (await tester.runAsync(
          () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        ))!;
        addTearDown(() => server.close(force: true));
        final requests = <String>[];
        server.listen((request) async {
          requests.add(request.uri.path);
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(
            '<feed xmlns="$atomNamespace" xmlns:p="$pseNamespace">'
            '<id>urn:changed:feed</id><title>原目录</title>'
            '<entry><id>urn:changed:pse</id><title>服务器新增一页的漫画</title>'
            '<link rel="$pseStreamRelation" type="image/png" '
            'href="/page/{pageNumber}" p:count="3"/>'
            '</entry></feed>',
          );
          await request.response.close();
        });
        final connection = CatalogConnection(
          id: 'changed-source',
          name: '版本变化测试书库',
          uri: Uri.parse('http://127.0.0.1:${server.port}/root'),
          accountScope: 'anonymous',
          allowInsecureHttp: true,
        );
        final original = CatalogEntry(
          id: 'urn:changed:pse',
          title: '服务器新增一页的漫画',
          sourceUri: connection.uri,
          pse: CatalogPseLink(
            template: '${connection.uri.origin}/page/{pageNumber}',
            count: 2,
            mediaType: 'image/png',
          ),
        );
        final old = (await tester.runAsync(() async {
          await fixture.service.saveConnection(
            connection,
            username: '',
            password: '',
          );
          return fixture.service.prepare(
            connection,
            original,
            fixture.service.choices(original).single,
          );
        }))!;
        final pages = fixture.catalog.pagesForDocument(old.documentId);
        final note = Annotation(
          id: 'old-pse-note',
          documentId: old.documentId,
          pageId: pages[1].id,
          pageIndex: 1,
          kind: AnnotationKind.pageNote,
          body: '旧版第二页的笔记',
          createdAt: DateTime.utc(2026, 11, 18),
          updatedAt: DateTime.utc(2026, 11, 18),
        );
        final notes = SqliteAnnotationStore(fixture.db)..save(note);
        fixture.catalog.updateProgress(
          DocumentProgress(
            documentId: old.documentId,
            pageId: pages[1].id,
            pageIndex: 1,
            updatedAt: DateTime.utc(2026, 11, 18),
          ),
        );
        void expectOldUnchanged() {
          expect(
            notes.forDocument(old.documentId).single.toJson(),
            note.toJson(),
          );
          expect(
            fixture.catalog
                .pagesForDocument(old.documentId)
                .map((page) => page.id),
            pages.map((page) => page.id),
          );
          final progress = fixture.catalog
              .summaryForDocument(old.documentId)!
              .progress!;
          expect(progress.pageId, pages[1].id);
          expect(progress.pageIndex, 1);
          expect(
            fixture.service.store
                .resourceForDocument(old.documentId)!
                .contentVersion,
            old.contentVersion,
          );
          expect(fixture.catalog.entries, isEmpty);
        }

        final opened = <CatalogReadRequest>[];
        await _mount(
          tester,
          fixture,
          dark: true,
          scale: 1.5,
          settle: false,
          onRead: (request) async => opened.add(request),
        );
        final tile = find.byKey(
          const ValueKey('catalog-entry-urn:changed:pse'),
        );
        for (
          var attempt = 0;
          attempt < 40 && tile.evaluate().isEmpty;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(tile, findsOneWidget);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        // Preparation was first performed outside fakeAsync. Let the existing
        // vault/commit queue settle on its real event loop after this action.
        await tester.runAsync(() async {
          await tester.tap(find.widgetWithText(FilledButton, '阅读'));
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();
        const recovery = '保留旧记录并打开新版本';
        expect(
          find.text(recovery),
          findsOneWidget,
          reason:
              'Read requests: ${opened.map((request) => request.documentId)}; '
              'visible text: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(' / ')}',
        );
        expect(opened, isEmpty);
        expectOldUnchanged();
        await tester.ensureVisible(find.text(recovery));
        await tester.tap(find.text(recovery));
        await tester.pumpAndSettle();
        expect(find.text('建立新的阅读版本？'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          fixture.db.select('SELECT COUNT(*) AS n FROM documents').single['n'],
          1,
        );
        expect(opened, isEmpty);
        expectOldUnchanged();
        await tester.ensureVisible(find.text(recovery));
        await tester.tap(find.text(recovery));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.widgetWithText(FilledButton, recovery));
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();
        // Resolving showDialog resumes the caller in the widget test zone;
        // its subsequent preparation then re-enters the real commit queue.
        for (var turn = 0; turn < 10 && opened.isEmpty; turn++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pumpAndSettle();
        }
        expect(opened, hasLength(1));
        final newId = opened.single.documentId;
        expect(newId, isNot(old.documentId));
        expect(opened.single.pageIndex, isNull);
        expect(
          fixture.db.select('SELECT COUNT(*) AS n FROM documents').single['n'],
          2,
        );
        final newPages = fixture.catalog.pagesForDocument(newId);
        expect(newPages, hasLength(3));
        expect(
          newPages
              .map((page) => page.id)
              .toSet()
              .intersection(pages.map((page) => page.id).toSet()),
          isEmpty,
        );
        expect(notes.forDocument(newId), isEmpty);
        expect(fixture.catalog.summaryForDocument(newId)!.progress, isNull);
        expect(fixture.service.store.isInCollection(newId), isFalse);
        expectOldUnchanged();
        expect(requests, ['/root']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }, _RealHttp());
    },
  );

  testWidgets(
    'catalog rows open a single advertised version and resume without favoriting',
    (tester) async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final fixture = await _fixture(tester);
        final server = (await tester.runAsync(
          () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        ))!;
        addTearDown(() => server.close(force: true));
        final requests = <String>[];
        server.listen((request) async {
          requests.add(request.uri.path);
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(
            '<feed xmlns="$atomNamespace" xmlns:p="$pseNamespace">'
            '<id>urn:feed:ui</id><title>浏览服务器提供的目录</title>'
            '<link rel="next" href="/next"/>'
            '<entry><id>urn:one</id><title>只有标题也可以浏览</title></entry>'
            '<entry><id>urn:two</id><title>漫画与旅行</title>'
            '<author><name>杉浦</name></author></entry>'
            '<entry><id>urn:readable</id><title>可以直接阅读的漫画</title>'
            '<link rel="$pseStreamRelation" type="image/png" '
            'href="/page/{pageNumber}" p:count="2"/>'
            '</entry></feed>',
          );
          await request.response.close();
        });
        fixture.service.store.saveConnection(
          CatalogConnection(
            id: 'network-fixture',
            name: '仅本机测试服务器',
            uri: Uri.parse('http://127.0.0.1:${server.port}/root'),
            accountScope: 'anonymous',
            allowInsecureHttp: true,
          ),
        );
        final opened = <CatalogReadRequest>[];
        await _mount(
          tester,
          fixture,
          dark: true,
          scale: 1.5,
          settle: false,
          onRead: (request) async => opened.add(request),
        );
        for (
          var attempt = 0;
          attempt < 40 &&
              find
                  .byKey(const ValueKey('catalog-entry-urn:one'))
                  .evaluate()
                  .isEmpty;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(
          find.byKey(const ValueKey('catalog-entry-urn:one')),
          findsOneWidget,
        );
        expect(find.text('筛选当前目录'), findsOneWidget);
        await tester.tap(find.byTooltip('切换到画廊视图'));
        await tester.pumpAndSettle();
        expect(find.byType(CatalogEntryCover), findsWidgets);
        await tester.enterText(find.byType(TextField), '杉浦');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('catalog-entry-urn:one')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('catalog-entry-urn:two')),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('清除筛选'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('切换到列表视图'));
        await tester.pumpAndSettle();
        expect(requests, ['/root']);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('catalog-entry-urn:one')));
        await tester.pumpAndSettle();
        expect(_readButton(tester).onPressed, isNull);
        expect(_button(tester, '加入馆藏').onPressed, isNull);
        expect(requests, ['/root']);
        expect(fixture.catalog.entries, isEmpty);
        expect(fixture.service.store.savedEntries(), isEmpty);
        expect(fixture.secretWrites, isEmpty);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        final quickRead = find.byKey(
          const ValueKey('catalog-read-urn:readable'),
        );
        final allowPreparation = Completer<void>();
        fixture.beforeWrite = (_, _) => allowPreparation.future;
        await tester.scrollUntilVisible(
          quickRead,
          72,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(quickRead.hitTestable());
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).enabled,
          isFalse,
        );
        await tester.tap(find.text('外部收藏'));
        await tester.pump();
        expect(quickRead, findsOneWidget);
        expect(opened, isEmpty);
        allowPreparation.complete();
        await tester.pumpAndSettle();
        expect(opened, hasLength(1));
        final id = opened.single.documentId;
        expect(fixture.catalog.entries, isEmpty);
        expect(fixture.service.store.savedEntries().single.favorite, isFalse);
        expect(requests, ['/root']);

        fixture.catalog.updateProgress(
          DocumentProgress(
            documentId: id,
            pageId: fixture.catalog.pagesForDocument(id)[1].id,
            pageIndex: 1,
            updatedAt: DateTime.utc(2026, 11, 30),
          ),
        );
        await tester.tap(find.text('最近阅读'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('继续阅读'));
        await tester.pumpAndSettle();
        expect(opened.map((request) => request.documentId), [id, id]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }, _RealHttp());
    },
  );
}
