import 'dart:convert';
import 'dart:ui' as ui;
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_editor.dart';
import 'package:comicnotes/features/library/series_cover.dart';
import 'package:comicnotes/features/library/series_resource_overview_panel.dart';
import 'package:comicnotes/features/library/series_volume_groups.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/moegirl_publication_client.dart';
import 'package:comicnotes/features/discovery/publication_search_candidate.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'dart:io';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'comic_discovery_test.dart' show MetadataFixture;
import 'remote_fixture.dart' show RemoteFixture;

import 'fixtures/library_navigation.dart';

LibraryEntry entry() => LibraryEntry(
  series: Series(id: const SeriesId('series'), title: '旧系列'),
  publication: const Publication(
    id: PublicationId('volume'),
    seriesId: SeriesId('series'),
    title: '第1卷',
  ),
  document: Document(
    id: const DocumentId('book'),
    format: DocumentFormat.cbz,
    pageCount: 2,
  ),
);
void main() {
  testWidgets('edits and clears the original series title', (tester) async {
    final book = entry();
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final catalog = SqliteLibraryCatalog(db)..add(book);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => editSeries(
                context,
                catalog,
                catalog.findSeries(book.series.id)!,
              ),
              child: const Text('打开编辑'),
            ),
          ),
        ),
      ),
    );

    Future<void> editTitle(String value) async {
      await tester.tap(find.text('打开编辑'));
      await tester.pumpAndSettle();
      final originalTitle = find.widgetWithText(TextFormField, '原文名（可选）');
      await tester.enterText(originalTitle, value);
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
    }

    await editTitle('  作品の原題  ');
    expect(catalog.findSeries(book.series.id)?.originalTitle, '作品の原題');
    await editTitle('');
    expect(catalog.findSeries(book.series.id)?.originalTitle, isNull);
    expect(
      db.select(
        "SELECT field FROM series_field_locks WHERE series_id=? AND field='original_title'",
        [book.series.id.value],
      ),
      hasLength(1),
    );
  });

  testWidgets('manual series move distinguishes authors of same-name works', (
    tester,
  ) async {
    LibraryEntry create(String key, String title, String author) {
      final seriesId = SeriesId(key);
      return LibraryEntry(
        series: Series(id: seriesId, title: title, author: author),
        publication: Publication(
          id: PublicationId('$key-volume'),
          seriesId: seriesId,
          title: '第一卷',
        ),
        document: Document(
          id: DocumentId('$key-file'),
          format: DocumentFormat.epub,
          pageCount: 4,
        ),
      );
    }

    final source = create('source', '待整理', '乙作者');
    final first = create('a', '同名作品', '甲作者');
    final second = create('b', '同名作品', '乙作者');
    final catalog = MemoryLibraryCatalog([source, first, second]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => moveToSeries(context, catalog, source),
              child: const Text('选择归属'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('选择归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待整理'));
    await tester.pumpAndSettle();
    expect(find.text('同名作品 · 甲作者').hitTestable(), findsOneWidget);
    await tester.tap(find.text('同名作品 · 乙作者'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动'));
    await tester.pumpAndSettle();
    expect(
      catalog.browseDocument(source.document.id)?.series.id,
      second.series.id,
    );
    expect(
      catalog.browseDocument(first.document.id)?.series.id,
      first.series.id,
    );
  });

  const capture = bool.fromEnvironment('DETAIL_CAPTURE');
  const coverPath = String.fromEnvironment('DETAIL_COVER_PATH');
  setUpAll(() async {
    if (capture) {
      final fonts = FontLoader('.AppleSystemUIFont');
      fonts.addFont(
        Future.value(
          ByteData.sublistView(
            File('/System/Library/Fonts/STHeiti Light.ttc').readAsBytesSync(),
          ),
        ),
      );
      await fonts.load();
      for (final asset in {
        'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
        'packages/cupertino_icons/CupertinoIcons':
            'packages/cupertino_icons/assets/CupertinoIcons.ttf',
      }.entries) {
        final loader = FontLoader(asset.key);
        loader.addFont(rootBundle.load(asset.value));
        await loader.load();
      }
    }
  });
  testWidgets(
    'unmatched unread detail stays compact and opens the first volume',
    (tester) async {
      tester.view.physicalSize = const Size(960, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = _DetailFixture(matched: false, hasProgress: false);
      addTearDown(fixture.dispose);
      DocumentId? opened;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: fixture.catalog,
          sources: fixture.sources,
          openDocument: (id) async {
            opened = id;
            throw const ComicDocumentException('Test source unavailable');
          },
        ),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('我内心的糟糕念头'));
      await tester.pumpAndSettle();
      expect(find.text('匹配在线资料').hitTestable(), findsOneWidget);
      expect(find.text('暂无出版参考'), findsNothing);
      expect(find.text('暂无评分'), findsNothing);
      expect(find.text('批量下载'), findsNothing);
      final pageCount = find.descendant(
        of: find.byType(SeriesDetailHeader),
        matching: find.text('180 页'),
      );
      expect(pageCount.hitTestable(), findsOneWidget);
      expect(tester.widget<Text>(pageCount).semanticsLabel, '未读 · 180 页');
      await tester.tap(find.text('开始阅读'));
      await tester.pumpAndSettle();
      expect(opened, const DocumentId('d1'));
    },
  );

  testWidgets('detail content scrolls under the split floating toolbar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 440);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = _DetailFixture(matched: false);
    addTearDown(fixture.dispose);
    final captureKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: ComicNotesApp(
          catalog: fixture.catalog,
          sources: fixture.sources,
        ),
      ),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    final coverTitle = find.text('我内心的糟糕念头');
    await tester.ensureVisible(coverTitle);
    await tester.pumpAndSettle();
    await tester.tap(coverTitle);
    await tester.pumpAndSettle();

    final title = seriesDetailTitle('我内心的糟糕念头');
    final toolbar = find.byType(CNGlassAppBar);
    final toolbarRect = tester.getRect(toolbar);
    final detailScroll = find.ancestor(
      of: title,
      matching: find.byType(Scrollable),
    );
    final surfaces = find.descendant(
      of: toolbar,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).borderRadius == CNRadius.pill,
      ),
    );
    expect(surfaces, findsNWidgets(2));
    final titleSurface = find.ancestor(
      of: find.text('作品详情'),
      matching: surfaces,
    );
    final actionSurface = find.ancestor(
      of: find.byTooltip('作品资料'),
      matching: surfaces,
    );
    final titleRect = tester.getRect(titleSurface);
    final actionRect = tester.getRect(actionSurface);
    expect(titleRect.right, lessThan(actionRect.left));
    final back = find.descendant(
      of: titleSurface,
      matching: find.byType(BackButton),
    );
    expect(back.hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: actionSurface, matching: find.byTooltip('复制链接')),
      findsOneWidget,
    );
    expect(tester.getTopLeft(detailScroll).dy, toolbarRect.top);
    expect(tester.getTopLeft(title).dy, closeTo(toolbarRect.bottom, 1));
    expect(tester.getTopLeft(title).dy, greaterThan(titleRect.bottom));

    final position = tester.state<ScrollableState>(detailScroll).position;
    position.jumpTo(tester.getCenter(title).dy - toolbarRect.center.dy);
    await tester.pumpAndSettle();
    expect(tester.getCenter(title).dy, closeTo(toolbarRect.center.dy, 1));
    expect(tester.getRect(toolbar), toolbarRect);
    expect(tester.getRect(titleSurface), titleRect);
    expect(tester.getRect(actionSurface), actionRect);
    expect(back.hitTestable(), findsOneWidget);
    if (capture) await _captureDetail(tester, captureKey, 'scrolled-toolbar');
  });

  for (final dark in [false, true]) {
    for (final narrow in [false, true]) {
      testWidgets(
        'online series detail retains actions and fits (dark=$dark, narrow=$narrow)',
        (tester) async {
          tester.view.physicalSize = Size(
            narrow ? 480 : 960,
            narrow ? 900 : 980,
          );
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final fixture = _DetailFixture(coverPath: capture ? coverPath : '');
          addTearDown(fixture.dispose);
          final remote = RemoteFixture(Uint8List(0));
          fixture.sources.registry.register(remote);
          for (final id in ['d2', 'd3']) {
            fixture.offline.replicas.saveReplica(
              DocumentReplica(
                id: DocumentReplicaId('remote-$id'),
                documentId: DocumentId(id),
                sourceId: remote.id,
                locator: SourceLocator('synthetic-volume-$id'),
                kind: DocumentReplicaKind.remote,
              ),
            );
          }
          final queue = DownloadQueue(
            store: SqliteDownloadQueueStore(fixture.db),
            offline: fixture.offline,
            readingActivity: const AlwaysStoppedAnimation(false),
            isReading: () => false,
            inspect: (_, _, _) async =>
                fail('selecting volumes must not download'),
          );
          addTearDown(queue.dispose);
          final before = fixture.identity();
          final key = GlobalKey();
          const relatedLinksKey = ValueKey('detail-test-related-links');
          if (capture && coverPath.isNotEmpty) {
            final imageContext = GlobalKey();
            await tester.pumpWidget(
              MaterialApp(home: SizedBox(key: imageContext)),
            );
            await tester.runAsync(() async {
              for (final image in <ImageProvider>[
                FileImage(File(coverPath)),
                ResizeImage(FileImage(File(coverPath)), width: 96),
              ]) {
                await precacheImage(image, imageContext.currentContext!);
              }
            });
          }
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: ComicNotesApp(
                catalog: fixture.catalog,
                sources: fixture.sources,
                offline: fixture.offline,
                downloadQueue: queue,
                buildSeriesRelatedLinks: (_, {bangumiId, inTable = false}) =>
                    const SizedBox(key: relatedLinksKey, width: 30, height: 30),
              ),
            ),
          );
          await tapLibrarySidebar(tester, '漫画');
          await tester.pumpAndSettle();
          await tester.tap(find.text('我内心的糟糕念头'));
          await tester.pumpAndSettle();
          if (capture && coverPath.isNotEmpty) {
            await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 150));
            });
            await tester.pumpAndSettle();
          }
          expect(find.text('8.2'), findsOneWidget);
          expect(find.textContaining('人评分'), findsNothing);
          final toolbar = find.byType(CNGlassAppBar);
          expect(tester.getSize(toolbar).height, lessThan(74));
          expect(
            tester.widget<CNGlassAppBar>(toolbar).leadingBackground,
            isFalse,
          );
          for (final action in [
            find.byType(BackButton),
            find.byTooltip('作品资料'),
            find.byTooltip('复制链接'),
          ]) {
            expect(
              find.descendant(of: toolbar, matching: action).hitTestable(),
              findsOneWidget,
            );
          }
          expect(find.text('恋爱'), findsOneWidget);
          expect(find.text('校园'), findsOneWidget);
          expect(find.text('https://bgm.tv/subject/240256'), findsNothing);
          expect(find.text('继续阅读').hitTestable(), findsOneWidget);
          expect(find.byTooltip('在线资料选项'), findsNothing);
          final shelfMenu = find.byTooltip('收藏到书架');
          final wantToRead = find.byTooltip('加入欲读清单');
          final multiSelect = find.byTooltip('多选');
          expect(find.text('批量下载'), findsNothing);
          expect(find.byTooltip('批量下载'), findsNothing);
          expect(
            find.ancestor(
              of: multiSelect,
              matching: find.byType(CustomScrollView),
            ),
            findsOneWidget,
          );
          expect(
            tester.getTopLeft(shelfMenu).dx,
            greaterThan(tester.getTopRight(wantToRead).dx),
          );
          expect(find.text('最爱的漫画'), findsNothing);
          final coverRail = find.byType(SeriesDetailCoverRail);
          final resourcePanel = find.byType(SeriesResourceOverviewPanel);
          final rail = tester.getRect(coverRail);
          final resources = tester.getRect(resourcePanel);
          final cover = tester.getRect(
            find.descendant(of: coverRail, matching: find.byType(ComicCover)),
          );
          final title = tester.getRect(seriesDetailTitle('我内心的糟糕念头'));
          final score = tester.getRect(find.text('8.2'));
          final bangumi = tester.getRect(find.byTooltip('打开 Bangumi 条目'));
          final relatedLinks = tester.getRect(find.byKey(relatedLinksKey));
          final originalTitle = find.text('僕の心のヤバイやつ');
          expect(originalTitle, findsOneWidget);
          final original = tester.getRect(originalTitle);
          final tag = tester.getRect(find.text('恋爱'));
          expect(bangumi.left, greaterThan(score.right));
          expect(relatedLinks.left, greaterThan(bangumi.right));
          expect(relatedLinks.center.dy, closeTo(score.center.dy, 1));
          if (narrow) {
            final resume = find.widgetWithText(FilledButton, '继续阅读');
            for (final action in [wantToRead, shelfMenu]) {
              expect(
                tester.getCenter(action).dy,
                closeTo(tester.getCenter(resume).dy, 2),
              );
            }
            expect(title.bottom, lessThan(cover.top));
            expect(rail.bottom, lessThanOrEqualTo(resources.top));
            expect(score.left, greaterThan(cover.right));
            expect(tag.left, greaterThan(cover.right));
            expect(cover.width, greaterThanOrEqualTo(rail.width / 3 - 1));
            final activity = find.byKey(
              const ValueKey('series-personal-activity'),
            );
            expect(activity, findsOneWidget);
            expect(tester.getTopLeft(activity).dx, greaterThan(cover.right));
            expect(
              tester.getTopLeft(activity).dy,
              greaterThan(relatedLinks.bottom),
            );
          } else {
            expect(title.top, closeTo(cover.top, 1));
            expect(title.left, greaterThan(cover.right));
            expect(original.left, closeTo(title.left, 1));
            expect(original.top, greaterThanOrEqualTo(title.bottom));
            expect(resources.left, greaterThan(rail.right));
            expect(cover.width, closeTo(208, 1));
            expect(score.left, lessThan(cover.right));
            expect(score.top, greaterThan(cover.bottom));
            expect(tag.top, greaterThan(cover.bottom));
            expect(tag.left, lessThan(cover.right));
          }
          if (!dark) {
            final scrollable = find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first;
            final position = tester.state<ScrollableState>(scrollable).position;
            final initialOffset = position.pixels;
            await tester.ensureVisible(multiSelect);
            await tester.pumpAndSettle();
            expect(find.bySemanticsLabel('多选'), findsOneWidget);
            await tester.tap(multiSelect);
            await tester.pumpAndSettle();
            expect(find.text('已选 0 项'), findsOneWidget);
            final download = find.widgetWithText(TextButton, '下载所选');
            final selectAll = find.widgetWithText(TextButton, '全选');
            final invert = find.widgetWithText(TextButton, '反选');
            final clear = find.widgetWithText(TextButton, '清空选择');
            expect(tester.widget<TextButton>(download).onPressed, isNull);
            expect(tester.widget<TextButton>(clear).onPressed, isNull);

            await tester.ensureVisible(selectAll);
            await tester.tap(selectAll);
            await tester.pumpAndSettle();
            // Local volumes are selectable for metadata edits as well.
            expect(find.text('已选 3 项'), findsOneWidget);
            expect(tester.widget<TextButton>(selectAll).onPressed, isNull);
            await tester.tap(invert);
            await tester.pumpAndSettle();
            expect(find.text('已选 0 项'), findsOneWidget);

            final volume = find.byKey(const ValueKey(DocumentId('d2')));
            await tester.scrollUntilVisible(
              volume,
              130,
              scrollable: scrollable,
            );
            await tester.pumpAndSettle();
            await tester.tap(volume);
            await tester.pumpAndSettle();
            expect(find.text('已选 1 项'), findsOneWidget);
            expect(tester.widget<TextButton>(download).onPressed, isNotNull);
            final selectedMark = find.descendant(
              of: volume,
              matching: find.byIcon(CupertinoIcons.checkmark_square_fill),
            );
            expect(selectedMark, findsOneWidget);

            await tester.ensureVisible(invert);
            await tester.tap(invert);
            await tester.pumpAndSettle();
            expect(find.text('已选 2 项'), findsOneWidget);
            expect(selectedMark, findsNothing);
            await tester.tap(clear);
            await tester.pumpAndSettle();
            expect(find.text('已选 0 项'), findsOneWidget);
            expect(tester.widget<TextButton>(download).onPressed, isNull);
            final exit = find.byTooltip('退出多选');
            await tester.ensureVisible(exit);
            await tester.pumpAndSettle();
            await tester.tap(exit);
            position.jumpTo(initialOffset);
            await tester.pumpAndSettle();
            expect(download, findsNothing);
            expect(queue.items, isEmpty);
          }
          final description = find.text(
            fixture.catalog.entries.first.series.description!,
          );
          expect(
            find.descendant(
              of: find.byType(SeriesSynopsis),
              matching: description,
            ),
            findsOneWidget,
          );
          expect(tester.getTopLeft(description).dy, greaterThan(title.bottom));
          expect(
            tester.getBottomLeft(description).dy,
            lessThan(tester.getTopLeft(resourcePanel).dy),
          );
          expect(tester.widget<Text>(description).maxLines, 3);
          await tester.tap(find.byTooltip('展开简介'));
          await tester.pumpAndSettle();
          expect(tester.widget<Text>(description).maxLines, isNull);
          await tester.tap(find.byTooltip('收起简介'));
          await tester.pumpAndSettle();
          expect(tester.widget<Text>(description).maxLines, 3);
          expect(fixture.identity(), before);
          expect(tester.takeException(), isNull);
          if (capture && !narrow) {
            await _captureDetail(tester, key, dark ? 'dark' : 'light');
          }
          if (capture) {
            final previousDisableShadows = debugDisableShadows;
            debugDisableShadows = false;
            try {
              await tester.tap(shelfMenu);
              await tester.pumpAndSettle();
              await _captureDetail(
                tester,
                key,
                'shelf-menu-${dark ? 'dark' : 'light'}-${narrow ? 'narrow' : 'wide'}',
              );
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
            } finally {
              debugDisableShadows = previousDisableShadows;
            }
          }
          final resourceToggle = find.descendant(
            of: resourcePanel,
            matching: find.byKey(const ValueKey('resource-summary-toggle')),
          );
          await tester.ensureVisible(resourceToggle);
          await tester.pumpAndSettle();
          await tester.tap(resourceToggle);
          await tester.pumpAndSettle();
          final fileStatus = find.text('有本机副本');
          expect(fileStatus, findsOneWidget);
          expect(find.text('Bangumi · 已保存资料'), findsNothing);
          expect(tester.takeException(), isNull);
          if (capture) {
            await _captureDetail(
              tester,
              key,
              'expanded-${dark ? 'dark' : 'light'}-${narrow ? 'narrow' : 'wide'}',
            );
          }
          await tester.tap(find.text('关闭'));
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey(DocumentId('d3'))),
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.byTooltip('卷册排序').hitTestable(), findsOneWidget);
          expect(
            find
                .descendant(
                  of: find.byKey(const ValueKey(DocumentId('d3'))),
                  matching: find.text('180 页'),
                )
                .hitTestable(),
            findsOneWidget,
          );
          for (final id in ['d1', 'd2', 'd3']) {
            final thumbnail = find.descendant(
              of: find.byKey(ValueKey(DocumentId(id))),
              matching: find.byType(ComicCover),
            );
            expect(tester.widget<ComicCover>(thumbnail).document.id.value, id);
            expect(tester.getSize(thumbnail), const Size(56, 84));
          }
          final firstVolume = tester.getTopLeft(
            find.byKey(const ValueKey(DocumentId('d1'))),
          );
          final secondVolume = tester.getTopLeft(
            find.byKey(const ValueKey(DocumentId('d2'))),
          );
          if (narrow) {
            expect(secondVolume.dx, firstVolume.dx);
            expect(secondVolume.dy, greaterThan(firstVolume.dy));
          } else {
            expect(secondVolume.dx, greaterThan(firstVolume.dx));
            expect(secondVolume.dy, firstVolume.dy);
          }
          expect(tester.takeException(), isNull);
          await tester.scrollUntilVisible(
            shelfMenu,
            -250,
            scrollable: find.byType(Scrollable).first,
          );
          await Scrollable.ensureVisible(
            tester.element(shelfMenu),
            alignment: .5,
          );
          await tester.pumpAndSettle();
          await tester.tap(shelfMenu);
          await tester.pumpAndSettle();
          await tester.tap(find.text('想读'));
          await tester.pumpAndSettle();
          expect(
            fixture.catalog.entriesOnShelf(const ShelfId('want')),
            hasLength(3),
          );
          expect(fixture.catalog.entries, hasLength(3));
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'volume versions stay explicit and sorting only changes display order',
    (tester) async {
      tester.view.physicalSize = const Size(960, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final series = Series(id: const SeriesId('sort'), title: '卷册排序测试');
      final books = [
        (
          id: 'a',
          title: 'M系列（台版）第01卷',
          number: 1,
          added: 1,
          read: 2,
          edition: null,
          manual: false,
        ),
        (
          id: 'b',
          title: 'Z系列_02.cbz',
          number: null,
          added: 3,
          read: 1,
          edition: null,
          manual: false,
        ),
        (
          id: 'c',
          title: 'A系列_10.cbz',
          number: null,
          added: 2,
          read: null,
          edition: '日版',
          manual: false,
        ),
        (
          id: 'd',
          title: 'B系列（台版）第03卷',
          number: 3,
          added: 4,
          read: null,
          edition: null,
          manual: true,
        ),
        (
          id: 'e',
          title: '番外',
          number: null,
          added: 5,
          read: 3,
          edition: '自制全彩',
          manual: true,
        ),
      ];
      for (final book in books) {
        catalog.add(
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('p-${book.id}'),
              seriesId: series.id,
              title: book.title,
              number: book.number,
              sortOrder: book.number ?? 0,
            ),
            document: Document(
              id: DocumentId(book.id),
              format: DocumentFormat.cbz,
              pageCount: 10,
              title: book.title,
              createdAt: DateTime.utc(2026, 11, book.added),
            ),
            edition: book.edition,
            editionIsManual: book.manual,
            progress: book.read == null
                ? null
                : DocumentProgress(
                    documentId: DocumentId(book.id),
                    pageIndex: 1,
                    updatedAt: DateTime.utc(2026, 11, book.read!),
                  ),
          ),
        );
      }
      String identity() => jsonEncode({
        for (final table in [
          'series',
          'publications',
          'documents',
          'publication_documents',
          'document_editions',
          'reading_progress',
        ])
          table: [
            for (final row in db.select('SELECT * FROM $table ORDER BY rowid'))
              Map<String, Object?>.from(row),
          ],
      });
      final before = identity();
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text(series.title));
      await tester.pumpAndSettle();
      expect(find.byTooltip('选择卷册范围'), findsNothing);
      Finder row(String id) => find.byKey(ValueKey(DocumentId(id)));
      await tester.tap(find.text('全部版本'));
      await tester.pumpAndSettle();
      List<String> order() =>
          books.map((book) => book.id).toList()..sort((a, b) {
            final first = tester.getTopLeft(row(a));
            final second = tester.getTopLeft(row(b));
            final rowOrder = first.dy.compareTo(second.dy);
            return rowOrder == 0 ? first.dx.compareTo(second.dx) : rowOrder;
          });
      for (final pair in [
        ('a', '台版'),
        ('b', null),
        ('c', '日版'),
        ('d', null),
        ('e', '自制全彩'),
      ]) {
        final book = books.singleWhere((book) => book.id == pair.$1);
        expect(
          find.descendant(
            of: row(pair.$1),
            matching: find.text(book.read == null ? '10 页' : '2 / 10'),
          ),
          findsOneWidget,
        );
        final editionTags = find.descendant(
          of: row(pair.$1),
          matching: find.byType(EditionTag),
        );
        if (pair.$2 == null) {
          expect(editionTags, findsNothing);
        } else {
          expect(tester.widget<EditionTag>(editionTags).label, pair.$2);
        }
      }
      expect(order(), ['a', 'b', 'd', 'c', 'e']);
      await tester.tap(find.byTooltip('卷册排序'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(order(), ['a', 'b', 'd', 'c', 'e']);
      for (final choice in [
        ('卷号降序', ['c', 'd', 'b', 'a', 'e']),
        ('最近阅读', ['e', 'a', 'b', 'd', 'c']),
        ('最近添加', ['e', 'd', 'b', 'c', 'a']),
        ('文件名', ['c', 'd', 'a', 'b', 'e']),
        ('卷号升序', ['a', 'b', 'd', 'c', 'e']),
      ]) {
        await tester.tap(find.byTooltip('卷册排序'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(choice.$1).last);
        await tester.pumpAndSettle();
        expect(order(), choice.$2, reason: choice.$1);
        expect(identity(), before);
      }
      await tester.tap(find.byTooltip('卷册排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卷号降序').last);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text(series.title));
      await tester.pumpAndSettle();
      expect(order(), ['c', 'd', 'b', 'a', 'e']);
      expect(find.text('卷号降序'), findsNothing);
      expect(find.byTooltip('卷册排序'), findsOneWidget);
      expect(identity(), before);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('jumps to a chapter range and remembers it per series', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final series = Series(id: const SeriesId('chapters'), title: '长篇测试');
    final other = Series(id: const SeriesId('other'), title: '另一部作品');
    List<LibraryEntry> chapters(Series series, int count) => [
      for (var i = 1; i <= count; i++)
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId('${series.id.value}-part-$i'),
            seriesId: series.id,
            title:
                '第${(i * 10 - 9).toString().padLeft(3, '0')}–${(i * 10).toString().padLeft(3, '0')}话',
            type: i == 1 ? PublicationType.volume : PublicationType.chapter,
          ),
          document: Document(
            id: DocumentId('${series.id.value}-file-$i'),
            format: DocumentFormat.epub,
            pageCount: 1,
          ),
        ),
    ];
    final catalog = MemoryLibraryCatalog([
      ...chapters(series, 23),
      ...chapters(other, 23),
    ]);
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    await tester.tap(find.text(series.title));
    await tester.pumpAndSettle();

    final selector = find.byTooltip('选择卷册范围');
    Finder row(String id) => find.byKey(ValueKey(DocumentId(id)));
    expect(row('${series.id.value}-file-1'), findsOneWidget);
    expect(find.text('第001–010话'), findsOneWidget);
    final toolbarY = tester.getCenter(find.text('卷册列表')).dy;
    for (final control in [
      find.byKey(const ValueKey('series-display-settings')),
      find.byKey(const ValueKey('series-edition-filter-menu')),
      selector,
      find.byTooltip('卷册排序'),
    ]) {
      expect(tester.getCenter(control).dy, closeTo(toolbarY, 1));
    }
    final sort = find.byTooltip('卷册排序');
    final display = find.byKey(const ValueKey('series-display-settings'));
    expect(tester.getRect(sort).right, lessThan(tester.getRect(selector).left));
    expect(
      tester.getRect(selector).right,
      lessThan(tester.getRect(display).left),
    );
    for (final menu in [
      find.byKey(const ValueKey('series-display-settings')),
      find.byKey(const ValueKey('series-edition-filter-menu')),
      selector,
      find.byTooltip('卷册排序'),
    ]) {
      expect(tester.getSize(menu), const Size(32, 32));
    }
    expect(find.byIcon(CupertinoIcons.tag), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.number_square), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.arrow_up_arrow_down), findsOneWidget);
    expect(find.text('1 / 3'), findsNothing);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('第201–230话'));
    await tester.pumpAndSettle();
    expect(row('${series.id.value}-file-1'), findsNothing);
    expect(row('${series.id.value}-file-22'), findsOneWidget);
    expect(find.text('3 / 3'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text(other.title));
    await tester.pumpAndSettle();
    expect(row('${other.id.value}-file-1'), findsOneWidget);
    expect(find.text('1 / 3'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text(series.title));
    await tester.pumpAndSettle();
    expect(row('${series.id.value}-file-21'), findsOneWidget);
    expect(row('${series.id.value}-file-22'), findsOneWidget);

    await tester.tap(find.byTooltip('上一组卷册'));
    await tester.pumpAndSettle();
    expect(row('${series.id.value}-file-11'), findsOneWidget);
    await tester.tap(find.byTooltip('卷册排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('卷号降序'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsNothing);
    expect(row('${series.id.value}-file-22'), findsOneWidget);
    expect(catalog.entries, hasLength(46));

    tester.view.physicalSize = const Size(360, 1000);
    await tester.pumpAndSettle();
    expect(selector.hitTestable(), findsOneWidget);
    expect(find.byTooltip('卷册排序').hitTestable(), findsOneWidget);
    expect(find.text('卷册列表'), findsOneWidget);
    expect(find.text('版本'), findsNothing);
    expect(find.byIcon(CupertinoIcons.arrow_up_arrow_down), findsOneWidget);
    final compactY = tester.getCenter(find.text('卷册列表')).dy;
    for (final control in [
      find.byKey(const ValueKey('series-display-settings')),
      find.byKey(const ValueKey('series-edition-filter-menu')),
      selector,
      find.byTooltip('上一组卷册'),
      find.byTooltip('下一组卷册'),
      find.byTooltip('卷册排序'),
    ]) {
      expect(tester.getCenter(control).dy, closeTo(compactY, 2));
    }
    expect(find.text('1 / 3'), findsNothing);
    expect(find.text('卷号升序'), findsNothing);
    expect(tester.getRect(sort).right, lessThan(tester.getRect(selector).left));
    final batch = find.byTooltip('卷册管理');
    expect(batch.hitTestable(), findsOneWidget);
    expect(tester.getCenter(batch).dy, greaterThan(compactY));
    await tester.tap(batch);
    await tester.pumpAndSettle();
    expect(find.text('批量设置版本…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test(
    'volume groups keep adjacent editions and unnumbered files reachable',
    () {
      final series = Series(id: const SeriesId('volumes'), title: '卷册测试');
      LibraryEntry volume(String id, int? number) => LibraryEntry(
        series: series,
        publication: Publication(
          id: PublicationId(id),
          seriesId: series.id,
          title: number == null ? '番外' : '第 $number 卷',
          number: number,
        ),
        document: Document(
          id: DocumentId(id),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      );
      final entries = [
        for (var i = 1; i <= 10; i++) volume('$i', i),
        volume('10-alternate', 10),
        volume('special', null),
      ];
      final groups = groupSeriesVolumes(entries, byNumber: true);
      expect(groups.map((group) => group.label), ['第 1–10 卷', '第 12 项']);
      expect(groups.first.entries, entries.take(11));
      expect(groups.last.entries, [entries.last]);
      final otherOrder = entries.reversed.toList();
      final otherGroups = groupSeriesVolumes(otherOrder, byNumber: false);
      expect(otherGroups.expand((group) => group.entries), otherOrder);
      final smaller = groupSeriesVolumes(entries, byNumber: true, groupSize: 5);
      expect(smaller.map((group) => group.label), [
        '第 1–5 卷',
        '第 6–10 卷',
        '第 12 项',
      ]);
      expect(
        smaller[1].entries.last.document.id,
        const DocumentId('10-alternate'),
      );
      expect(smaller.expand((group) => group.entries), entries);
      expect(
        groupSeriesVolumes(
          entries,
          byNumber: true,
          groupSize: 20,
        ).single.entries,
        entries,
      );
      expect(
        () => groupSeriesVolumes(entries, byNumber: true, groupSize: 0),
        throwsArgumentError,
      );
    },
  );

  testWidgets(
    'detail shelf menu keeps committed state after a SQLite failure',
    (tester) async {
      tester.view.physicalSize = const Size(960, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = _DetailFixture();
      addTearDown(fixture.dispose);
      final catalog = fixture.catalog;
      catalog.setSeriesOnShelf(
        const ShelfId('want'),
        const SeriesId('detail'),
        true,
      );
      catalog.setDocumentOnShelf(
        const ShelfId('want'),
        const DocumentId('d1'),
        true,
      );
      catalog.setShelfExclusion(
        const ShelfId('want'),
        const DocumentId('d2'),
        true,
      );
      catalog.setDocumentOnShelf(
        const ShelfId('favorite'),
        const DocumentId('d3'),
        true,
      );
      catalog.setShelfExclusion(
        const ShelfId('favorite'),
        const DocumentId('d1'),
        true,
      );
      final before = fixture.identity();
      fixture.db.execute(
        '''CREATE TRIGGER fail_detail BEFORE DELETE ON shelf_documents
      WHEN OLD.shelf_id='want' AND OLD.document_id='d1'
      BEGIN SELECT RAISE(ABORT, 'detail write failed'); END''',
      );
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, sources: fixture.sources),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('我内心的糟糕念头'));
      await tester.pumpAndSettle();
      final want = find.text('想读');
      final favorite = find.text('最爱的漫画');
      Future<void> openMenu() async {
        final menuHasSelections =
            catalog.seriesOnShelf(const ShelfId('want')).isNotEmpty ||
            catalog.seriesOnShelf(const ShelfId('favorite')).isNotEmpty;
        await tester.tap(
          find.byTooltip(menuHasSelections ? '已收藏到书架（点击管理）' : '收藏到书架'),
        );
        await tester.pumpAndSettle();
      }

      bool? checked(Finder item) => tester
          .widget<Semantics>(
            find.ancestor(
              of: item,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics && widget.properties.checked != null,
              ),
            ),
          )
          .properties
          .checked;

      await openMenu();
      await tester.tap(want);
      await tester.pumpAndSettle();
      expect(find.text('书架操作失败，请重试。'), findsOneWidget);
      await openMenu();
      expect(checked(want), isTrue);
      expect(
        catalog.seriesOnShelf(const ShelfId('want')).single.id,
        const SeriesId('detail'),
      );
      expect(catalog.documentsOnShelf(const ShelfId('want')), {
        const DocumentId('d1'),
      });
      expect(catalog.excludedFromShelf(const ShelfId('want')), {
        const DocumentId('d2'),
      });
      expect(tester.takeException(), isNull);
      fixture.db.execute('DROP TRIGGER fail_detail');
      await tester.tap(want);
      await tester.pumpAndSettle();
      expect(catalog.seriesOnShelf(const ShelfId('want')), isEmpty);
      expect(catalog.documentsOnShelf(const ShelfId('want')), isEmpty);
      expect(catalog.excludedFromShelf(const ShelfId('want')), isEmpty);
      expect(
        catalog
            .entriesOnShelf(const ShelfId('favorite'))
            .single
            .document
            .id
            .value,
        'd3',
      );
      await openMenu();
      expect(checked(want), isFalse);
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      expect(catalog.entriesOnShelf(const ShelfId('favorite')), hasLength(3));
      expect(catalog.excludedFromShelf(const ShelfId('favorite')), isEmpty);
      expect(catalog.documentsOnShelf(const ShelfId('favorite')), {
        const DocumentId('d3'),
      });
      expect(fixture.identity(), before);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('我内心的糟糕念头'));
      await tester.pumpAndSettle();
      await openMenu();
      expect(checked(want), isFalse);
      expect(checked(favorite), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('volume menu keeps actions scoped to the selected file', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = _DetailFixture();
    addTearDown(fixture.dispose);
    final before = fixture.identity();
    await tester.pumpWidget(
      ComicNotesApp(catalog: fixture.catalog, sources: fixture.sources),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    await tester.tap(find.text('我内心的糟糕念头'));
    await tester.pumpAndSettle();
    final volume = find.byKey(const ValueKey(DocumentId('d2')));
    await tester.ensureVisible(volume);
    await tester.pumpAndSettle();
    final cover = find.descendant(
      of: volume,
      matching: find.byType(ComicCover),
    );
    await tester.longPress(cover);
    await tester.pumpAndSettle();
    for (final label in ['单本加入书架', '整理卷册…']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('整理卷册…'));
    await tester.pumpAndSettle();
    expect(find.text('设置文件版本'), findsOneWidget);
    expect(find.text('更改所属系列'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(fixture.identity(), before);
    expect(fixture.catalog.documentsOnShelf(const ShelfId('want')), isEmpty);

    await tester.tap(
      cover,
      buttons: kSecondaryMouseButton,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('单本加入书架'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CNCheckboxListTile, '想读'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(fixture.catalog.documentsOnShelf(const ShelfId('want')), {
      const DocumentId('d2'),
    });

    await tester.longPress(cover);
    await tester.pumpAndSettle();
    await tester.tap(find.text('整理卷册…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置文件版本'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edition-preset-民间')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edition-preset-台版')));
    await tester.tap(find.byKey(const ValueKey('edition-preset-连载版')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
      fixture.catalog.entries
          .singleWhere((e) => e.document.id.value == 'd2')
          .edition,
      '连载版',
    );
    expect(
      fixture.catalog.entries
          .where((e) => e.document.id.value != 'd2')
          .map((e) => e.edition),
      everyElement('台版'),
    );

    await tester.longPress(cover);
    await tester.pumpAndSettle();
    await tester.tap(find.text('整理卷册…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更改所属系列'));
    await tester.pumpAndSettle();
    expect(find.text('更改所属系列'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(fixture.catalog.seriesSummaries.single.documents, hasLength(3));
    expect(fixture.identity(), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'metadata menu refresh, match cancellation and source link keep their behavior',
    (tester) async {
      tester.view.physicalSize = const Size(960, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = _DetailFixture();
      addTearDown(fixture.dispose);
      final before = fixture.identity();
      const channel = MethodChannel('comicnotes/platform');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      MethodCall? link;
      messenger.setMockMethodCallHandler(channel, (call) async {
        link = call;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ComicNotesApp(catalog: fixture.catalog, sources: fixture.sources),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('我内心的糟糕念头'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开 Bangumi 条目'));
      await tester.pump();
      expect(link?.method, 'openMetadataLink');
      expect(link?.arguments['url'], 'https://bgm.tv/subject/240256');
      await tester.tap(find.byTooltip('作品资料'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新匹配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(fixture.metadata.searches, 1);
      expect(fixture.identity(), before);
      await tester.tap(find.byTooltip('作品资料'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('刷新在线资料'));
      await tester.pumpAndSettle();
      expect(fixture.metadata.searches, 2);
      if (defaultTargetPlatform == TargetPlatform.windows) {
        expect(find.text('在线资料已刷新'), findsOneWidget);
      }
      expect(find.text('8.0'), findsOneWidget);
      expect(fixture.catalog.entries, hasLength(3));
      fixture.db.execute('DELETE FROM series_metadata');
      fixture.model.changed();
      await tester.pumpAndSettle();
      expect(find.text('匹配在线资料'), findsOneWidget);
      expect(find.text('暂无评分'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('shows only the saved Japanese publication count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final wiki = _WikipediaFixture();
    final fixture = _DetailFixture(matched: false, wikipedia: wiki);
    addTearDown(fixture.dispose);
    final before = fixture.identity();
    const link = 'https://zh.wikipedia.org/wiki/測試漫畫';
    const channel = MethodChannel('comicnotes/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MethodCall? sourceCall;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'openMetadataLink') return null;
      sourceCall = call;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> openSeries() async {
      await tester.pumpWidget(
        ComicNotesApp(catalog: fixture.catalog, sources: fixture.sources),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('我内心的糟糕念头'));
      await tester.pumpAndSettle();
    }

    Future<void> openReferenceMenu() async {
      await tester.tap(find.byTooltip('作品资料'));
      await tester.pumpAndSettle();
      expect(find.text('编辑系列…'), findsOneWidget);
      expect(find.text('复制作品链接'), findsNothing);
      expect(find.text('卷册资料…'), findsNothing);
      await tester.tap(find.text('出版参考…'));
      await tester.pumpAndSettle();
    }

    Future<void> closeReference() async {
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    }

    Future<void> fetchArticle() async {
      await tester.tap(find.text('关联出版来源…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), link);
      await tester.pump();
      await tester.tap(find.text('获取条目'));
      await tester.pumpAndSettle();
    }

    void expectCompactReference({required bool hasCount}) {
      expect(
        find.widgetWithText(TextButton, '2 卷'),
        hasCount ? findsOneWidget : findsNothing,
      );
      for (final detail in [
        '0 卷',
        '出版参考',
        '測試漫畫',
        '日本 講談社',
        '上次成功获取',
        '正文修订',
        '手动刷新',
        '重新确认…',
        '改选来源…',
        '解除关联…',
        '预定，待核对',
        '无法连接维基百科',
      ]) {
        expect(find.textContaining(detail), findsNothing);
      }
    }

    await openSeries();
    expect(wiki.requests, isEmpty);
    expectCompactReference(hasCount: false);
    await openReferenceMenu();
    expect(wiki.requests, isEmpty);
    await fetchArticle();
    expect(wiki.requests, [link]);
    expect(find.text('维基条目：測試漫畫'), findsOneWidget);
    expect(fixture.model.wikipedia!.reference('detail'), isNull);
    expect(find.textContaining('臺灣 東立出版社'), findsNothing);
    await tester.tap(find.text('日本 講談社 → 發售日期'));
    await tester.pumpAndSettle();
    expect(find.text('预览：2 卷'), findsOneWidget);
    await tester.ensureVisible(find.text('确认并保存'));
    await tester.tap(find.text('确认并保存'));
    await tester.pumpAndSettle();
    expect(find.text('当前来源：中文维基百科'), findsOneWidget);
    await tester.tap(find.text('补充链接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加萌娘百科原文链接…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField),
      'https://zh.moegirl.org.cn/測試漫畫',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('萌娘百科 · 仅原文'), findsOneWidget);
    expect(wiki.requests, [link]);
    await closeReference();
    expectCompactReference(hasCount: true);

    await tester.pumpWidget(const SizedBox.shrink());
    await openSeries();
    expect(wiki.requests, [link]);
    expectCompactReference(hasCount: true);
    await tester.tap(find.text('查看文件'));
    await tester.pumpAndSettle();
    expect(find.text('文件清单'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(wiki.requests, [link]);
    expectCompactReference(hasCount: true);
    await tester.tap(find.widgetWithText(TextButton, '2 卷'));
    await tester.pumpAndSettle();
    expect(wiki.requests, [link]);
    expect(find.textContaining('上次成功获取'), findsNothing);
    expect(find.text('正文修订'), findsNothing);
    expect(find.text('萌娘百科 · 仅原文'), findsNothing);
    await tester.tap(find.text('资料详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次成功获取'), findsOneWidget);
    expect(find.text('正文修订'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    await tester.tap(find.text('资料详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('补充链接'));
    await tester.pumpAndSettle();
    expect(find.text('萌娘百科 · 仅原文'), findsOneWidget);
    await tester.tap(find.text('补充链接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('逐卷发行记录'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.widgetWithText(ExpansionTile, '逐卷发行记录'),
        matching: find.text('第 3 卷'),
      ),
      findsOneWidget,
    );
    expect(find.text('2027-01-01'), findsOneWidget);
    expect(find.text('预定，待核对'), findsOneWidget);
    await tester.tap(find.text('逐卷发行记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看维基原文'));
    await tester.pumpAndSettle();
    expect(sourceCall?.method, 'openMetadataLink');
    final source = Uri.parse(sourceCall!.arguments['url'] as String);
    expect(source, Uri.parse(link).replace(fragment: '漫畫單行本'));
    expect(wiki.requests, [link]);
    expect(fixture.identity(), before);
    final fetched = fixture.model.wikipedia!.reference('detail')!.fetchedAt;

    wiki.fail = true;
    await tester.tap(find.text('手动刷新'));
    await tester.pumpAndSettle();
    expect(wiki.requests, [link, 42]);
    expect(find.text('无法连接维基百科。'), findsOneWidget);
    expect(find.text('当前来源：中文维基百科'), findsOneWidget);
    expect(fixture.model.wikipedia!.reference('detail')!.fetchedAt, fetched);
    await closeReference();
    expectCompactReference(hasCount: true);
    await openReferenceMenu();
    await tester.tap(find.byTooltip('来源管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解除关联…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解除关联'));
    await tester.pumpAndSettle();
    wiki.fail = false;
    wiki.unsupported = true;
    await fetchArticle();
    await tester.tap(find.text('仅保存原文关联'));
    await tester.pumpAndSettle();
    expect(find.text('查看维基原文'), findsOneWidget);
    await closeReference();
    expectCompactReference(hasCount: false);
    expect(fixture.identity(), before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switches publication source and confirms a lower refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final wiki = _WikipediaFixture();
    final moegirl = _MoegirlFixture();
    final fixture = _DetailFixture(
      matched: false,
      wikipedia: wiki,
      moegirl: moegirl,
    );
    addTearDown(fixture.dispose);
    final service = fixture.model.wikipedia!;
    final initial = await service.preview('https://zh.wikipedia.org/wiki/測試漫畫');
    service.save('detail', initial, range: initial.result.ranges.single);
    final before = fixture.identity();

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> openSeries() async {
      await tester.pumpWidget(
        ComicNotesApp(catalog: fixture.catalog, sources: fixture.sources),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tap(find.text('我内心的糟糕念头'));
    }

    await openSeries();
    expect(moegirl.requests, 0);
    await tap(find.widgetWithText(TextButton, '2 卷'));
    await tap(find.byTooltip('来源管理'));
    await tap(find.text('改选来源…'));
    await tester.enterText(
      find.byType(TextField),
      'https://mzh.moegirl.org.cn/测试漫画',
    );
    await tester.pump();
    await tap(find.text('获取条目'));
    expect(find.text('萌娘百科条目：测试漫画'), findsOneWidget);
    await tap(find.text('日文版 → 出版日期'));
    expect(find.text('预览：1 卷'), findsOneWidget);
    expect(
      service.reference('detail')!.page.source,
      PublicationSource.wikipedia,
    );
    expect(service.publicationVolumeCount('detail'), 2);
    await tap(find.text('确认并保存'));
    expect(service.reference('detail')!.page.source, PublicationSource.moegirl);
    expect(find.text('当前来源：萌娘百科'), findsOneWidget);
    await tap(find.text('关闭'));
    expect(find.widgetWithText(TextButton, '1 卷'), findsOneWidget);
    expect(find.textContaining('萌娘百科'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await openSeries();
    await tap(find.widgetWithText(TextButton, '1 卷'));
    expect(moegirl.requests, 1);
    moegirl.revision = 2;
    moegirl.volumes = 2;
    await tap(find.text('手动刷新'));
    expect(service.publicationVolumeCount('detail'), 2);
    moegirl.revision = 3;
    moegirl.volumes = 1;
    await tap(find.text('手动刷新'));
    expect(service.publicationVolumeCount('detail'), 2);
    final difference = find.text('核对待确认差异：2 卷 → 1 卷');
    await tap(difference);
    expect(find.text('当前：2 卷'), findsOneWidget);
    expect(find.text('新结果：1 卷'), findsOneWidget);
    await tap(find.text('采用新结果'));
    expect(difference, findsNothing);
    await tap(find.text('关闭'));
    expect(find.widgetWithText(TextButton, '1 卷'), findsOneWidget);
    expect(find.textContaining('待确认'), findsNothing);
    expect(moegirl.requests, 3);
    expect(wiki.requests, hasLength(1));
    expect(fixture.identity(), before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'series cover picker applies an alternate edition and restores automatic art',
    (tester) async {
      final original = entry();
      final catalog = MemoryLibraryCatalog([
        original,
        LibraryEntry(
          series: original.series,
          publication: original.publication,
          document: Document(
            id: const DocumentId('alternate'),
            format: DocumentFormat.cbz,
            pageCount: 2,
          ),
          edition: '台版',
        ),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('旧系列'));
      await tester.pumpAndSettle();

      Future<void> openPicker() async {
        final action = find.byTooltip('系列封面');
        final mouse = await tester.createGesture(
          kind: ui.PointerDeviceKind.mouse,
        );
        await mouse.addPointer(location: tester.getCenter(action));
        try {
          await tester.pumpAndSettle();
          expect(action.hitTestable(), findsOneWidget);
          await tester.tap(action);
        } finally {
          await mouse.removePointer();
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('选择系列封面…'));
        await tester.pumpAndSettle();
      }

      await openPicker();
      final alternate = find.byKey(const ValueKey('series-cover:alternate'));
      await tester.tap(alternate);
      await tester.pumpAndSettle();
      final selected = catalog.seriesSummaries.single;
      expect(selected.series.coverUri, seriesCoverUri('alternate'));
      expect(seriesCoverEntry(selected).document.id.value, 'alternate');
      expect(firstSeriesEntry(selected).document.id.value, 'book');

      await _openSeriesEdit(tester);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        catalog.findSeries(original.series.id)?.coverUri,
        seriesCoverUri('alternate'),
      );

      await openPicker();
      await tester.tap(find.text('恢复自动'));
      await tester.pumpAndSettle();
      expect(catalog.findSeries(original.series.id)?.coverUri, isNull);
      expect(
        seriesCoverEntry(catalog.seriesSummaries.single).document.id.value,
        'book',
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'chosen cover persists and missing volume falls back without changing reading order',
    () {
      var db = sqlite3.openInMemory();
      addTearDown(() => db.dispose());
      final catalog = SqliteLibraryCatalog(db)..add(entry());
      catalog.add(
        LibraryEntry(
          series: entry().series,
          publication: const Publication(
            id: PublicationId('volume2'),
            seriesId: SeriesId('series'),
            title: '第2卷',
            sortOrder: 2,
          ),
          document: Document(
            id: const DocumentId('book2'),
            format: DocumentFormat.cbz,
            pageCount: 2,
          ),
        ),
      );
      catalog.saveSeries(
        Series(
          id: const SeriesId('series'),
          title: '旧系列',
          coverUri: seriesCoverUri('book2'),
        ),
      );
      final reopened = SqliteLibraryCatalog(db);
      final summary = reopened.seriesSummaries.single;
      expect(seriesCoverEntry(summary).document.id.value, 'book2');
      expect(firstSeriesEntry(summary).document.id.value, 'book');
      reopened.saveSeries(
        Series(
          id: const SeriesId('series'),
          title: '旧系列',
          coverUri: seriesCoverUri('missing'),
        ),
      );
      expect(
        seriesCoverEntry(reopened.seriesSummaries.single).document.id.value,
        'book',
      );
      reopened.saveSeries(Series(id: const SeriesId('series'), title: '旧系列'));
      expect(
        seriesCoverEntry(reopened.seriesSummaries.single).document.id.value,
        'book',
      );
    },
  );
  testWidgets(
    'user edits series metadata and cancel leaves saved data intact',
    (tester) async {
      final catalog = MemoryLibraryCatalog([entry()]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('旧系列'));
      await tester.pumpAndSettle();
      await _openSeriesEdit(tester);
      await tester.enterText(find.byType(TextFormField).at(0), '自定义系列');
      await tester.enterText(find.byType(TextFormField).at(1), '作者');
      await tester.enterText(find.byType(TextFormField).at(2), '我的简介');
      await tester.tap(find.byType(CNDropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第1卷').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(catalog.entries.single.series.title, '自定义系列');
      expect(
        seriesCoverDocumentId(catalog.entries.single.series.coverUri),
        'book',
      );
      expect(find.text('我的简介'), findsOneWidget);
      expect(find.byTooltip('展开简介'), findsNothing);
      await _openSeriesEdit(tester);
      await tester.enterText(find.byType(TextFormField).first, '不保存');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      expect(catalog.entries.single.series.title, '自定义系列');
    },
  );
  testWidgets(
    'saving another field in the native editor leaves a blank summary unlocked',
    (tester) async {
      final fixture = _DetailFixture(matched: false, description: null);
      addTearDown(fixture.dispose);
      const seriesId = SeriesId('detail');
      const channel = MethodChannel('comicnotes/forms');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final shownDescriptions = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final fields = call.arguments['fields'] as List;
        final description = fields.cast<Map>().singleWhere(
          (field) => field['id'] == 'description',
        );
        shownDescriptions.add(description['value'] as String);
        return {'name': '我内心的糟糕念头', 'author': '我的作者署名', 'description': ''};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ComicNotesApp(catalog: fixture.catalog, sources: fixture.sources),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNPosterCard && widget.title == '我内心的糟糕念头',
        ),
      );
      await tester.pumpAndSettle();
      await _openSeriesEdit(tester);
      expect(fixture.catalog.findSeries(seriesId)?.author, '我的作者署名');
      expect(fixture.catalog.findSeries(seriesId)?.description, isNull);

      fixture.model.store.applyMetadata(seriesId.value, {
        'id': 240256,
        'summary': 'Bangumi 的简介',
      });
      fixture.model.changed();
      await tester.pumpAndSettle();
      expect(find.text('作品简介'), findsOneWidget);
      await _openSeriesEdit(tester);
      expect(shownDescriptions, ['', 'Bangumi 的简介']);

      // The second save explicitly cleared a previously nonempty description.
      fixture.model.store.applyMetadata(seriesId.value, {
        'id': 240256,
        'summary': '更新后的简介',
      });
      expect(fixture.catalog.findSeries(seriesId)?.description, isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('restores a matched summary hidden by a legacy blank field', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = _DetailFixture(matched: false, description: '');
    addTearDown(fixture.dispose);
    fixture.db.execute(
      "INSERT INTO series_field_locks VALUES ('detail','description')",
    );
    fixture.model.store.applyMetadata('detail', {
      'id': 240256,
      'summary': 'Bangumi 的简介',
    });
    await tester.pumpWidget(
      ComicNotesApp(catalog: fixture.catalog, sources: fixture.sources),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    await tester.tap(find.text('我内心的糟糕念头'));
    await tester.pumpAndSettle();
    expect(find.text('作品简介'), findsNothing);
    await tester.tap(find.byTooltip('作品资料'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用 Bangumi 简介'));
    await tester.pumpAndSettle();
    expect(find.text('Bangumi 的简介'), findsOneWidget);

    fixture.model.store.applyMetadata('detail', {
      'id': 240256,
      'summary': '更新后的简介',
    });
    expect(
      fixture.catalog.findSeries(const SeriesId('detail'))?.description,
      '更新后的简介',
    );
  });

  test(
    'rename and move persist without changing document progress or notes',
    () async {
      final root = await Directory.systemTemp.createTemp('manjian-series-');
      addTearDown(() => root.delete(recursive: true));
      var db = sqlite3.open('${root.path}/library.sqlite');
      final catalog = SqliteLibraryCatalog(db)..add(entry());
      catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('book'),
          pageId: const PageId('page'),
          pageIndex: 1,
          updatedAt: DateTime.utc(2026),
        ),
      );
      SqliteAnnotationStore(db).save(
        Annotation(
          id: 'note',
          documentId: const DocumentId('book'),
          pageId: const PageId('page'),
          publicationId: const PublicationId('volume'),
          pageIndex: 1,
          kind: AnnotationKind.pageNote,
          body: '保留笔记',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      final tables = [
        'documents',
        'document_pages',
        'reading_progress',
        'annotations',
        'publication_documents',
        'document_replicas',
      ];
      final before = {
        for (final table in tables)
          table: [
            for (final row in db.select('select * from $table'))
              Map<String, Object?>.from(row),
          ],
      };
      catalog.saveSeries(
        Series(id: const SeriesId('series'), title: '重命名', author: '作者'),
      );
      catalog.movePublication(
        const PublicationId('volume'),
        Series(id: const SeriesId('target'), title: '目标系列'),
      );
      db.dispose();
      db = sqlite3.open('${root.path}/library.sqlite');
      final reopened = SqliteLibraryCatalog(db);
      expect(reopened.entries.single.series.title, '目标系列');
      for (final table in tables) {
        expect([
          for (final row in db.select('select * from $table'))
            Map<String, Object?>.from(row),
        ], before[table]);
      }
      expect(
        db.select('select title from series where id=?', [
          'series',
        ]).single['title'],
        '重命名',
      );
      db.dispose();
    },
  );
}

class _DetailFixture {
  _DetailFixture({
    String coverPath = '',
    bool matched = true,
    bool hasProgress = true,
    String? description =
        '拥有健全感性的善良人市川京太郎，对位于食物链顶点的美少女山田杏奈意淫得不行了。通过观察发现山田意外的一面……\n\n奇迹会发生吗？就这样，京太郎的青春，正非常安静地开始变化。',
    WikipediaPublicationClient? wikipedia,
    MoegirlPublicationClient? moegirl,
  }) {
    catalog = SqliteLibraryCatalog(db);
    final series = Series(
      id: const SeriesId('detail'),
      title: '我内心的糟糕念头',
      author: '桜井のりお',
      originalTitle: '僕の心のヤバイやつ',
      description: description,
      coverUri: coverPath.isEmpty ? null : Uri.file(coverPath),
    );
    for (var i = 1; i <= 3; i++) {
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId('v$i'),
            seriesId: series.id,
            title: '第 $i 卷',
            number: i,
            sortOrder: i,
          ),
          document: Document(
            id: DocumentId('d$i'),
            format: DocumentFormat.cbz,
            pageCount: 180,
          ),
          edition: '台版',
          progress: i == 3 || !hasProgress
              ? null
              : DocumentProgress(
                  documentId: DocumentId('d$i'),
                  pageIndex: i == 1 ? 49 : 83,
                  updatedAt: DateTime.utc(2026, 11, i),
                ),
        ),
      );
    }
    catalog.saveShelf(Shelf(id: const ShelfId('want'), title: '想读'));
    catalog.saveShelf(
      Shelf(id: const ShelfId('favorite'), title: '最爱的漫画', sortOrder: 1),
    );
    final store = DiscoveryStore(db);
    if (matched) {
      store.applyMetadata('detail', {
        'id': 240256,
        'name': '僕の心のヤバイやつ',
        'name_cn': series.title,
        'author': series.author,
        'aliases': <String>[],
        'score': 8.2,
        'votes': 1284,
        'tags': ['恋爱', '漫画', '校园', '甜', '2018', '秋田书店'],
      });
    }
    final registry = SourceRegistry([const LocalStorageSource()]);
    final documents = SqliteDocumentStore(db);
    documents.saveReplica(
      DocumentReplica(
        id: const DocumentReplicaId('local-d1'),
        documentId: const DocumentId('d1'),
        sourceId: const SourceId('local'),
        locator: SourceLocator('/synthetic/volume1.cbz'),
      ),
    );
    offline = OfflineCoordinator(
      store: SqliteOfflineStore(db),
      documents: documents,
      replicas: documents,
      registry: registry,
      files: OfflineFiles('/synthetic-ui-offline'),
      usage: ReplicaUsage(),
      validateImage: (_) async {},
    );
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: (_) async {},
    );
    model = ComicDiscovery(
      store: store,
      registry: registry,
      catalog: catalog,
      importer: importer,
      metadata: metadata,
      wikipedia: wikipedia == null
          ? null
          : WikipediaPublicationService(
              db,
              client: wikipedia,
              moegirlClient: moegirl ?? _MoegirlFixture(),
              now: () => DateTime(2026, 1, 1),
            ),
    );
    sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: importer,
      discovery: model,
      describeSources: () => [],
    );
  }
  final Database db = sqlite3.openInMemory();
  final metadata = MetadataFixture();
  late final SqliteLibraryCatalog catalog;
  late final ComicDiscovery model;
  late final SourcesController sources;
  late final OfflineCoordinator offline;
  String identity() => jsonEncode({
    for (final table in [
      'series',
      'documents',
      'reading_progress',
      'series_metadata',
    ])
      table: [
        for (final row in db.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.from(row),
      ],
  });
  void dispose() {
    sources.dispose();
    db.dispose();
  }
}

class _WikipediaFixture extends WikipediaPublicationClient {
  final requests = <Object>[];
  bool fail = false;
  bool unsupported = false;

  @override
  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) async => [];

  @override
  Future<WikipediaPage> fetch({
    String? link,
    int? pageId,
    CancellationToken? cancellation,
  }) async {
    requests.add(pageId ?? link!);
    if (fail) throw const WikipediaPublicationException('无法连接维基百科。');
    return WikipediaPage(
      identity: const WikipediaPageIdentity(pageId: 42, title: '測試漫畫'),
      revision: 7,
      html: unsupported
          ? '<p>只有正文。</p>'
          : '''<h2 id="出版書籍">出版書籍</h2>
<h3 id="漫畫單行本">漫畫單行本</h3><table>
<tr><th rowspan="2">卷數</th><th colspan="2">日本 講談社</th><th>臺灣 東立出版社</th></tr>
<tr><th>發售日期</th><th>ISBN</th><th>發售日期</th></tr>
<tr><th>1</th><td>2025年1月1日</td><td>ISBN-1</td><td>2025年1月2日</td></tr>
<tr><th>2</th><td>2025年3月1日</td><td>ISBN-2</td><td>2025年3月2日</td></tr>
<tr><th>3</th><td>2027年1月1日（預定）</td><td></td><td>2025年4月2日</td></tr>
</table>''',
    );
  }
}

class _MoegirlFixture extends MoegirlPublicationClient {
  var revision = 1;
  var volumes = 1;
  var requests = 0;

  @override
  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) async => [];

  @override
  Future<WikipediaPage> fetch({
    String? link,
    WikipediaPageIdentity? previous,
    CancellationToken? cancellation,
  }) async {
    requests++;
    return WikipediaPage(
      identity: WikipediaPageIdentity(
        pageId: 42,
        title: '测试漫画',
        source: PublicationSource.moegirl,
        uri: previous?.uri ?? Uri.parse(link!),
      ),
      revision: revision,
      html:
          '''<h2>原作简介</h2><h3>出版信息</h3><p>日文版由集英社出版。</p>
<table><tr><th rowspan="2">卷</th><th colspan="2">日文版</th></tr>
<tr><th>出版日期</th><th>ISBN</th></tr>
<tr><th>1</th><td>2025年1月1日</td><td>ISBN 978-4-08-882011-8</td></tr>
${volumes == 2 ? '<tr><th>2</th><td>2025年2月1日</td><td>ISBN 978-4-08-882120-2</td></tr>' : ''}
</table>''',
    );
  }
}

Future<void> _openSeriesEdit(WidgetTester tester) async {
  await tester.tap(find.byTooltip('作品资料'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('编辑系列…'));
  await tester.pumpAndSettle();
}

Future<void> _captureDetail(
  WidgetTester tester,
  GlobalKey key,
  String name,
) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('/tmp/manjian-series-detail')
      ..createSync(recursive: true);
    File(
      '${directory.path}/$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
