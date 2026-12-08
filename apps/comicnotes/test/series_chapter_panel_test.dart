import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/series_chapter_loader.dart';
import 'package:comicnotes/features/library/series_chapter_panel.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets(
    'PDF volumes expose bookmarks in the series directory',
    (tester) async {
      final volumes = [_pdfVolume(1), _pdfVolume(2)];
      final catalog = MemoryLibraryCatalog(volumes);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      final opened = <DocumentId>[];
      final released = <DocumentId>[];
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) async {
            opened.add(id);
            return _DirectoryDocument(
              id,
              ComicChapter(title: 'PDF 书签 ${id.value}', pageIndex: 5),
              () => released.add(id),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('media-poster-pdf-series')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('series-chapters-action')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.text('聚合目录')),
        findsOneWidget,
      );
      expect(find.text('PDF 书签 pdf-1'), findsOneWidget);
      expect(find.text('PDF 书签 pdf-2'), findsOneWidget);
      expect(find.text('P.6'), findsNWidgets(2));
      expect(opened, volumes.map((entry) => entry.document.id).toList());
      expect(released, opened);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'aggregate directory adds one PDF and sends its edition to batch',
    (tester) async {
      final first = _pdfVolume(1, edition: '日版');
      final other = _pdfVolume(2, edition: '台版');
      final id = first.document.id;
      final catalog = MemoryLibraryCatalog([first, other]);
      List<DocumentId>? batch;
      var edited = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSeriesChapters(
                  context,
                  summary: catalog.seriesSummaries.single,
                  initialVolume: first,
                  loader: SeriesChapterLoader(
                    catalog: catalog,
                    openDocument: (id) async =>
                        _DirectoryDocument(id, null, () {}),
                  ),
                  onAddDirectory: (_, entry) async {
                    expect(entry.document.id, id);
                    edited = true;
                    catalog.saveChapterCache(
                      id,
                      DocumentChapterCacheEntry(
                        sourceVersion: 'edited',
                        chapters: [(title: '新增 PDF 章节', pageIndex: 2)],
                      ),
                    );
                    return true;
                  },
                  onBatchChapters: (_, entries) async {
                    batch = entries;
                    return false;
                  },
                ),
                child: const Text('打开聚合目录'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开聚合目录'));
      await tester.pumpAndSettle();
      expect(find.text('此卷没有章节目录'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('series-directory-add:pdf-1')),
      );
      await tester.pumpAndSettle();
      expect(edited, isTrue);
      expect(find.text('新增 PDF 章节'), findsOneWidget);
      expect(find.text('P.3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('series-directory-batch')));
      await tester.pumpAndSettle();
      expect(batch, [id]);
      expect(find.text('新增 PDF 章节'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'large directory shows saved chapters while a file is pending',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const seriesId = SeriesId('large-chapter-series');
      final series = Series(id: seriesId, title: '长篇目录');
      const volumeCount = 240;
      const first = DocumentId('volume-1');
      final catalog = _CountingChapterCatalog([
        for (var volume = 1; volume <= volumeCount; volume++)
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('publication-$volume'),
              seriesId: seriesId,
              number: volume,
              title: '第 $volume 卷',
            ),
            document: Document(
              id: DocumentId('volume-$volume'),
              format: DocumentFormat.cbz,
              pageCount: 20,
            ),
          ),
      ]);
      for (var volume = 2; volume <= volumeCount; volume++) {
        catalog.saveChapterCache(
          DocumentId('volume-$volume'),
          DocumentChapterCacheEntry(
            sourceVersion: 'fixture',
            chapters: [(title: '第 $volume 卷章节', pageIndex: 2)],
          ),
        );
      }
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      final pending = Completer<ComicDocument>();
      final requested = <DocumentId>[];
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) {
            requested.add(id);
            expect(id, first);
            return pending.future;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('media-poster-large-chapter-series')),
      );
      await tester.pumpAndSettle();
      expect(catalog.cacheReads, isEmpty);
      await tester.tap(find.byKey(const ValueKey('series-chapters-action')));
      await tester.pumpAndSettle();

      expect(requested, [first]);
      expect(find.text('正在读取目录…'), findsOneWidget);
      expect(find.text('第 2 卷章节').hitTestable(), findsOneWidget);
      expect(catalog.cacheReads.length, lessThan(volumeCount));
      expect(catalog.cacheReads.values, everyElement(1));

      Finder scope(String label) =>
          find.descendant(of: find.byType(Dialog), matching: find.text(label));
      await tester.tap(scope('单卷目录'));
      await tester.pumpAndSettle();
      expect(requested, [first]);
      expect(find.text('第 2 卷章节'), findsNothing);
      await tester.tap(scope('全部卷册'));
      await tester.pumpAndSettle();
      expect(requested, [first]);
      expect(find.text('第 2 卷章节').hitTestable(), findsOneWidget);

      var closed = false;
      pending.complete(
        _DirectoryDocument(
          first,
          const ComicChapter(title: '第一话', pageIndex: 3),
          () => closed = true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('第一话').hitTestable(), findsOneWidget);
      expect(closed, isTrue);
      expect(requested, [first]);
      expect(catalog.cacheReads.length, volumeCount);
      expect(catalog.cacheReads[first], 2);
      expect(
        catalog.cacheReads.entries
            .where((entry) => entry.key != first)
            .map((entry) => entry.value),
        everyElement(1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'late chapter reads are discarded after edition changes and pop',
    (tester) async {
      const seriesId = SeriesId('pending-editions');
      const taiwan = DocumentId('taiwan');
      const japan = DocumentId('japan');
      final series = Series(id: seriesId, title: '不同版别');
      final catalog = MemoryLibraryCatalog([
        for (final (id, edition) in [(taiwan, '台版'), (japan, '日版')])
          LibraryEntry(
            series: series,
            publication: Publication(
              id: const PublicationId('volume'),
              seriesId: seriesId,
              number: 1,
              title: '第 1 卷',
            ),
            document: Document(
              id: id,
              format: DocumentFormat.cbz,
              pageCount: 20,
            ),
            edition: edition,
          ),
      ]);
      final pending = {
        taiwan: Completer<ComicDocument>(),
        japan: Completer<ComicDocument>(),
      };
      final tokens = <DocumentId, CancellationToken>{};
      final closed = <DocumentId>[];
      final loader = SeriesChapterLoader(
        catalog: catalog,
        openDocument: (_) async =>
            throw StateError('Expected cancellable read'),
        openVolumeDocument: (id, token) {
          expect(tokens.containsKey(id), isFalse);
          tokens[id] = token;
          return pending[id]!.future;
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSeriesChapters(
                  context,
                  summary: catalog.seriesSummaries.single,
                  initialEditionScope: summarizeSeries([
                    catalog.entries.first,
                  ]).single,
                  loader: loader,
                ),
                child: const Text('查看目录'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('查看目录'));
      await tester.pumpAndSettle();
      final close = find.bySemanticsLabel('关闭聚合目录');
      expect(close, findsOneWidget);
      expect(
        tester
            .getSemantics(close)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      expect(tokens.keys, [taiwan]);
      await tester.tap(find.byTooltip('选择目录版别'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CNCheckedMenuItem<String>, '日版'));
      await tester.pumpAndSettle();
      expect(tokens.keys, [taiwan, japan]);
      expect(tokens[taiwan]!.isCancelled, isTrue);
      expect(tokens[japan]!.isCancelled, isFalse);

      void finish(DocumentId id) => pending[id]!.complete(
        _DirectoryDocument(
          id,
          ComicChapter(title: '${id.value} 迟到目录', pageIndex: 4),
          () => closed.add(id),
        ),
      );
      finish(taiwan);
      await tester.pumpAndSettle();
      expect(closed, [taiwan]);
      expect(catalog.chapterCache(taiwan), isNull);
      expect(find.text('taiwan 迟到目录'), findsNothing);
      expect(find.text('正在读取目录…'), findsOneWidget);

      Navigator.of(tester.element(find.byType(Dialog))).pop();
      await tester.pumpAndSettle();
      expect(tokens[japan]!.isCancelled, isTrue);
      finish(japan);
      await tester.pumpAndSettle();
      expect(closed, [taiwan, japan]);
      expect(catalog.chapterCache(japan), isNull);
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'series detail reads a single volume or an ordered chapter list',
    (tester) async {
      tester.view.physicalSize = const Size(1320, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const seriesId = SeriesId('chapter-series');
      const seriesTitle = '目录测试系列';
      final progress = DocumentProgress(
        documentId: const DocumentId('volume-1'),
        pageIndex: 7,
        updatedAt: DateTime.utc(2026),
      );
      final catalog = MemoryLibraryCatalog([
        for (final number in [3, 1, 2])
          LibraryEntry(
            series: Series(id: seriesId, title: seriesTitle),
            publication: Publication(
              id: PublicationId('publication-$number'),
              seriesId: seriesId,
              number: number,
              title: '第 $number 卷',
            ),
            document: Document(
              id: DocumentId('volume-$number'),
              format: DocumentFormat.cbz,
              pageCount: 20,
            ),
            progress: number == 1 ? progress : null,
          ),
      ]);

      final requested = <DocumentId>[];
      final closed = <DocumentId>[];
      var volumeTwoMissing = true;
      var openingReader = false;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          openDocument: (id) async {
            requested.add(id);
            if (id.value == 'volume-2' && volumeTwoMissing) {
              throw const ComicDocumentException('Missing fixture');
            }
            final number = int.parse(id.value.split('-').last);
            return _DirectoryDocument(
              id,
              ComicChapter(title: '第 $number 话开头', pageIndex: number * 4),
              () => closed.add(id),
              readable: openingReader,
            );
          },
        ),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text(seriesTitle).first);
      await tester.pumpAndSettle();
      expect(requested, isEmpty);

      await tester.tap(
        find.text('第 1 卷'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看本卷目录…'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));
      const first = DocumentId('volume-1');
      const second = DocumentId('volume-2');
      const third = DocumentId('volume-3');
      expect(requested, [first]);
      expect(closed, [first]);
      expect(inDialog('第 1 话开头'), findsOneWidget);
      expect(inDialog('P.5'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'第 5 页')), findsOneWidget);
      expect(inDialog('第 3 话开头'), findsNothing);

      await tester.tap(inDialog('全部卷册'));
      await tester.pumpAndSettle();
      expect(requested, [first, second, third]);
      expect(closed, [first, third]);
      expect(inDialog('重试'), findsOneWidget);
      expect(inDialog('第 3 话开头'), findsOneWidget);
      expect(inDialog('P.13'), findsOneWidget);
      expect(
        tester.getTopLeft(inDialog('第 1 话开头')).dy,
        lessThan(tester.getTopLeft(inDialog('第 3 话开头')).dy),
      );

      volumeTwoMissing = false;
      await tester.tap(inDialog('重试'));
      await tester.pumpAndSettle();
      expect(requested, [first, second, third, second]);
      expect(inDialog('第 2 话开头'), findsOneWidget);
      expect(inDialog('P.9'), findsOneWidget);
      expect(
        tester.getTopLeft(inDialog('第 2 话开头')).dy,
        lessThan(tester.getTopLeft(inDialog('第 3 话开头')).dy),
      );
      expect(inDialog('重试'), findsNothing);
      tester.semantics.tap(find.semantics.byLabel('关闭聚合目录'));
      await tester.pumpAndSettle();
      // Navigation is a visible sibling of sorting, never a setting in it.
      final chaptersAction = find.byKey(
        const ValueKey('series-chapters-action'),
      );
      expect(chaptersAction, findsOneWidget);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('聚合目录'))
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      await tester.tap(find.byTooltip('卷册排序'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('series-chapters-menu-item')),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(requested, [first, second, third, second]);
      await tester.tap(chaptersAction);
      await tester.pumpAndSettle();
      expect(requested, [first, second, third, second]);
      for (final number in [1, 2, 3]) {
        expect(inDialog('第 $number 话开头'), findsOneWidget);
      }
      expect(
        catalog.entries.singleWhere((e) => e.document.id == first).progress,
        same(progress),
      );
      expect(catalog.entries.where((e) => e.progress != null), hasLength(1));

      catalog.updateProgress(
        DocumentProgress(
          documentId: second,
          pageIndex: 2,
          updatedAt: DateTime.utc(2025),
        ),
      );
      openingReader = true;
      await tester.tap(inDialog('第 2 话开头'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(requested, [first, second, third, second, second]);
      final reader = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(reader.document.id, second);
      expect(reader.initialPage, 8);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'aggregate directory switches whole editions without filling missing volumes',
    (tester) async {
      tester.view.physicalSize = const Size(1320, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const seriesId = SeriesId('same-country-editions');
      const seriesTitle = '同地区不同版式';
      const digital = '台版 · 电子版';
      const scanned = '台版 · 扫描版';
      const digitalOne = DocumentId('digital-1');
      const digitalThree = DocumentId('digital-3');
      const scannedOne = DocumentId('scanned-1');
      const scannedTwo = DocumentId('scanned-2');
      const japanTwo = DocumentId('japan-2');
      final catalog = MemoryLibraryCatalog([
        for (final (id, number, edition) in [
          (scannedOne, 1, scanned),
          (scannedTwo, 2, '掃描 · 臺版'),
          (digitalOne, 1, digital),
          (digitalThree, 3, digital),
          (japanTwo, 2, '日版'),
        ])
          LibraryEntry(
            series: Series(id: seriesId, title: seriesTitle),
            publication: Publication(
              id: PublicationId('publication-$number'),
              seriesId: seriesId,
              number: number,
              title: '第 $number 卷',
            ),
            document: Document(
              id: id,
              format: DocumentFormat.cbz,
              pageCount: 20,
            ),
            edition: edition,
            progress: id == digitalThree || id == japanTwo
                ? DocumentProgress(
                    documentId: id,
                    pageIndex: 10,
                    updatedAt: DateTime.utc(2026, 1, id == japanTwo ? 2 : 1),
                  )
                : null,
          ),
      ]);
      final requested = <DocumentId>[];
      var openingReader = false;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          openDocument: (id) async {
            requested.add(id);
            return _DirectoryDocument(
              id,
              ComicChapter(
                title: '${id.value} 章节',
                pageIndex: id == scannedOne ? 9 : 2,
              ),
              () {},
              readable: openingReader,
            );
          },
        ),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text(seriesTitle).first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('series-edition-filter-menu')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('series-edition-tag-台版')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('series-chapters-action')));
      await tester.pumpAndSettle();

      final dialog = find.byType(Dialog);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));
      Finder chapter(DocumentId id) => inDialog('${id.value} 章节');
      expect(inDialog(digital), findsOneWidget);
      expect(chapter(digitalOne), findsOneWidget);
      expect(chapter(digitalThree), findsOneWidget);
      expect(chapter(scannedTwo), findsNothing);
      expect(requested, [digitalOne, digitalThree]);

      await tester.tap(inDialog('单卷目录'));
      await tester.pumpAndSettle();
      expect(chapter(digitalThree), findsOneWidget);
      expect(chapter(digitalOne), findsNothing);
      await tester.tap(find.byTooltip('选择目录版别'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(scanned).hitTestable());
      await tester.pumpAndSettle();
      expect(inDialog(scanned), findsOneWidget);
      expect(inDialog('此版别没有这一卷'), findsOneWidget);
      for (final id in [digitalOne, digitalThree, scannedOne, scannedTwo]) {
        expect(chapter(id), findsNothing);
      }
      expect(requested, [digitalOne, digitalThree]);

      await tester.tap(inDialog('全部卷册'));
      await tester.pumpAndSettle();
      expect(inDialog('此版别没有这一卷'), findsNothing);
      expect(chapter(scannedOne), findsOneWidget);
      expect(chapter(scannedTwo), findsOneWidget);
      expect(chapter(digitalThree), findsNothing);
      expect(requested, [digitalOne, digitalThree, scannedOne, scannedTwo]);

      openingReader = true;
      await tester.tap(chapter(scannedOne));
      await tester.pumpAndSettle();
      final reader = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(reader.document.id, scannedOne);
      expect(reader.initialPage, 9);
      expect(requested.last, scannedOne);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final dark in [false, true]) {
    testWidgets('long volume menu stays compact and legible (dark=$dark)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const seriesId = SeriesId('chapter-series');
      final series = Series(id: seriesId, title: '长篇系列');
      final catalog = MemoryLibraryCatalog([
        for (var number = 1; number <= 20; number++)
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('publication-$number'),
              seriesId: seriesId,
              number: number,
              title: '第 $number 卷',
            ),
            document: Document(
              id: DocumentId('volume-$number'),
              format: DocumentFormat.cbz,
              pageCount: 20,
            ),
          ),
      ]);
      final requested = <DocumentId>[];
      final loader = SeriesChapterLoader(
        catalog: catalog,
        openDocument: (id) async {
          requested.add(id);
          return _DirectoryDocument(
            id,
            ComicChapter(title: '${id.value} 章节', pageIndex: 3),
            () {},
          );
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? CNTheme.dark() : CNTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSeriesChapters(
                  context,
                  summary: catalog.seriesSummaries.single,
                  initialVolume: catalog.entries.first,
                  loader: loader,
                ),
                child: const Text('查看目录'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('查看目录'));
      await tester.pumpAndSettle();
      const first = DocumentId('volume-1');
      const last = DocumentId('volume-20');
      expect(requested, [first]);

      final selector = find.byTooltip('选择目录卷册');
      final anchor = tester.getRect(selector);
      final dialog = tester.getRect(find.byType(Dialog));
      await tester.tap(selector);
      await tester.pumpAndSettle();
      final firstOption = find.widgetWithText(CNCheckedMenuItem<int>, '第 1 卷');
      final menu = find.ancestor(
        of: firstOption,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      final menuRect = tester.getRect(menu);
      expect(anchor.width, lessThan(dialog.width / 2));
      expect(menuRect.width, lessThan(dialog.width / 2));
      expect(menuRect.height, lessThan(dialog.height / 2));
      expect(menuRect.top, greaterThanOrEqualTo(anchor.bottom));
      final foreground = tester
          .widget<Text>(
            find.descendant(of: firstOption, matching: find.text('第 1 卷')),
          )
          .style!
          .color!
          .computeLuminance();
      final background = tester
          .widget<Material>(menu)
          .color!
          .computeLuminance();
      final contrast = (foreground + .05) / (background + .05);
      expect(contrast < 1 ? 1 / contrast : contrast, greaterThan(4.5));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(firstOption, findsNothing);
      expect(requested, [first]);

      await tester.tap(selector);
      await tester.pumpAndSettle();
      final lastOption = find.widgetWithText(CNCheckedMenuItem<int>, '第 20 卷');
      await tester.ensureVisible(lastOption);
      await tester.pumpAndSettle();
      await tester.tap(lastOption);
      await tester.pumpAndSettle();
      expect(requested, [first, last]);
      expect(find.text('volume-20 章节'), findsOneWidget);
      expect(find.text('P.4'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

class _CountingChapterCatalog extends MemoryLibraryCatalog {
  _CountingChapterCatalog(super.seed);

  final cacheReads = <DocumentId, int>{};

  @override
  DocumentChapterCacheEntry? chapterCache(
    DocumentId id, {
    bool offline = false,
  }) {
    cacheReads.update(id, (reads) => reads + 1, ifAbsent: () => 1);
    return super.chapterCache(id, offline: offline);
  }
}

class _DirectoryDocument extends ComicDocument implements ComicInfoDocument {
  _DirectoryDocument(
    this.id,
    ComicChapter? chapter,
    this.onClose, {
    this.readable = false,
  }) : embeddedComicInfo = ComicInfo(chapters: [?chapter]);

  @override
  final DocumentId id;
  @override
  final ComicInfo embeddedComicInfo;
  final VoidCallback onClose;
  final bool readable;

  @override
  String get fingerprint => 'fixture-${id.value}';
  @override
  late final List<ComicPage> pages = readable
      ? [
          for (var index = 0; index < 20; index++)
            ComicPage(
              id: PageId('${id.value}-$index'),
              index: index,
              locator: SourcePageLocator(
                entryName: '$index.png',
                entryOccurrence: 0,
                archiveOrder: index,
                uncompressedSize: 4,
                crc32: 0,
              ),
              size: 4,
            ),
        ]
      : throw StateError('Chapter view requested pages');
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.sourceName,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async => readable
      ? image.encodePng(image.Image(width: 2, height: 2))
      : throw StateError('Chapter view requested page $index');
  @override
  void close() => onClose();
}

LibraryEntry _pdfVolume(int number, {String? edition}) {
  final series = Series(id: const SeriesId('pdf-series'), title: 'PDF 漫画');
  return LibraryEntry(
    series: series,
    publication: Publication(
      id: PublicationId('pdf-publication-$number'),
      seriesId: series.id,
      title: '第 $number 卷',
      number: number,
    ),
    document: Document(
      id: DocumentId('pdf-$number'),
      format: DocumentFormat.pdf,
      pageCount: 20,
    ),
    edition: edition,
  );
}
