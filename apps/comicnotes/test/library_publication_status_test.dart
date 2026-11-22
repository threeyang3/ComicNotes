import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/library/library_columns.dart';
import 'package:comicnotes/features/library/library_table.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/publication_status.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_cover.dart';
import 'package:comicnotes/features/library/series_editor.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  test('online publication status updates until the user changes it', () {
    final db = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    const id = SeriesId('online');
    catalog.add(_entry(Series(id: id, title: '在线作品'), 'online-volume'));
    final store = DiscoveryStore(db);

    expect(
      catalog.findSeries(id)!.publicationStatus,
      PublicationStatus.unknown,
    );
    store.applyMetadata(id.value, {'id': 42, 'publicationStatus': 'ongoing'});
    expect(
      catalog.findSeries(id)!.publicationStatus,
      PublicationStatus.ongoing,
    );
    store.applyMetadata(id.value, {'id': 42, 'publicationStatus': 'completed'});
    expect(
      catalog.findSeries(id)!.publicationStatus,
      PublicationStatus.completed,
    );

    catalog.saveSeries(
      Series(
        id: id,
        title: '在线作品',
        publicationStatus: PublicationStatus.ongoing,
      ),
    );
    store.applyMetadata(id.value, {'id': 42, 'publicationStatus': 'completed'});
    expect(store.metadata(id.value)!['publicationStatus'], 'completed');
    expect(
      catalog.findSeries(id)!.publicationStatus,
      PublicationStatus.ongoing,
    );
  });

  testWidgets(
    'cover visibility applies across the library without hiding status data',
    (tester) async {
      _setViewSize(tester);
      final app = AppPreferencesStore();
      addTearDown(app.dispose);
      final ongoing = Series(
        id: const SeriesId('ongoing'),
        title: '连载作品',
        publicationStatus: PublicationStatus.ongoing,
      );
      final completed = Series(
        id: const SeriesId('completed'),
        title: '完结作品',
        publicationStatus: PublicationStatus.completed,
      );
      final catalog = MemoryLibraryCatalog([
        _entry(ongoing, 'ongoing-volume'),
        _entry(completed, 'completed-volume'),
      ]);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, appPreferences: app),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PublicationStatusBadge), findsWidgets);

      app.setShowPublicationStatusOnCovers(false);
      await tester.pumpAndSettle();
      expect(find.byType(PublicationStatusBadge), findsNothing);
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      expect(find.byType(PublicationStatusBadge), findsNothing);
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      expect(find.byType(PublicationStatusBadge), findsNothing);
      app.setShowPublicationStatusOnCovers(true);
      await tester.pumpAndSettle();
      expect(find.byType(PublicationStatusBadge), findsNWidgets(2));
      app.setShowPublicationStatusOnCovers(false);
      await tester.pumpAndSettle();
      expect(find.byType(PublicationStatusBadge), findsNothing);

      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      await _selectFilter(tester, '筛选连载状态', '连载中');
      expect(find.byType(PublicationStatusBadge), findsNothing);
      final card = find.byWidgetPredicate(
        (widget) => widget is CNPosterCard && widget.title == ongoing.title,
      );
      expect(find.byType(CNPosterCard), findsOneWidget);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('series-publication-status-label')),
        findsOneWidget,
      );
      expect(find.text('连载状态：连载中'), findsNothing);
      expect(
        catalog.findSeries(ongoing.id)!.publicationStatus,
        PublicationStatus.ongoing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'editing publication status preserves the current custom file cover',
    (tester) async {
      _setViewSize(tester);
      final directory = Directory.systemTemp.createTempSync(
        'comicnotes-publication-status-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final cover = File('${directory.path}/custom.png')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a5x8AAAAASUVORK5CYII=',
          ),
        );
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      final series = Series(
        id: const SeriesId('custom-cover'),
        title: '自定义封面作品',
        coverUri: cover.uri,
        publicationStatus: PublicationStatus.completed,
      );
      catalog.add(_entry(series, 'custom-cover-volume'));
      bool? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  saved = await editSeries(context, catalog, series);
                },
                child: const Text('打开系列编辑'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开系列编辑'));
      await tester.pumpAndSettle();
      expect(find.text('当前自定义封面'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('series-publication-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('连载中').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(saved, isTrue);
      final updated = catalog.findSeries(series.id)!;
      expect(updated.publicationStatus, PublicationStatus.ongoing);
      expect(updated.coverUri, cover.uri);
      expect(cover.existsSync(), isTrue);
      DiscoveryStore(db).applyMetadata(series.id.value, {
        'id': 42,
        'publicationStatus': 'completed',
      });
      expect(
        catalog.findSeries(series.id)!.publicationStatus,
        PublicationStatus.ongoing,
      );
      expect(catalog.findSeries(series.id)!.coverUri, cover.uri);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('artbook artwork never inherits a mixed series cover badge', (
    tester,
  ) async {
    _setViewSize(tester);
    const artId = 'mixed-artbook';
    const comicId = 'comic-volume';
    final mixed = Series(
      id: const SeriesId('mixed-cover'),
      title: '山海来信',
      coverUri: seriesCoverUri(artId),
      publicationStatus: PublicationStatus.ongoing,
    );
    final comic = Series(
      id: const SeriesId('comic-cover'),
      title: '静海来信',
      publicationStatus: PublicationStatus.completed,
    );
    final catalog = MemoryLibraryCatalog([
      _entry(mixed, 'mixed-main'),
      _entry(mixed, artId, title: '山海画稿', type: PublicationType.artbook),
      _entry(comic, comicId),
    ]);
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));
    await tester.pumpAndSettle();

    void expectCover(
      Finder poster,
      String documentId, {
      PublicationStatus? status,
    }) {
      expect(poster, findsOneWidget);
      final cover = find.descendant(
        of: poster,
        matching: find.byType(ComicCover),
      );
      expect(
        tester.widget<ComicCover>(cover).document.id,
        DocumentId(documentId),
      );
      final badge = find.descendant(
        of: poster,
        matching: find.byWidgetPredicate(
          (widget) => widget is PublicationStatusBadge && widget.onCover,
        ),
      );
      if (status == null) {
        expect(badge, findsNothing);
      } else {
        expect(tester.widget<PublicationStatusBadge>(badge).status, status);
      }
    }

    final homeArt = find.byKey(ValueKey('home-recent-added:${mixed.id.value}'));
    final homeComic = find.byKey(
      ValueKey('home-recent-added:${comic.id.value}'),
    );
    await tester.ensureVisible(homeArt);
    await tester.pumpAndSettle();
    expectCover(homeArt, artId);
    expectCover(homeComic, comicId, status: PublicationStatus.completed);

    final mixedPoster = find.byKey(ValueKey('media-poster-${mixed.id.value}'));
    final comicPoster = find.byKey(ValueKey('media-poster-${comic.id.value}'));
    await tapLibraryDestination(tester, '媒体库');
    await tester.pumpAndSettle();
    expectCover(mixedPoster, artId);
    expectCover(comicPoster, comicId, status: PublicationStatus.completed);

    await tapLibrarySidebar(tester, '画集');
    await tester.pumpAndSettle();
    expectCover(mixedPoster, artId);
    await tester.tap(find.byKey(const ValueKey('library-unit-toggle')));
    await tester.pumpAndSettle();
    expectCover(find.byKey(const ValueKey(DocumentId(artId))), artId);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'artbook browsing includes references with their original titles and types',
    (tester) async {
      _setViewSize(tester);
      final series = Series(
        id: const SeriesId('mixed-reference'),
        title: '山海来信',
        publicationStatus: PublicationStatus.ongoing,
      );
      const mainId = 'reference-main';
      const galleryBooks = [
        ('reference-album', '山海画稿', PublicationType.artbook),
        ('reference-guide', '设定集', PublicationType.fanbook),
        ('reference-notes', '创作手记', PublicationType.other),
      ];
      final catalog = MemoryLibraryCatalog([
        _entry(series, mainId),
        for (final (id, title, type) in galleryBooks)
          _entry(series, id, title: title, type: type),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('library-unit-toggle'));
      final filter = find.byKey(const ValueKey('media-toggle-filters'));
      Finder book(String id) => find.byKey(ValueKey(DocumentId(id)));
      Finder badge(Finder card) => find.descendant(
        of: card,
        matching: find.byType(PublicationStatusBadge),
      );
      String cardTitle(Finder card) => tester
          .widget<CNPosterCard>(
            find.descendant(of: card, matching: find.byType(CNPosterCard)),
          )
          .title;
      Iterable<DocumentId> sectionDocuments() => tester
          .widget<MediaLibraryScreen>(find.byType(MediaLibraryScreen))
          .series
          .single
          .documents
          .map((entry) => entry.document.id);

      Future<void> expectNoStatusFilter() async {
        await tester.tap(filter);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('media-filter-popover')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('media-status-ongoing')),
          findsNothing,
        );
        await tester.tap(filter);
        await tester.pumpAndSettle();
      }

      await tapLibrarySidebar(tester, '画集');
      await tester.pumpAndSettle();
      expect(
        sectionDocuments(),
        unorderedEquals(galleryBooks.map((book) => DocumentId(book.$1))),
      );
      expect(find.byType(PublicationStatusBadge), findsNothing);
      await expectNoStatusFilter();

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(book(mainId), findsNothing);
      for (final (id, title, _) in galleryBooks) {
        expect(cardTitle(book(id)), title);
        expect(badge(book(id)), findsNothing);
      }
      await expectNoStatusFilter();

      await tester.tap(book('reference-guide'));
      await tester.pumpAndSettle();
      final detail = tester.widget<SeriesDetailHeader>(
        find.byType(SeriesDetailHeader),
      );
      expect(
        detail.summary.documents.map((entry) => entry.document.id),
        unorderedEquals(galleryBooks.map((book) => DocumentId(book.$1))),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(librarySectionManagement);
      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryScreen), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(book(mainId), findsNothing);
      for (final (id, title, _) in galleryBooks) {
        expect(cardTitle(book(id)), title);
        expect(badge(book(id)), findsNothing);
      }

      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      expect(sectionDocuments(), [const DocumentId(mainId)]);
      expect(find.byTooltip('切换到单本').hitTestable(), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(cardTitle(book(mainId)), '山海来信 · 第 1 卷');
      expect(badge(book(mainId)), findsOneWidget);
      for (final (id, _, type) in galleryBooks) {
        expect(book(id), findsNothing);
        expect(
          catalog.entries
              .singleWhere((entry) => entry.document.id.value == id)
              .publication
              .type,
          type,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the artbook section hides legacy serialization status across views and edits',
    (tester) async {
      _setViewSize(tester);
      final artbook = Series(
        id: const SeriesId('album'),
        title: '潮声画集',
        publicationStatus: PublicationStatus.completed,
      );
      final mixed = Series(
        id: const SeriesId('mixed'),
        title: '山海来信',
        publicationStatus: PublicationStatus.ongoing,
      );
      final catalog = MemoryLibraryCatalog([
        _entry(artbook, 'album', type: PublicationType.artbook, title: '潮声画集'),
        _entry(mixed, 'main'),
        _entry(mixed, 'art', type: PublicationType.artbook, title: '山海画稿'),
      ]);
      final app = AppPreferencesStore()
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, appPreferences: app),
      );
      await tester.pumpAndSettle();

      await tapLibrarySidebar(tester, '画集');
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      expect(find.byType(PublicationStatusBadge), findsNothing);
      await tester.tap(find.byKey(const ValueKey('media-toggle-filters')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('media-filter-popover')),
        findsOneWidget,
      );
      expect(find.text('连载'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('media-toggle-filters')));
      await tester.pumpAndSettle();
      await tester.tap(librarySectionManagement);
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      expect(find.byType(PublicationStatusBadge), findsNothing);

      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNPosterCard && widget.title == '山海画稿',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PublicationStatusBadge), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('series-workspace-page-metadata')),
      );
      await tester.pumpAndSettle();
      expect(find.text('本机资料'), findsOneWidget);
      expect(find.text('连载状态'), findsNothing);
      await tester.tap(find.text('编辑资料'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('series-publication-status')),
        findsNothing,
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        catalog.findSeries(mixed.id)?.publicationStatus,
        PublicationStatus.ongoing,
      );

      Navigator.of(tester.element(find.text('本机资料'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到列表视图'));
      await tester.pumpAndSettle();
      final seriesTable = tester.widget<LibraryTable<SeriesSummary>>(
        find.byType(LibraryTable<SeriesSummary>),
      );
      expect(
        seriesTable.columns.map((column) => column.column),
        isNot(contains(LibraryListColumn.publicationStatus)),
      );
      await tester.tap(find.byTooltip('栏目'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('library-column-visible-publicationStatus')),
        findsNothing,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      final bookTable = tester.widget<LibraryTable<LibraryEntry>>(
        find.byType(LibraryTable<LibraryEntry>),
      );
      expect(
        bookTable.columns.map((column) => column.column),
        isNot(contains(LibraryListColumn.publicationStatus)),
      );
      await tester.tap(find.byKey(const ValueKey('library-table-filters')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('publication-preset-all')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('reading-preset-all')), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-table-filters')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('publication-preset-ongoing')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final singleBooks in [false, true]) {
    testWidgets(
      '${singleBooks ? 'single-book' : 'series'} view combines publication and reading filters',
      (tester) async {
        _setViewSize(tester);
        final ongoing = Series(
          id: const SeriesId('ongoing'),
          title: '连载作品',
          publicationStatus: PublicationStatus.ongoing,
        );
        final completed = Series(
          id: const SeriesId('completed'),
          title: '完结作品',
          publicationStatus: PublicationStatus.completed,
        );
        final unknown = Series(id: const SeriesId('unknown'), title: '未知作品');
        final catalog = MemoryLibraryCatalog([
          _entry(ongoing, 'ongoing-unread'),
          _entry(completed, 'completed-unread'),
          _entry(completed, 'completed-read', number: 2, read: true),
          _entry(unknown, 'unknown-read', read: true),
        ]);
        await tester.pumpWidget(ComicNotesApp(catalog: catalog));
        await tapLibraryManagement(tester);
        await tester.pumpAndSettle();
        if (singleBooks) {
          await tester.tap(find.byTooltip('切换到单本'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('切换到列表视图'));
        await tester.pumpAndSettle();
        _expectDocuments(tester, singleBooks, [
          'ongoing-unread',
          'completed-unread',
          'completed-read',
          'unknown-read',
        ]);

        await _selectFilter(tester, '筛选连载状态', '已完结');
        _expectDocuments(tester, singleBooks, [
          'completed-unread',
          'completed-read',
        ]);
        await _selectFilter(tester, '筛选阅读状态', '未读');
        _expectDocuments(tester, singleBooks, ['completed-unread']);

        await _selectFilter(tester, '筛选连载状态', '连载状态未知');
        _expectDocuments(tester, singleBooks, []);
        expect(find.text('没有符合连载状态的漫画'), findsOneWidget);
        await _selectFilter(tester, '筛选阅读状态', '已读完');
        _expectDocuments(tester, singleBooks, ['unknown-read']);

        await _selectFilter(tester, '筛选连载状态', '连载中');
        _expectDocuments(tester, singleBooks, []);
        await _selectFilter(tester, '筛选阅读状态', '全部状态');
        _expectDocuments(tester, singleBooks, ['ongoing-unread']);
        await _selectFilter(tester, '筛选连载状态', '全部连载状态');
        _expectDocuments(tester, singleBooks, [
          'ongoing-unread',
          'completed-unread',
          'completed-read',
          'unknown-read',
        ]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}

LibraryEntry _entry(
  Series series,
  String id, {
  int number = 1,
  bool read = false,
  PublicationType type = PublicationType.volume,
  String? title,
}) => LibraryEntry(
  series: series,
  publication: Publication(
    id: PublicationId(id),
    seriesId: series.id,
    title: title ?? '第 $number 卷',
    type: type,
    number: number,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 20,
  ),
  progress: read
      ? DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: 19,
          completed: true,
          updatedAt: DateTime.utc(2026, 11, 9),
        )
      : null,
);

void _setViewSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _selectFilter(
  WidgetTester tester,
  String tooltip,
  String label,
) async {
  await tester.tap(find.byKey(const ValueKey('library-table-filters')));
  await tester.pumpAndSettle();
  final preset = switch ((tooltip, label)) {
    ('筛选阅读状态', '全部状态') => 'reading-preset-all',
    ('筛选阅读状态', '未读') => 'reading-preset-unread',
    ('筛选阅读状态', '已读完') => 'reading-preset-completed',
    ('筛选连载状态', '全部连载状态') => 'publication-preset-all',
    ('筛选连载状态', '连载中') => 'publication-preset-ongoing',
    ('筛选连载状态', '已完结') => 'publication-preset-completed',
    ('筛选连载状态', '连载状态未知') => 'publication-preset-unknown',
    _ => throw StateError('Unexpected filter: $tooltip $label'),
  };
  await tester.tap(find.byKey(ValueKey(preset)));
  await tester.pumpAndSettle();
  await tester.tap(find.text('应用筛选'));
  await tester.pumpAndSettle();
}

void _expectDocuments(
  WidgetTester tester,
  bool singleBooks,
  List<String> expected,
) {
  final table = singleBooks
      ? find.byType(LibraryTable<LibraryEntry>)
      : find.byType(LibraryTable<SeriesSummary>);
  if (expected.isEmpty) {
    expect(table, findsNothing);
    return;
  }
  expect(table, findsOneWidget);
  final entries = singleBooks
      ? tester.widget<LibraryTable<LibraryEntry>>(table).items
      : tester
            .widget<LibraryTable<SeriesSummary>>(table)
            .items
            .expand((summary) => summary.publications);
  expect(
    entries.map((entry) => entry.document.id.value),
    unorderedEquals(expected),
  );
}
