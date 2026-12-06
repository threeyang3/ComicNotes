import 'dart:ui' show PointerDeviceKind;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/library_table.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_detail_screen.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes/features/upload/baidu_import_upload.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show LocalStorageSource, OfflineFiles;
import 'package:comicnotes_sources/testing/fake_remote_storage_source.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets('artbook destination shows standalone and related collections', (
    tester,
  ) async {
    final original = Series(id: const SeriesId('sea'), title: '海风作品');
    final creator = Series(id: const SeriesId('studio'), title: '独立工作室');
    LibraryEntry book(
      Series series,
      String id,
      String title,
      PublicationType type,
    ) => LibraryEntry(
      series: series,
      publication: Publication(
        id: PublicationId(id),
        seriesId: series.id,
        title: title,
        type: type,
        number: 1,
      ),
      document: Document(
        id: DocumentId(id),
        format: DocumentFormat.cbz,
        pageCount: 8,
      ),
    );
    final comic = book(original, 'comic', '海风正篇', PublicationType.volume);
    final artbook = book(original, 'sea-art', '海风画册', PublicationType.artbook);
    final standalone = book(
      creator,
      'studio-art',
      '工作室画册',
      PublicationType.artbook,
    );
    final database = MemoryLibraryCatalog([comic, artbook, standalone]);
    final preferences = AppPreferencesStore()
      ..setStartupPage(AppStartupPage.library);
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      ComicNotesApp(catalog: database, appPreferences: preferences),
    );
    await tester.pumpAndSettle();

    await tapLibrarySidebar(tester, '画集');
    await tester.pumpAndSettle();
    expect(find.text('海风画册'), findsOneWidget);
    expect(find.text('工作室画册'), findsOneWidget);
    expect(find.text('海风正篇'), findsNothing);
    await tester.tap(find.text('海风画册'));
    await tester.pumpAndSettle();
    final detail = tester.widget<SeriesDetailScreen>(
      find.byType(SeriesDetailScreen),
    );
    expect(detail.summary.series.id, original.id);
    expect(detail.summary.documents.map((entry) => entry.document.id), [
      artbook.document.id,
    ]);
    expect(
      database.browseDocument(comic.document.id)?.publication.type,
      PublicationType.volume,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('series detail reuses committed summaries and shelf membership', (
    tester,
  ) async {
    final db = sqlite3.openInMemory();
    final catalog = _CountingSeriesCatalog(db);
    addTearDown(catalog.close);
    final preferences = AppPreferencesStore()
      ..setStartupPage(AppStartupPage.library);
    addTearDown(preferences.dispose);
    final preparations = RemotePreparationController(
      catalog: catalog,
      registry: SourceRegistry([]),
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      openRaw: (id) async => throw StateError('Unexpected open: $id'),
    );
    addTearDown(preparations.dispose);
    final series = Series(id: const SeriesId('live-detail'), title: '当前作品');
    catalog.add(
      LibraryEntry(
        series: series,
        publication: const Publication(
          id: PublicationId('live-detail-volume'),
          seriesId: SeriesId('live-detail'),
          title: '第一卷',
        ),
        document: Document(
          id: const DocumentId('live-detail-file'),
          format: DocumentFormat.cbz,
          pageCount: 11,
        ),
      ),
    );
    // A complete related file lets the fixture also exercise document writes
    // made by background metadata preparation.
    const unrelatedSeries = SeriesId('unrelated-detail');
    catalog.add(
      LibraryEntry(
        series: Series(id: unrelatedSeries, title: '后台作品'),
        publication: const Publication(
          id: PublicationId('unrelated-volume'),
          seriesId: unrelatedSeries,
          title: '第一卷',
        ),
        document: Document(
          id: const DocumentId('unrelated-file'),
          format: DocumentFormat.cbz,
          pageCount: 5,
        ),
      ),
    );
    const selected = ShelfId('detail-selected');
    const other = ShelfId('detail-other');
    const empty = ShelfId('detail-empty');
    catalog.saveShelf(
      Shelf(id: selected, title: '当前书架'),
      initialSeries: series.id,
    );
    catalog.saveShelf(
      Shelf(id: other, title: '其他书架'),
      initialSeries: unrelatedSeries,
    );
    catalog.saveShelf(Shelf(id: empty, title: '空书架'));
    catalog.setSeriesOnShelf(selected, unrelatedSeries, true);

    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        appPreferences: preferences,
        preparations: preparations,
      ),
    );
    await tester.pumpAndSettle();
    final listQueriesBeforeDetail = catalog.shelfListQueries;
    await tester.tap(find.text(series.title));
    await tester.pumpAndSettle();
    final initial = catalog.summaryQueries;
    expect(initial, 1);
    expect(catalog.shelfListQueries - listQueriesBeforeDetail, 1);
    expect(catalog.shelfMembershipQueries, 1);
    expect(catalog.shelfMembershipRows, 1);
    expect(catalog.fullShelfQueries, 0);
    SeriesDetailScreen detail() =>
        tester.widget(find.byType(SeriesDetailScreen));
    expect(
      detail().shelves.map((shelf) => shelf.id),
      unorderedEquals([selected, other, empty]),
    );
    expect(detail().seriesShelves, {selected});

    for (final layout in SeriesVolumeCaptionLayout.values) {
      db.execute('UPDATE documents SET title=? WHERE id=?', [
        '后台更新 ${layout.name}',
        'unrelated-file',
      ]);
      preparations.schedule();
      preferences.setSeriesVolumeCaptionLayout(layout);
      await tester.pumpAndSettle();
    }
    expect(catalog.summaryQueries, initial);
    expect(catalog.shelfMembershipQueries, 1);
    expect(catalog.shelfMembershipRows, 1);
    expect(catalog.fullShelfQueries, 0);

    db.execute('BEGIN');
    db.execute('UPDATE series SET title=? WHERE id=?', [
      '回滚名称',
      series.id.value,
    ]);
    catalog.setSeriesOnShelf(other, series.id, true);
    preparations.schedule();
    await tester.pumpAndSettle();
    expect(detail().seriesShelves, {selected});
    db.execute('ROLLBACK');
    await tester.pumpAndSettle();
    expect(seriesDetailTitle('回滚名称'), findsNothing);
    expect(catalog.summaryQueries, initial);
    expect(detail().seriesShelves, {selected});
    expect(catalog.shelfMembershipQueries, 1);

    db.execute('BEGIN');
    db.execute('UPDATE series SET title=? WHERE id=?', [
      '新名称',
      series.id.value,
    ]);
    preparations.schedule();
    await tester.pumpAndSettle();
    expect(seriesDetailTitle(series.title), findsOneWidget);
    expect(seriesDetailTitle('新名称'), findsNothing);
    expect(catalog.summaryQueries, initial);
    db.execute('COMMIT');
    await tester.pumpAndSettle();
    expect(seriesDetailTitle('新名称'), findsOneWidget);
    expect(catalog.summaryQueries, initial + 1);
    expect(catalog.shelfMembershipQueries, 1);

    // Include raw writes as used by organization sync and undo.
    db.execute('BEGIN');
    db.execute('INSERT INTO shelf_series (shelf_id, series_id) VALUES (?,?)', [
      other.value,
      series.id.value,
    ]);
    db.execute('UPDATE shelves SET title=? WHERE id=?', ['新书架名称', empty.value]);
    await tester.pumpAndSettle();
    expect(detail().seriesShelves, {selected});
    db.execute('COMMIT');
    await tester.pumpAndSettle();
    expect(detail().seriesShelves, {selected, other});
    expect(
      detail().shelves.singleWhere((shelf) => shelf.id == empty).title,
      '新书架名称',
    );
    expect(catalog.summaryQueries, initial + 1);
    expect(catalog.shelfMembershipQueries, 2);
    expect(catalog.shelfMembershipRows, 3);

    catalog.deleteShelf(selected);
    await tester.pumpAndSettle();
    expect(detail().seriesShelves, {other});
    expect(
      detail().shelves.map((shelf) => shelf.id),
      unorderedEquals([other, empty]),
    );
    expect(catalog.shelfMembershipQueries, 3);
    expect(catalog.shelfMembershipRows, 4);
    expect(catalog.fullShelfQueries, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'desktop series titles appear at the bottom of the cover on hover',
    (tester) async {
      final series = Series(id: const SeriesId('hover'), title: '悬停作品');
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog([
            LibraryEntry(
              series: series,
              publication: const Publication(
                id: PublicationId('hover-volume'),
                seriesId: SeriesId('hover'),
                title: '第 1 卷',
                number: 1,
              ),
              document: Document(
                id: const DocumentId('hover-document'),
                format: DocumentFormat.cbz,
                pageCount: 10,
              ),
            ),
          ]),
        ),
      );
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();

      final title = find.text(series.title);
      final cover = find.byType(ComicCover);
      final metadata = find.text('共 1 卷');
      expect(title, findsNothing);
      expect(metadata, findsOneWidget);
      expect(find.text('系列未读'), findsOneWidget);
      final coverRect = tester.getRect(cover);
      final highlight = find.byKey(const ValueKey('poster-cover-highlight'));
      expect(tester.getTopLeft(metadata).dy - coverRect.bottom, lessThan(16));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: coverRect.center);
      await tester.pumpAndSettle();
      final titleRect = tester.getRect(title);
      expect(tester.getRect(highlight), coverRect);
      expect(titleRect.top, greaterThan(coverRect.center.dy));
      expect(titleRect.bottom, lessThanOrEqualTo(coverRect.bottom));

      await mouse.moveTo(tester.getCenter(metadata));
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(highlight, findsNothing);
      await mouse.removePointer();

      final focus = Focus.of(tester.element(cover));
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      focus.unfocus();
      await tester.pumpAndSettle();
      expect(title, findsNothing);

      await tester.tap(cover);
      await tester.pumpAndSettle();
      expect(seriesDetailTitle(series.title), findsOneWidget);
      expect(find.byType(CNPosterCard), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('series separates the latest reread from overall progress', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final series = Series(id: const SeriesId('reread'), title: '重读的系列');
    final catalog = MemoryLibraryCatalog([
      for (final (volume, edition, page, completed, day) in [
        (1, '台版', 99, true, 1),
        (5, '台版', 49, false, 2),
        (5, '日版', 9, true, 3),
        (6, '台版', null, false, 4),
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
            id: DocumentId('$volume-$edition'),
            format: DocumentFormat.cbz,
            pageCount: 100,
          ),
          edition: edition,
          progress: page == null
              ? null
              : DocumentProgress(
                  documentId: DocumentId('$volume-$edition'),
                  pageIndex: page,
                  completed: completed,
                  updatedAt: DateTime.utc(2026, 11, day),
                ),
        ),
    ]);
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('书库选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小封面'));
    await tester.pumpAndSettle();

    final card = find.byType(CNPosterCard);
    Finder inCard(Finder matching) =>
        find.descendant(of: card, matching: matching);
    expect(inCard(find.text('第 5 卷')), findsOneWidget);
    expect(inCard(find.text('日')), findsOneWidget);
    expect(inCard(find.text('10%')), findsOneWidget);
    expect(inCard(find.text('系列 67% · 3 卷')), findsOneWidget);
    expect(
      tester
          .renderObject<RenderParagraph>(inCard(find.text('10%')))
          .didExceedMaxLines,
      isFalse,
    );
    final progressBar = tester.widget<CNProgressBar>(
      inCard(find.byType(CNProgressBar)),
    );
    expect(progressBar.value, closeTo(2 / 3, .001));
    expect(progressBar.semanticLabel, '系列进度');

    await tester.tap(find.byTooltip('切换到列表视图'));
    await tester.pumpAndSettle();
    expect(find.text('最近读到'), findsOneWidget);
    expect(find.text('第 5 卷 · 10%'), findsOneWidget);
    expect(find.text('日'), findsOneWidget);
    expect(find.text('系列进度'), findsOneWidget);
    expect(find.text('67%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
    const longTitle = '第 1 卷 · 漫长旅途的开端';
    final source = FakeRemoteStorageSource();
    final catalog = MemoryLibraryCatalog([
      for (final (id, edition, volume) in [
        (tw, '台版', 1),
        (jp, '日版', 1),
        (const DocumentId('tw2'), '台版 · 电子版', 2),
      ])
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId('volume-$volume'),
            seriesId: series.id,
            title: volume == 1 ? longTitle : '第 $volume 卷',
            type: PublicationType.volume,
            number: volume,
            hasDisplayTitle: volume == 1,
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
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text(series.title));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('全部版本'));
    await tester.tap(find.text('全部版本'));
    await tester.pumpAndSettle();
    Finder inVolume(DocumentId id, Finder matching) =>
        find.descendant(of: find.byKey(ValueKey(id)), matching: matching);
    final progressLabel = inVolume(tw, find.text('123 / 163'));
    expect(progressLabel, findsOneWidget);
    expect(tester.widget<Text>(progressLabel).semanticsLabel, '第 123 / 163 页');
    expect(inVolume(tw, find.text('163 页')), findsNothing);
    expect(inVolume(jp, find.text('163 页')), findsOneWidget);
    final volumeTitle = inVolume(tw, find.text(longTitle));
    final titleParagraph = tester.renderObject<RenderParagraph>(volumeTitle);
    expect(
      titleParagraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: longTitle.length),
          )
          .map((box) => box.top)
          .toSet(),
      hasLength(2),
    );
    expect(
      titleParagraph.didExceedMaxLines,
      isFalse,
      reason:
          'Title ${titleParagraph.size} in '
          'card ${tester.getSize(find.byKey(const ValueKey(tw)))}',
    );
    final tags = find.byType(EditionTag);
    final readTags = tester.getRect(inVolume(tw, tags));
    final unreadTags = tester.getRect(inVolume(jp, tags));
    expect(readTags.top, greaterThan(tester.getRect(progressLabel).bottom));
    expect(
      unreadTags.top,
      greaterThan(tester.getRect(inVolume(jp, find.text('163 页'))).bottom),
    );
    expect(readTags.bottom, closeTo(unreadTags.bottom, .5));
    final progressParagraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: progressLabel, matching: find.byType(RichText)),
    );
    expect(
      progressParagraph.didExceedMaxLines,
      isFalse,
      reason:
          'Progress label: ${tester.getSize(progressLabel)}; '
          'card: ${tester.getSize(find.byKey(const ValueKey(tw)))}',
    );
    expect(inVolume(jp, find.byType(LinearProgressIndicator)), findsNothing);
    expect(
      inVolume(const DocumentId('tw2'), find.text('2 / 163')),
      findsOneWidget,
    );
    for (final item in [
      find.byType(ComicCover),
      find.text(longTitle),
      find.byTooltip('标为已读'),
      find.byTooltip('加入队列'),
    ]) {
      expect(
        tester.getTopLeft(inVolume(tw, item)).dy,
        tester.getTopLeft(inVolume(jp, item)).dy,
      );
    }
    final cover = tester.getRect(inVolume(tw, find.byType(ComicCover)));
    final download = tester.getRect(inVolume(tw, find.byTooltip('加入队列')));
    final card = tester.getRect(find.byKey(const ValueKey(tw)));
    expect(card.right - download.right, inInclusiveRange(4, 12));
    expect(download.center.dy, inInclusiveRange(cover.top, cover.bottom));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: cover.center);
    await tester.pumpAndSettle();
    final info = tester.getRect(inVolume(tw, find.byTooltip('文件详情')));
    final read = tester.getRect(inVolume(tw, find.byTooltip('标为已读')));
    expect(info.center.dx, read.center.dx);
    expect(read.center.dx, download.center.dx);
    expect(info.bottom, lessThanOrEqualTo(read.top));
    expect(read.bottom, lessThanOrEqualTo(download.top));
    expect(tester.getRect(inVolume(tw, find.byTooltip('加入队列'))), download);
    expect(tester.getRect(inVolume(tw, tags)), readTags);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(find.text('尚未下载'), findsNothing);
    expect(find.text('加入队列'), findsNothing);
    final header = find.byType(SeriesDetailCoverRail);
    Finder inHeader(String label) =>
        find.descendant(of: header, matching: find.text(label));
    expect(inHeader('日'), findsOneWidget);
    expect(inHeader('台'), findsOneWidget);
    expect(inHeader('电'), findsOneWidget);
    expect(inHeader('未读'), findsNothing);
    expect(inVolume(const DocumentId('tw2'), find.text('电')), findsOneWidget);
    expect(inHeader('在读 · 已读 0 / 2 卷'), findsOneWidget);
    await tester.tap(inVolume(tw, find.byTooltip('标为已读')));
    await tester.pumpAndSettle();
    expect(inHeader('在读 · 已读 1 / 2 卷'), findsOneWidget);
    expect(inHeader('未读'), findsNothing);
    expect(progressLabel, findsOneWidget);
    expect(catalog.browseDocument(tw)!.progress!.pageIndex, 122);
    await tester.tap(inVolume(tw, find.byTooltip('标为未读')));
    await tester.pumpAndSettle();
    expect(catalog.browseDocument(tw)!.isRead, isFalse);
    expect(catalog.browseDocument(tw)!.progress!.pageIndex, 122);
    expect(progressLabel, findsOneWidget);

    preferences.setSeriesVolumeLayout(SeriesVolumeLayout.compact);
    await tester.pumpAndSettle();
    final readButton = inVolume(tw, find.byTooltip('标为已读'));
    final cloudButton = inVolume(tw, find.byTooltip('加入队列'));
    expect(tester.widget<Text>(volumeTitle).maxLines, 1);
    final compactRead = tester.getRect(readButton);
    final compactDownload = tester.getRect(cloudButton);
    expect(compactRead.center.dx, compactDownload.center.dx);
    expect(compactRead.bottom, lessThanOrEqualTo(compactDownload.top));
    expect(compactRead.size, const Size(30, 22));
    expect(compactDownload.size, const Size(30, 22));
    final compactCard = find.byKey(const ValueKey(tw));
    final compactTile = inVolume(tw, find.byType(ListTile));
    final compactHeight = tester.getSize(compactTile).height;
    expect(compactHeight, lessThanOrEqualTo(74));
    expect(compactHeight, lessThan(card.height - 20));
    await mouse.addPointer(location: tester.getCenter(compactCard));
    await tester.pumpAndSettle();
    final compactInfo = tester.getRect(inVolume(tw, find.byTooltip('文件详情')));
    expect(compactInfo.center.dx, compactRead.center.dx);
    expect(compactInfo.bottom, lessThanOrEqualTo(compactRead.top));
    expect(tester.getRect(readButton), compactRead);
    expect(tester.getRect(cloudButton), compactDownload);
    expect(tester.getSize(compactTile).height, compactHeight);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    final tagGap =
        tester.getTopLeft(inVolume(tw, tags)).dy -
        tester.getBottomLeft(progressLabel).dy;
    expect(tagGap, inInclusiveRange(0, 8));
    double tagBottomInset(DocumentId id) =>
        tester.getRect(inVolume(id, find.byType(ListTile))).bottom -
        tester.getRect(inVolume(id, tags)).bottom;
    expect(tagBottomInset(tw), closeTo(tagBottomInset(jp), .5));

    final unreadTile = inVolume(jp, find.byType(ListTile));
    final unreadColor = tester.widget<ListTile>(unreadTile).tileColor;
    preferences.setVolumeReadingStyle(VolumeReadingStyle.tinted);
    await tester.pumpAndSettle();
    final readTile = inVolume(tw, find.byType(ListTile));
    expect(readButton, findsNothing);
    expect(inVolume(tw, find.text('未读')), findsOneWidget);
    expect(inVolume(tw, find.text('未读 · 163 页')), findsNothing);
    expect(inVolume(jp, find.text('未读 · 163 页')), findsOneWidget);
    expect(
      inVolume(
        tw,
        find.byWidgetPredicate((w) => w is EditionTag && w.label == '台版'),
      ),
      findsOneWidget,
    );
    final readingTile = inVolume(
      const DocumentId('tw2'),
      find.byType(ListTile),
    );
    expect(inVolume(const DocumentId('tw2'), find.text('在读')), findsOneWidget);
    expect(tester.widget<ListTile>(readingTile).tileColor, isNot(unreadColor));
    expect(tester.widget<ListTile>(unreadTile).tileColor, unreadColor);
    await tester.tap(readTile, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('标为已读'));
    await tester.pumpAndSettle();
    expect(inVolume(tw, find.text('已读')), findsOneWidget);
    expect(inVolume(tw, find.text('已读 · 163 页')), findsNothing);
    expect(progressLabel, findsOneWidget);

    final galleryCover = inVolume(
      tw,
      find.byKey(const ValueKey('series-gallery-cover')),
    );
    var previousWidth = 0.0;
    for (final layout in [
      SeriesVolumeLayout.gallerySmall,
      SeriesVolumeLayout.galleryMedium,
      SeriesVolumeLayout.galleryLarge,
    ]) {
      preferences.setSeriesVolumeLayout(layout);
      await tester.pumpAndSettle();
      expect(galleryCover, findsOneWidget);
      expect(inVolume(tw, find.text(longTitle)), findsNothing);
      expect(
        inVolume(tw, find.byType(LinearProgressIndicator)),
        findsOneWidget,
      );
      expect(inVolume(tw, find.byTooltip('加入队列')), findsOneWidget);
      expect(
        tester.getTopLeft(inVolume(tw, tags)).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(galleryCover).dy),
      );
      final width = tester.getSize(galleryCover).width;
      expect(width, greaterThan(previousWidth));
      previousWidth = width;
    }
    preferences.setSeriesVolumeLayout(SeriesVolumeLayout.gallerySmall);
    preferences.setVolumeReadingStyle(VolumeReadingStyle.buttons);
    await tester.pumpAndSettle();
    final galleryBounds = tester.getRect(galleryCover);
    final galleryReadButton = inVolume(tw, find.byTooltip('标为未读'));
    final galleryRead = tester.getRect(galleryReadButton);
    final galleryDownload = tester.getRect(cloudButton);
    expect(galleryRead.top, closeTo(galleryBounds.top, .5));
    expect(galleryRead.right, closeTo(galleryBounds.right, .5));
    expect(galleryDownload.right, closeTo(galleryBounds.right, .5));
    expect(galleryRead.size, const Size(30, 24));
    expect(galleryDownload.size, const Size(30, 24));
    expect(galleryDownload.top - galleryRead.bottom, closeTo(2, .5));
    expect(galleryReadButton.hitTestable(), findsOneWidget);
    expect(cloudButton.hitTestable(), findsOneWidget);
    final coverActions = inVolume(
      tw,
      find.byKey(const ValueKey('volume-card-actions')),
    );
    expect(
      find.descendant(
        of: coverActions,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && (widget.color?.a ?? 0) > 0,
        ),
      ),
      findsNothing,
    );
    await mouse.addPointer(location: tester.getCenter(galleryCover));
    await tester.pumpAndSettle();
    final galleryInfo = tester.getRect(inVolume(tw, find.byTooltip('文件详情')));
    expect(galleryInfo.center.dx, galleryDownload.center.dx);
    expect(galleryRead.center.dx, galleryDownload.center.dx);
    expect(galleryRead.bottom, lessThanOrEqualTo(galleryDownload.top));
    expect(galleryDownload.bottom, lessThanOrEqualTo(galleryInfo.top));
    expect(tester.getRect(galleryReadButton), galleryRead);
    expect(tester.getRect(cloudButton), galleryDownload);
    await mouse.removePointer();
    preferences.setSeriesVolumeLayout(SeriesVolumeLayout.compact);

    preferences.setSeriesReadingStatusSource(SeriesReadingStatusSource.bangumi);
    await tester.pumpAndSettle();
    expect(inHeader('日'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('local-only volume offers upload after confirmation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    final series = Series(id: const SeriesId('local'), title: '本机漫画');
    const local = DocumentId('local-only');
    const cloud = DocumentId('cloud-copy');
    for (final (id, volume) in [(local, 1), (cloud, 2)]) {
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId('volume-$volume'),
            seriesId: series.id,
            title: '第 $volume 卷',
            number: volume,
          ),
          document: Document(
            id: id,
            format: DocumentFormat.cbz,
            pageCount: 2,
            fingerprint: 'a' * 64,
          ),
          replica: DocumentReplica(
            id: DocumentReplicaId('copy-${id.value}'),
            documentId: id,
            sourceId: const SourceId('local'),
            locator: SourceLocator('/fixture/${id.value}.cbz'),
            kind: DocumentReplicaKind.managedLocal,
          ),
        ),
      );
    }
    catalog.mergeRemoteReferences([
      LibraryRemoteReference(
        documentId: cloud.value,
        provider: 'baidu',
        accountId: '123',
        fileId: '456',
      ),
    ]);
    db.execute('INSERT INTO baidu_upload_target VALUES (1,?,?,?,1)', [
      'disconnected-source',
      BaiduImportUploadController.accountKey('123'),
      '/漫画',
    ]);
    final upload = BaiduImportUploadController(
      database: db,
      catalog: catalog,
      replicas: SqliteDocumentStore(db),
      accounts: SqliteSourceAccountStore(db),
      registry: SourceRegistry([const LocalStorageSource()]),
      documentsDirectory: '/fixture',
    );
    addTearDown(upload.dispose);
    final preferences = AppPreferencesStore()
      ..setSeriesVolumeLayout(SeriesVolumeLayout.comfortable);
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        appPreferences: preferences,
        baiduImportUpload: upload,
      ),
    );
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text(series.title));
    await tester.pumpAndSettle();
    final icon = find.byTooltip('上传到百度网盘');
    expect(icon, findsOneWidget);
    expect(
      find.ancestor(of: icon, matching: find.byKey(const ValueKey(local))),
      findsOneWidget,
    );
    expect(find.byTooltip('尚未上传网盘'), findsNothing);
    expect(upload.jobs, isEmpty);
    final row = find.byKey(const ValueKey(local));
    final localMark = find.descendant(
      of: row,
      matching: find.byTooltip('本地导入'),
    );
    final uploadCenter = tester.getCenter(icon);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(row));
    await tester.pumpAndSettle();
    final details = find.descendant(of: row, matching: find.byTooltip('文件详情'));
    final read = find.descendant(of: row, matching: find.byTooltip('标为已读'));
    final bounds = [
      for (final action in [details, read, icon, localMark])
        tester.getRect(action),
    ];
    for (var i = 0; i < bounds.length; i++) {
      expect(bounds[i].center.dy, closeTo(uploadCenter.dy, .5));
      if (i == 0) continue;
      expect(bounds[i].left, greaterThanOrEqualTo(bounds[i - 1].right));
    }
    for (final action in [details, read, icon]) {
      expect(action.hitTestable(), findsOneWidget);
    }
    expect(tester.getCenter(icon), uploadCenter);
    await mouse.removePointer();
    await tester.tap(icon);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(upload.jobs, isEmpty);
    await tester.tap(icon);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入上传队列'));
    await tester.pumpAndSettle();
    expect(upload.jobs.single.documentId, local);
    expect(upload.jobs.single.state, BaiduImportUploadState.queued);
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
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      final originalWidth = tester
          .getSize(find.byType(CNPosterCard).first)
          .width;
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      expect(find.text('切换网格'), findsNothing);
      expect(find.text('切换列表'), findsNothing);
      await tester.tap(
        find.ancestor(
          of: find.text('大封面'),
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
      await tester.tap(find.byTooltip('切换到列表视图'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNothing);
      expect(find.byType(ComicCover), findsNothing);
      expect(find.text('库内卷数'), findsOneWidget);
      expect(find.text('最近读到'), findsOneWidget);
      expect(find.text('系列进度'), findsOneWidget);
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
        greaterThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('library-preview-resize')))
              .dx,
        ),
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
      await tester.tap(find.text('查看作品详情'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha volume'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到画廊视图'));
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
              pageCount: 20,
            ),
            edition: '台版',
            progress: DocumentProgress(
              documentId: const DocumentId('a'),
              pageIndex: 0,
              updatedAt: DateTime.utc(2026),
              completed: true,
            ),
          ),
        ]),
      ),
    );

    Future<void> openColumns() async {
      final toolbar = find.byKey(const ValueKey('library-browse-controls'));
      final columns = find.descendant(
        of: toolbar,
        matching: find.byKey(const ValueKey('library-table-columns')),
      );
      await tester.tap(columns);
      await tester.pumpAndSettle();
    }

    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到单本'));
    await tester.pumpAndSettle();
    expect(find.text('台'), findsOneWidget);
    expect(find.text('5%'), findsOneWidget);
    expect(find.textContaining('CBZ'), findsNothing);
    await tester.tap(find.byTooltip('切换到系列'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-table-columns')), findsNothing);
    await tester.tap(find.byTooltip('切换到列表视图'));
    await tester.pumpAndSettle();
    expect(find.text('作者'), findsNothing);

    final filter = find.descendant(
      of: find.byKey(const ValueKey('library-browse-controls')),
      matching: find.byKey(const ValueKey('library-table-filters')),
    );
    final columnButton = find.byKey(const ValueKey('library-table-columns'));
    expect(tester.getCenter(filter).dy, tester.getCenter(columnButton).dy);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加条件'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '无结果');
    await tester.pump();
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    expect(find.text('没有符合筛选条件的漫画'), findsOneWidget);
    expect(find.byTooltip('筛选（1）'), findsOneWidget);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('没有符合筛选条件的漫画'), findsNothing);

    await openColumns();
    await tester.tap(
      find.byKey(const ValueKey('library-column-style-volumes')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '卷数');
    await tester.enterText(find.byType(TextField).last, '共 {值} 卷');
    await tester.pumpAndSettle();
    expect(find.text('共 12 卷'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('library-column-style-progress')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '阅读 {百分比}%');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('卷数'), findsOneWidget);
    expect(find.text('共 1 卷'), findsOneWidget);
    expect(find.text('阅读 100%'), findsOneWidget);
    expect(preferences.value.visibleSeriesColumns, isNull);
    expect(preferences.value.singleBookColumnStyles, isEmpty);

    await openColumns();
    final linkHandle = find.byKey(
      const ValueKey('library-column-reorder-relatedLinks'),
    );
    final statusHandle = find.byKey(
      const ValueKey('library-column-reorder-publicationStatus'),
    );
    final distance =
        tester.getCenter(statusHandle).dy - tester.getCenter(linkHandle).dy;
    await tester.drag(linkHandle, Offset(0, distance - 8));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('library-column-visible-progress')),
    );
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('系列进度'), findsNothing);
    expect(preferences.value.seriesColumnOrder.first, 'relatedLinks');
    final linkHeader = find.byKey(
      const ValueKey('library-column-header-relatedLinks'),
    );
    final statusHeader = find.byKey(
      const ValueKey('library-column-header-publicationStatus'),
    );
    expect(
      tester.getTopLeft(linkHeader).dx,
      lessThan(tester.getTopLeft(statusHeader).dx),
    );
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

    await tester.tap(find.byTooltip('切换到单本'));
    await tester.pumpAndSettle();
    expect(find.text('进度'), findsOneWidget);
    expect(find.text('5%'), findsOneWidget);
    expect(find.text('格式'), findsNothing);
    expect(find.text('CBZ'), findsNothing);
    await openColumns();
    await tester.tap(
      find.byKey(const ValueKey('library-column-visible-format')),
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(preferences.value.visibleSingleBookColumns, isNull);
    await openColumns();
    await tester.tap(
      find.byKey(const ValueKey('library-column-visible-format')),
    );
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('格式'), findsOneWidget);
    expect(find.text('CBZ'), findsOneWidget);
    expect(preferences.value.visibleSingleBookColumns, isNotNull);

    await tester.tap(find.byTooltip('切换到系列'));
    await tester.pumpAndSettle();
    expect(find.text('系列进度'), findsNothing);
    await openColumns();
    await tester.tap(find.text('恢复自动'));
    await tester.pumpAndSettle();
    expect(find.text('系列进度'), findsOneWidget);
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
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    expect(find.byTooltip('导入漫画').hitTestable(), findsOneWidget);
    expect(find.byTooltip('添加漫画'), findsNothing);
    for (final label in ['全部状态', '全部连载状态', '全部作者']) {
      expect(find.text(label), findsNothing);
    }
    final unitToggle = find.byKey(const ValueKey('library-unit-toggle'));
    expect(unitToggle.hitTestable(), findsOneWidget);
    expect(find.byTooltip('切换到单本'), findsOneWidget);
    expect(find.byTooltip('书库选项').hitTestable(), findsOneWidget);
    final controlsY = tester.getCenter(unitToggle).dy;
    for (final tooltip in ['筛选', '开启多选', '书库选项']) {
      expect(
        tester.getCenter(find.byTooltip(tooltip)).dy,
        closeTo(controlsY, 1),
      );
    }
    final title = find.byKey(const ValueKey('library-window-title'));
    expect(tester.widget<Text>(title).data, '漫画');
    expect(tester.widget<Text>(title).style?.fontSize, 19);
    final count = find.byKey(const ValueKey('library-window-count'));
    expect(tester.widget<Text>(count).data, '0 个系列');
    expect(
      tester.getTopLeft(count).dx,
      greaterThan(tester.getTopLeft(title).dx),
    );
    expect(find.text('0 个系列'), findsOneWidget);
    expect(find.byKey(const ValueKey('library-heading')), findsNothing);
    final search = find.byKey(const ValueKey('library-search-button'));
    final actions = find.byKey(const ValueKey('library-window-actions'));
    final toolbar = find.byKey(const ValueKey('library-window-toolbar'));
    expect(tester.getSize(toolbar).height, 44);
    expect(tester.getRect(toolbar).contains(tester.getCenter(actions)), isTrue);
    expect(tester.getRect(toolbar).contains(tester.getCenter(title)), isTrue);
    expect(tester.getRect(actions).right, closeTo(800 - 18, 1));
    expect(
      tester.getCenter(search).dx,
      greaterThan(tester.getCenter(unitToggle).dx),
    );
    expect(tester.getCenter(search).dy, closeTo(controlsY, 1));

    await tester.tap(unitToggle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换到系列'), findsOneWidget);
    expect(tester.widget<Text>(count).data, '0 本');
    expect(unitToggle.hitTestable(), findsOneWidget);
    await tester.tap(unitToggle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换到单本'), findsOneWidget);

    tester.view.physicalSize = const Size(480, 600);
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(search).dy,
      closeTo(tester.getCenter(unitToggle).dy, 1),
    );
    expect(tester.getRect(actions).right, closeTo(480 - 18, 1));
    expect(unitToggle.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _CountingSeriesCatalog extends SqliteLibraryCatalog {
  _CountingSeriesCatalog(super.database);

  int summaryQueries = 0;
  int shelfListQueries = 0;
  int shelfMembershipQueries = 0;
  int shelfMembershipRows = 0;
  int fullShelfQueries = 0;

  @override
  List<LibraryEntry> summariesForSeries(SeriesId id) {
    summaryQueries++;
    return super.summariesForSeries(id);
  }

  @override
  List<Shelf> get shelves {
    shelfListQueries++;
    return super.shelves;
  }

  @override
  Set<ShelfId> shelfIdsForSeries(SeriesId seriesId) {
    shelfMembershipQueries++;
    final ids = super.shelfIdsForSeries(seriesId);
    shelfMembershipRows += ids.length;
    return ids;
  }

  @override
  List<Series> seriesOnShelf(ShelfId id) {
    fullShelfQueries++;
    return super.seriesOnShelf(id);
  }
}
