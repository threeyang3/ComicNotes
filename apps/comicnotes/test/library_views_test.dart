import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/library_table.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart' show OfflineFiles;
import 'package:comicnotes_sources/testing/fake_remote_storage_source.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('volume status and alignment are independent between editions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final series = Series(id: const SeriesId('editions'), title: '版本独立状态');
    final now = DateTime.utc(2026, 11, 6);
    const tw = DocumentId('tw');
    const jp = DocumentId('jp');
    final source = FakeRemoteStorageSource();
    final catalog = MemoryLibraryCatalog([
      for (final (id, edition, volume) in [
        (tw, '台版', 1),
        (jp, '日版', 1),
        (const DocumentId('tw2'), '台版', 2),
      ])
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId('volume-$volume'),
            seriesId: series.id,
            title: '第 $volume 卷',
            type: PublicationType.volume,
            number: volume,
          ),
          document: Document(
            id: id,
            format: DocumentFormat.cbz,
            pageCount: 163,
          ),
          replica: DocumentReplica(
            id: DocumentReplicaId('copy-${id.value}'),
            documentId: id,
            sourceId: source.id,
            locator: SourceLocator('/${id.value}.cbz'),
            kind: DocumentReplicaKind.remote,
          ),
          edition: edition,
          progress: id == jp || id == const DocumentId('tw2')
              ? null
              : DocumentProgress(
                  documentId: id,
                  pageIndex: 122,
                  updatedAt: now,
                ),
        ),
    ]);
    // Keep the first volume's progress visible in its card, alongside the
    // unread Japanese copy. The newest progress belongs to the second volume.
    catalog.updateProgress(
      DocumentProgress(
        documentId: const DocumentId('tw2'),
        pageIndex: 1,
        updatedAt: now.add(const Duration(minutes: 1)),
      ),
    );
    final preferences = AppPreferencesStore();
    addTearDown(preferences.dispose);
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final documents = MemoryDocumentStore(
      documents: catalog.entries.map((entry) => entry.document),
      replicas: catalog.entries.map((entry) => entry.replica!),
    );
    final offline = OfflineCoordinator(
      store: SqliteOfflineStore(db),
      documents: documents,
      replicas: documents,
      registry: SourceRegistry([source]),
      files: OfflineFiles('/synthetic-volume-downloads'),
      usage: ReplicaUsage(),
      validateImage: (_) async {},
    );
    final queue = DownloadQueue(
      store: SqliteDownloadQueueStore(db),
      offline: offline,
      readingActivity: const AlwaysStoppedAnimation(false),
      isReading: () => false,
      inspect: (_, _, _) async {},
    );
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        appPreferences: preferences,
        offline: offline,
        downloadQueue: queue,
      ),
    );
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(series.title));
    await tester.pumpAndSettle();
    Finder inVolume(DocumentId id, Finder matching) =>
        find.descendant(of: find.byKey(ValueKey(id)), matching: matching);
    final progressLabel = inVolume(tw, find.text('第 123 / 163 页'));
    expect(progressLabel, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(progressLabel).didExceedMaxLines,
      isFalse,
    );
    expect(inVolume(jp, find.byType(LinearProgressIndicator)), findsNothing);
    for (final item in [
      find.byType(ComicCover),
      find.text('第 1 卷'),
      find.byTooltip('标为已读'),
      find.text('尚未下载'),
      find.text('加入队列'),
    ]) {
      expect(
        tester.getTopLeft(inVolume(tw, item)).dy,
        tester.getTopLeft(inVolume(jp, item)).dy,
      );
    }
    final cover = tester.getRect(inVolume(tw, find.byType(ComicCover)));
    final download = tester.getRect(inVolume(tw, find.text('尚未下载')));
    expect(cover.bottom - download.bottom, inInclusiveRange(-2, 12));
    expect(find.text('日版 · 未读'), findsOneWidget);
    expect(find.text('台版 · 在读 · 已读 0 / 2 卷'), findsOneWidget);
    await tester.tap(inVolume(tw, find.byTooltip('标为已读')));
    await tester.pumpAndSettle();
    expect(find.text('台版 · 在读 · 已读 1 / 2 卷'), findsOneWidget);
    expect(find.text('日版 · 未读'), findsOneWidget);
    expect(catalog.browseDocument(tw)!.progress!.pageIndex, 122);
    await tester.tap(inVolume(tw, find.byTooltip('标为未读')));
    await tester.pumpAndSettle();
    expect(catalog.browseDocument(tw)!.isRead, isFalse);
    expect(catalog.browseDocument(tw)!.progress!.pageIndex, 122);
    preferences.setSeriesReadingStatusSource(SeriesReadingStatusSource.bangumi);
    await tester.pumpAndSettle();
    expect(find.text('日版 · 未读'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'view, title order, cover size and menu preserve catalog entries',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = MemoryLibraryCatalog([
        for (final name in ['Beta', 'Alpha'])
          LibraryEntry(
            series: Series(id: SeriesId(name), title: name, author: '$name 作者'),
            publication: Publication(
              id: PublicationId(name),
              seriesId: SeriesId(name),
              title: '$name volume',
            ),
            document: Document(
              id: DocumentId(name),
              format: DocumentFormat.cbz,
              pageCount: 2,
              createdAt: DateTime.utc(2026, 1, name == 'Beta' ? 2 : 1),
            ),
          ),
      ]);
      final ids = catalog.entries.map((e) => e.document.id).toList();
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      final originalWidth = tester
          .getSize(find.byType(CNPosterCard).first)
          .width;
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text('封面尺寸：大'),
          matching: find.byWidgetPredicate(
            (widget) => widget is CNCheckedMenuItem,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(CNPosterCard).first).width,
        greaterThan(originalWidth),
      );
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换列表'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNothing);
      expect(find.byType(ComicCover), findsNothing);
      expect(find.text('库内卷数'), findsOneWidget);
      expect(find.text('进度'), findsOneWidget);
      Finder row(String name) => find.byKey(ValueKey<Object>(SeriesId(name)));
      expect(
        tester.getTopLeft(row('Beta')).dy,
        lessThan(tester.getTopLeft(row('Alpha')).dy),
      );
      expect(tester.getSize(row('Beta')).height, lessThan(48));
      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle(const Duration(milliseconds: 350));
      final cover = find.byType(ComicCover);
      expect(cover, findsOneWidget);
      expect(
        tester.widget<ComicCover>(cover).document.id,
        const DocumentId('Beta'),
      );
      expect(
        tester.getTopLeft(cover).dx,
        greaterThan(tester.getTopRight(row('Beta')).dx),
      );
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text('书名'),
          matching: find.byWidgetPredicate(
            (widget) => widget is CNCheckedMenuItem,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(row('Alpha')).dy,
        lessThan(tester.getTopLeft(row('Beta')).dy),
      );
      expect(
        tester.widget<ComicCover>(cover).document.id,
        const DocumentId('Beta'),
      );
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle(const Duration(milliseconds: 350));
      expect(
        tester.widget<ComicCover>(cover).document.id,
        const DocumentId('Alpha'),
      );
      await tester.longPress(row('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看卷册与书架'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha volume'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换网格'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      expect(catalog.entries.map((e) => e.document.id), ids);
      expect(catalog.entries.every((e) => e.progress == null), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('list columns can be set separately for series and books', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final preferences = AppPreferencesStore();
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      ComicNotesApp(
        appPreferences: preferences,
        catalog: MemoryLibraryCatalog([
          LibraryEntry(
            series: Series(id: const SeriesId('a'), title: '漫画', author: '漫画家'),
            publication: const Publication(
              id: PublicationId('a'),
              seriesId: SeriesId('a'),
              title: '第 1 卷',
            ),
            document: Document(
              id: const DocumentId('a'),
              format: DocumentFormat.cbz,
              pageCount: 2,
            ),
          ),
        ]),
      ),
    );

    Future<void> openMenu() async {
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
    }

    Future<void> openColumns() async {
      await openMenu();
      await tester.tap(find.text('显示栏目…'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    await openMenu();
    expect(find.text('显示栏目…'), findsNothing);
    await tester.tap(find.text('切换列表'));
    await tester.pumpAndSettle();
    expect(find.text('作者'), findsNothing);

    await openColumns();
    await tester.tap(find.byTooltip('自定义库内卷数'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '卷数');
    await tester.enterText(find.byType(TextField).last, '共 {值} 卷');
    await tester.pumpAndSettle();
    expect(find.text('共 12 卷'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('自定义进度'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '阅读 {百分比}%');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('卷数'), findsOneWidget);
    expect(find.text('共 1 卷'), findsOneWidget);
    expect(find.text('阅读 0%'), findsOneWidget);
    expect(preferences.value.visibleSeriesColumns, isNull);
    expect(preferences.value.singleBookColumnStyles, isEmpty);

    await openColumns();
    await tester.tap(find.widgetWithText(CheckboxListTile, '进度'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('进度'), findsNothing);
    expect(find.text('作者'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(LibraryTable<SeriesSummary>),
        matching: find.byWidgetPredicate(
          (widget) => widget is Scrollbar && widget.thumbVisibility == true,
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('单本'));
    await tester.pumpAndSettle();
    expect(find.text('进度'), findsOneWidget);
    await openColumns();
    await tester.tap(find.widgetWithText(CheckboxListTile, '格式'));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(preferences.value.visibleSingleBookColumns, isNull);
    await openColumns();
    await tester.tap(find.widgetWithText(CheckboxListTile, '格式'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('格式'), findsNothing);
    expect(preferences.value.visibleSingleBookColumns, isNotNull);

    await tester.tap(find.text('系列'));
    await tester.pumpAndSettle();
    expect(find.text('进度'), findsNothing);
    await openColumns();
    await tester.tap(find.text('恢复自动'));
    await tester.pumpAndSettle();
    expect(find.text('进度'), findsOneWidget);
    expect(find.text('共 1 卷'), findsOneWidget);
    expect(preferences.value.visibleSeriesColumns, isNull);
    expect(preferences.value.visibleSingleBookColumns, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('library toolbar remains usable at 800px width', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ComicNotesApp(catalog: MemoryLibraryCatalog()));
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('导入漫画').hitTestable(), findsOneWidget);
    expect(find.byTooltip('书库选项').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
