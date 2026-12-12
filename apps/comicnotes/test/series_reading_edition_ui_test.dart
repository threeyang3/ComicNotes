import 'dart:io';

import 'dart:typed_data';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_reading_editions.dart';
import 'package:comicnotes/features/library/series_volume_editions.dart';
import 'package:comicnotes/features/library/series_volume_rail.dart';
import 'package:comicnotes/features/library/series_volume_row.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets('reading home defaults to Taiwan and starts its exact file', (
    tester,
  ) async {
    final entries = [
      _entry('tw-1', 1, edition: '臺灣版'),
      _entry('tw-extra', null, edition: '台版'),
      _entry('jp-1', 1, edition: '日版', page: 9, day: 19),
      _entry('jp-2', 2, edition: '日版'),
    ];
    final opened = <DocumentId>[];
    final preferences = await _open(
      tester,
      MemoryLibraryCatalog(entries),
      opened,
    );
    expect(preferences.value.seriesReadingEditions, isEmpty);
    expect(_row('tw-1'), findsOneWidget);
    expect(_row('tw-extra'), findsNothing);
    expect(_row('jp-1'), findsNothing);
    expect(_row('jp-2'), findsNothing);
    expect(
      tester.widget<SeriesVolumeRail>(find.byType(SeriesVolumeRail)).itemCount,
      1,
    );
    final header = tester.widget<SeriesDetailHeader>(
      find.byType(SeriesDetailHeader),
    );
    expect(header.summary.documents.map((e) => e.document.id.value), ['tw-1']);
    expect(header.summary.lastRead, isNull);
    expect(find.text('馆藏 1 卷'), findsOneWidget);
    expect(find.text('1 个本机可读'), findsOneWidget);
    expect(find.text('继续阅读'), findsNothing);
    final first = tester.widget<SeriesVolumeRow>(
      find.byWidgetPredicate(
        (widget) =>
            widget is SeriesVolumeRow &&
            widget.entry.document.id.value == 'tw-1',
      ),
    );
    expect(first.hasHiddenPublicationVersions, isTrue);
    await _tap(tester, _section('special'));
    expect(_row('tw-extra'), findsOneWidget);
    expect(_row('tw-1'), findsNothing);
    await _tap(tester, _section('main'));
    await _tap(tester, find.widgetWithText(FilledButton, '开始阅读'));
    expect(opened, [const DocumentId('tw-1')]);
    final reader = tester.widget<ComicReaderScreen>(
      find.byType(ComicReaderScreen),
    );
    expect(reader.document.id, const DocumentId('tw-1'));
    expect(reader.initialPage, 0);
    expect(entries[2].progress!.pageIndex, 9);
    await _unmount(tester);
  });

  for (final style in SeriesDetailStyle.values) {
    testWidgets(
      'next volume explains gaps and opens the right edition at page one ($style)',
      (tester) async {
        final opened = <DocumentId>[];
        await _open(
          tester,
          MemoryLibraryCatalog([
            _entry('tw-1', 1, edition: '台版', page: 19, completed: true),
            _entry('jp-2', 2, edition: '日版'),
            _entry('tw-3', 3, edition: '台版'),
          ]),
          opened,
          style: style,
        );
        final header = find.byType(SeriesDetailHeader);
        expect(
          find.descendant(
            of: header,
            matching: find.text('下一卷 · 第 3 卷 · 缺第 2 卷'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: header, matching: find.byType(CNProgressBar)),
          findsNothing,
        );
        await _tap(tester, find.widgetWithText(FilledButton, '阅读下一卷'));
        expect(opened, [const DocumentId('tw-3')]);
        final reader = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(reader.initialPage, 0);
        await _unmount(tester);
      },
    );

    testWidgets(
      'publication sections retain their own titles and files ($style)',
      (tester) async {
        final entries = [
          _entry('tw-2', 2, edition: '台版'),
          _entry('tw-1', 1, edition: '台版', page: 3),
          _entry('jp-1', 1, edition: '日版'),
          _entry(
            'art-1',
            1,
            edition: '日版',
            type: PublicationType.artbook,
            title: '色彩设定集',
            publicationId: 'artwork',
            page: 8,
            day: 20,
          ),
          _entry(
            'art-alt',
            1,
            edition: '台版',
            type: PublicationType.artbook,
            title: '色彩设定集',
            publicationId: 'artwork',
          ),
          _entry(
            'other-art',
            2,
            edition: '日版',
            type: PublicationType.artbook,
            title: '展览原画选',
            publicationId: 'other-artwork',
          ),
          _entry('special', null, edition: '日版'),
          _entry(
            'guide',
            1,
            edition: '港版',
            type: PublicationType.fanbook,
            title: '角色导览',
            publicationId: 'guide',
          ),
        ];
        final opened = <DocumentId>[];
        final catalog = MemoryLibraryCatalog(entries);
        await _open(tester, catalog, opened, style: style, allMedia: true);
        expect(_row('tw-1'), findsOneWidget);
        expect(_row('tw-2'), findsOneWidget);
        expect(_row('art-1'), findsNothing);
        expect(_row('special'), findsNothing);
        if (style == SeriesDetailStyle.classic) {
          await _tap(tester, find.text('全部版本'));
        }
        final sectionOrder = [
          for (final name in ['main', 'special', 'artbook', 'reference'])
            tester.getTopLeft(_section(name)).dx,
        ];
        expect(sectionOrder, orderedEquals([...sectionOrder]..sort()));

        await _tap(tester, _section('special'));
        expect(_row('special'), findsOneWidget);
        expect(_row('tw-1'), findsNothing);
        await _tap(tester, _section('reference'));
        expect(_row('guide'), findsOneWidget);
        expect(find.text('角色导览'), findsOneWidget);

        await _tap(tester, _section('artbook'));
        expect(_row('tw-1'), findsNothing);
        expect(_row('art-1'), findsOneWidget);
        expect(_row('art-alt'), findsOneWidget);
        expect(_row('other-art'), findsOneWidget);
        expect(find.text('色彩设定集'), findsNWidgets(2));
        expect(find.text('展览原画选'), findsOneWidget);
        expect(
          tester
              .widgetList<SeriesVolumeRow>(find.byType(SeriesVolumeRow))
              .map((row) => row.entry.document.id.value),
          ['art-1', 'art-alt', 'other-art'],
        );
        expect(_headerPage('4 / 20'), findsOneWidget);

        if (style == SeriesDetailStyle.cinematic) {
          await _tap(
            tester,
            find.byKey(const ValueKey('series-workspace-page-resources')),
          );
          await _tap(tester, find.text('全部版本'));
          expect(_row('art-alt'), findsOneWidget);
          expect(_row('tw-1'), findsNothing);
        }
        await _tap(
          tester,
          find.byKey(const ValueKey('series-chapters-action')),
        );
        expect(find.text('art-1 章节'), findsOneWidget);
        expect(find.text('other-art 章节'), findsOneWidget);
        expect(
          opened,
          unorderedEquals([
            const DocumentId('art-1'),
            const DocumentId('other-art'),
          ]),
        );
        await _tap(tester, find.byTooltip('关闭聚合目录'));
        opened.clear();
        await _tap(tester, _row('art-alt'));
        expect(opened, [const DocumentId('art-alt')]);
        final reader = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(reader.document.id, const DocumentId('art-alt'));
        await tester.pageBack();
        await tester.pumpAndSettle();
        await _enterSeries(tester);
        await _tap(tester, _section('main'));
        await _tap(tester, _row('tw-1'));
        expect(opened, [const DocumentId('art-alt'), const DocumentId('tw-1')]);
        expect(
          tester
              .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
              .document
              .id,
          const DocumentId('tw-1'),
        );
        expect(catalog.entries.map((entry) => entry.publication.id).toSet(), {
          const PublicationId('volume-1'),
          const PublicationId('volume-2'),
          const PublicationId('artwork'),
          const PublicationId('other-artwork'),
          const PublicationId('extra'),
          const PublicationId('guide'),
        });
        await _unmount(tester);
      },
      variant: TargetPlatformVariant.only(
        style == SeriesDetailStyle.cinematic
            ? TargetPlatform.iOS
            : TargetPlatform.macOS,
      ),
    );
  }

  testWidgets(
    'manual edition changes resume target and stays independent of resource filters',
    (tester) async {
      final entries = [
        _entry('tw-1', 1, edition: '台版', page: 4),
        _entry('tw-3', 3, edition: '台版'),
        _entry('jp-1', 1, edition: '日版', page: 9, day: 19),
      ];
      final catalog = MemoryLibraryCatalog(entries);
      final opened = <DocumentId>[];
      final preferences = await _open(tester, catalog, opened);
      expect(
        find.byKey(const ValueKey('series-publication-sections')),
        findsNothing,
      );
      expect(_headerPage('5 / 20'), findsOneWidget);
      await _chooseEdition(tester, entries, '日版');
      final japaneseKey = seriesReadingEditions(
        entries,
      ).singleWhere((e) => e.label == '日版').key;
      expect(preferences.value.seriesReadingEditions, {
        _seriesId.value: japaneseKey,
      });
      expect(_headerPage('10 / 20'), findsOneWidget);
      expect(_row('jp-1'), findsOneWidget);
      expect(_row('tw-1'), findsNothing);
      expect(find.text('馆藏 1 卷'), findsOneWidget);
      expect(find.text('1 个本机可读'), findsOneWidget);

      await _tap(
        tester,
        find.byKey(const ValueKey('series-workspace-page-resources')),
      );
      expect(_row('jp-1'), findsOneWidget);
      expect(_row('tw-1'), findsNothing);
      await _tap(
        tester,
        find.byKey(const ValueKey('series-edition-filter-menu')),
      );
      await _tap(tester, find.byKey(const ValueKey('series-edition-tag-台版')));
      await _tap(tester, find.text('应用'));
      expect(_row('jp-1'), findsNothing);
      await _tap(
        tester,
        find.byKey(const ValueKey('series-workspace-page-reading')),
      );
      expect(_row('jp-1'), findsOneWidget);
      expect(_row('tw-1'), findsNothing);
      expect(_headerPage('10 / 20'), findsOneWidget);

      await _tap(tester, find.widgetWithText(FilledButton, '继续阅读'));
      expect(opened, [const DocumentId('jp-1')]);
      final reader = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(reader.document.id, const DocumentId('jp-1'));
      expect(reader.initialPage, 9);
      expect(
        catalog.browseDocument(const DocumentId('tw-1'))!.progress!.pageIndex,
        4,
      );
      await _unmount(tester);
    },
  );

  testWidgets('One Piece resumes the exact resource edition after restart', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('one-piece-reading-');
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/preferences.json');
    const spread = '集英社 · 日版 · 彩版 · 双页';
    const single = '集英社 · 日版 · 彩版 · 单页';
    final choice = SeriesEditionFilter.exact(spread.split(' · '));
    final entries = [
      _entry('tw-1', 1, edition: '东立 · 台版', page: 12, day: 23),
      _entry('jp-spread-1', 1, edition: spread),
      _entry('jp-spread-2', 2, edition: spread, page: 6),
      _entry('jp-single-2', 2, edition: single, page: 13, day: 24),
    ];
    final opened = <DocumentId>[];
    Future<void> start({
      AppStartupPage page = AppStartupPage.library,
      SeriesDetailStyle style = SeriesDetailStyle.cinematic,
    }) async {
      final preferences = AppPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      preferences.setSeriesDetailStyle(style);
      preferences.setStartupPage(page);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(entries),
          appPreferences: preferences,
          openDocument: (id) async {
            opened.add(id);
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();
    }

    void checkReader() {
      final reader = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(reader.document.id, const DocumentId('jp-spread-2'));
      expect(reader.initialPage, 6);
    }

    _viewport(tester, const Size(1200, 1000));
    await start();
    await _enterSeries(tester);
    await _tap(
      tester,
      find.byKey(const ValueKey('series-workspace-page-resources')),
    );
    await _tap(tester, find.byKey(ValueKey(('edition-choice', choice))));
    await _tap(
      tester,
      find.byKey(const ValueKey('series-workspace-page-reading')),
    );
    expect(_headerPage('7 / 20'), findsOneWidget);
    await _unmount(tester);

    await start();
    await _enterSeries(tester);
    expect(_row('jp-spread-2'), findsOneWidget);
    expect(_row('jp-single-2'), findsNothing);
    expect(_row('tw-1'), findsNothing);
    await _tap(tester, find.widgetWithText(FilledButton, '继续阅读'));
    checkReader();
    await _unmount(tester);

    await start(style: SeriesDetailStyle.classic);
    await _enterSeries(tester);
    await _tap(tester, find.widgetWithText(FilledButton, '继续阅读'));
    checkReader();
    await _unmount(tester);

    await start();
    await _tap(tester, libraryDestination('媒体库'));
    await _tap(tester, find.byKey(ValueKey('media-read-${_seriesId.value}')));
    checkReader();
    await _unmount(tester);

    await start(page: AppStartupPage.home);
    await _tap(
      tester,
      find.byKey(ValueKey('home-reading-open:${_seriesId.value}')),
    );
    checkReader();
    expect(opened, List.filled(4, const DocumentId('jp-spread-2')));
    await _unmount(tester);
  });

  testWidgets(
    'One Piece continues from the last page to the selected color edition',
    (tester) async {
      const spread = '双页 · 彩版 · 日版 · 电子版 · 集英社';
      const one = '海贼王 第001卷 ROMANCE DAWN - 冒険の夜明け';
      const two = '海贼王 第002卷 VERSUS!!バギー海賊団';
      final entries = [
        _entry(
          'spread-1',
          null,
          edition: spread,
          type: PublicationType.volume,
          publicationId: 'jp-one',
          title: one,
          fileTitle: '$one -',
          page: 18,
        ),
        _entry(
          'spread-2',
          null,
          edition: spread,
          type: PublicationType.volume,
          publicationId: 'jp-two',
          title: two,
          fileTitle: two,
        ),
        _entry(
          'single-2',
          2,
          edition: '单页 · 彩版 · 日版 · 电子版 · 集英社',
          page: 8,
          day: 22,
        ),
        _entry('tw-2', 2, edition: '东立 · 台版 · 数位版 · 黑白单页', page: 14, day: 24),
      ];
      final opened = <DocumentId>[];
      final catalog = MemoryLibraryCatalog(entries);
      await _open(tester, catalog, opened);
      await _tap(
        tester,
        find.byKey(const ValueKey('series-workspace-page-resources')),
      );
      await _tap(
        tester,
        find.byKey(
          ValueKey((
            'edition-choice',
            SeriesEditionFilter.exact(spread.split(' · ')),
          )),
        ),
      );
      await _tap(
        tester,
        find.byKey(const ValueKey('series-workspace-page-reading')),
      );
      await _tap(tester, find.widgetWithText(FilledButton, '继续阅读'));
      ComicReaderScreen reader() =>
          tester.widget(find.byType(ComicReaderScreen));
      expect(reader().document.id, const DocumentId('spread-1'));
      expect(reader().initialPage, 18);
      final nextPage = find.byTooltip('下一页').hitTestable();
      await _waitForReader(tester, () => nextPage.evaluate().isNotEmpty);
      await _tap(tester, nextPage);
      final nextBook = find.text('继续阅读下一本').hitTestable();
      await _waitForReader(tester, () => nextBook.evaluate().isNotEmpty);
      await _tap(tester, nextBook);
      await _waitForReader(
        tester,
        () => reader().document.id == const DocumentId('spread-2'),
      );
      expect(find.text('选择下一卷版本'), findsNothing);
      expect(reader().document.id, const DocumentId('spread-2'));
      expect(reader().initialPage, 0);
      expect(opened, const [DocumentId('spread-1'), DocumentId('spread-2')]);
      expect(
        catalog
            .browseDocument(const DocumentId('single-2'))!
            .progress!
            .pageIndex,
        8,
      );
      expect(
        catalog.browseDocument(const DocumentId('tw-2'))!.progress!.pageIndex,
        14,
      );
      await _unmount(tester);
    },
  );

  testWidgets('an unread resource edition starts at its own first page', (
    tester,
  ) async {
    final opened = <DocumentId>[];
    final prefs = await _open(
      tester,
      MemoryLibraryCatalog([
        _entry('tw-1', 1, edition: '台版', page: 8),
        _entry('jp-2', 2, edition: '日版'),
      ]),
      opened,
    );
    final scope = (seriesId: _seriesId.value, media: null);
    final edition = SeriesEditionFilter.exact(['日版']);
    prefs.setSeriesResourceEdition(scope, edition);
    await tester.pumpAndSettle();
    await _tap(
      tester,
      find.byKey(const ValueKey('series-workspace-page-resources')),
    );
    await _tap(tester, find.text('全部版本'));
    expect(
      AppPreferences.fromJson(prefs.value.toJson()).readingEditionFor(scope),
      edition,
    );
    await _tap(
      tester,
      find.byKey(const ValueKey('series-workspace-page-reading')),
    );
    expect(_row('tw-1'), findsNothing);
    expect(find.widgetWithText(FilledButton, '继续阅读'), findsNothing);
    await _tap(tester, find.widgetWithText(FilledButton, '开始阅读'));
    final reader = tester.widget<ComicReaderScreen>(
      find.byType(ComicReaderScreen),
    );
    expect(reader.document.id, const DocumentId('jp-2'));
    expect(reader.initialPage, 0);
    await _unmount(tester);
  });

  testWidgets(
    'reading chapters keep the chosen edition and jump to its exact file',
    (tester) async {
      final opened = <DocumentId>[];
      await _open(
        tester,
        MemoryLibraryCatalog([
          _entry('tw-1', 1, edition: '台版'),
          _entry('tw-3', 3, edition: '台版'),
          _entry('jp-2', 2, edition: '日版'),
          _entry('jp-3', 3, edition: '日版'),
        ]),
        opened,
      );
      final aggregate = find.byKey(const ValueKey('series-chapters-action'));
      expect(aggregate.hitTestable(), findsOneWidget);
      expect(find.text('聚合目录').hitTestable(), findsOneWidget);
      expect(opened, isEmpty);
      await Scrollable.ensureVisible(
        tester.element(_row('tw-3')),
        alignment: .3,
      );
      await tester.pumpAndSettle();
      await tester.longPress(_row('tw-3'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('查看本卷目录…'));
      expect(opened, [const DocumentId('tw-3')]);
      expect(find.text('tw-3 章节'), findsOneWidget);
      await _tap(
        tester,
        find.descendant(of: find.byType(CNDialog), matching: find.text('全部卷册')),
      );
      expect(opened, [const DocumentId('tw-3'), const DocumentId('tw-1')]);
      expect(find.text('tw-1 章节'), findsOneWidget);
      expect(find.text('tw-3 章节'), findsOneWidget);
      expect(find.text('jp-2 章节'), findsNothing);
      expect(find.byTooltip('选择目录版别'), findsNothing);
      await _tap(tester, find.byTooltip('关闭聚合目录'));
      await tester.ensureVisible(aggregate);
      await _tap(tester, aggregate);
      expect(find.text('tw-1 章节'), findsOneWidget);
      expect(find.text('tw-3 章节'), findsOneWidget);
      expect(find.text('jp-2 章节'), findsNothing);
      expect(opened, [const DocumentId('tw-3'), const DocumentId('tw-1')]);
      await _tap(tester, find.text('tw-3 章节'));
      expect(opened.last, const DocumentId('tw-3'));
      final reader = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(reader.document.id, const DocumentId('tw-3'));
      expect(reader.initialPage, 2);
      await _unmount(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'missing preferred edition falls back without rewriting choice or progress',
    (tester) async {
      final entries = [
        _entry('tw-1', 1, edition: '台版'),
        _entry('jp-1', 1, edition: '日版', page: 9),
      ];
      final catalog = MemoryLibraryCatalog(entries);
      final opened = <DocumentId>[];
      final preferences = await _open(tester, catalog, opened);
      await _chooseEdition(tester, entries, '日版');
      final saved = {...preferences.value.seriesReadingEditions};
      catalog.saveDocumentEdition(const DocumentId('jp-1'), '港版');
      // Simulate the route rebuilding after refreshed catalog metadata arrives.
      preferences.setTheme(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(_row('tw-1'), findsOneWidget);
      expect(_row('jp-1'), findsNothing);
      expect(
        find.byKey(const ValueKey('series-reading-edition-fallback')),
        findsOneWidget,
      );
      expect(preferences.value.seriesReadingEditions, saved);
      expect(
        catalog.browseDocument(const DocumentId('jp-1'))!.progress!.pageIndex,
        9,
      );
      catalog.saveDocumentEdition(const DocumentId('jp-1'), '日版');
      preferences.setTheme(ThemeMode.light);
      await tester.pumpAndSettle();
      expect(_row('jp-1'), findsOneWidget);
      expect(_row('tw-1'), findsNothing);
      expect(
        find.byKey(const ValueKey('series-reading-edition-fallback')),
        findsNothing,
      );
      expect(_headerPage('10 / 20'), findsOneWidget);
      await _tap(
        tester,
        find.byKey(const ValueKey('series-reading-edition-menu')),
      );
      await _tap(tester, find.text('自动选择（优先台版）'));
      expect(preferences.value.seriesReadingEditions, isEmpty);
      expect(_row('tw-1'), findsOneWidget);
      expect(opened, isEmpty);
      await _unmount(tester);
    },
  );

  testWidgets(
    'edition menu fits narrow layouts and marks only the selected mode',
    (tester) async {
      _viewport(tester, const Size(280, 640));
      final editions = seriesReadingEditions([
        _entry('tw', 1, edition: '台版'),
        _entry('custom', 1, edition: '自定义${'长名称' * 20}'),
      ]);
      final selected = editions.last;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: SeriesReadingEditionMenu(
                editions: editions,
                selected: selected,
                preferredKey: null,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      final trigger = find.byKey(const ValueKey('series-reading-edition-menu'));
      expect(find.byTooltip('切换阅读版本'), findsOneWidget);
      expect(
        find.descendant(of: trigger, matching: find.byType(Text)),
        findsNothing,
      );
      expect(
        find.descendant(of: trigger, matching: find.byType(Icon)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: trigger,
          matching: find.byIcon(CupertinoIcons.doc_on_doc),
        ),
        findsOneWidget,
      );
      await _tap(tester, trigger);
      expect(find.text('${selected.label} · 1 个文件'), findsOneWidget);
      expect(find.text('自动选择（优先台版）'), findsOneWidget);
      final items = tester.widgetList<CNCheckedMenuItem<String>>(
        find.byType(CNCheckedMenuItem<String>),
      );
      expect(items.where((item) => item.checked).map((item) => item.value), [
        'automatic',
      ]);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  test(
    'explicit edition preferences survive restart and unrelated display changes',
    () {
      final directory = Directory.systemTemp.createTempSync(
        'reading-edition-prefs-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/preferences.json');
      final store = AppPreferencesStore(file: file);
      addTearDown(store.dispose);
      store.setSeriesReadingEdition('series-a', '["日版"]');
      store.setSeriesReadingEdition('series-b', '[]');
      store.setTheme(ThemeMode.dark);
      store.setVisibleLibraryColumns(
        singleBooks: false,
        columns: {'title'},
        styles: {},
      );
      final reopened = AppPreferencesStore(file: file);
      addTearDown(reopened.dispose);
      expect(reopened.value.seriesReadingEditions, {
        'series-a': '["日版"]',
        'series-b': '[]',
      });
      var notifications = 0;
      reopened.addListener(() => notifications++);
      reopened.setSeriesReadingEdition('series-a', '["日版"]');
      expect(notifications, 0);
      reopened.setSeriesReadingEdition('series-a', null);
      expect(reopened.value.seriesReadingEditions, {'series-b': '[]'});
      final finalStore = AppPreferencesStore(file: file);
      addTearDown(finalStore.dispose);
      expect(finalStore.value.seriesReadingEditions, {'series-b': '[]'});
    },
  );

  test(
    'invalid saved edition choices are ignored without losing valid choices',
    () {
      final parsed = AppPreferences.fromJson({
        'seriesReadingEditions': {
          'known': '["台版"]',
          'unknown': '[]',
          'old': '台版',
          'object': '{}',
          'number': '[1]',
          'blank': '[""]',
          'spaced': '[ "日版" ]',
          '': '["台版"]',
        },
      });
      expect(parsed.seriesReadingEditions, {
        'known': '["台版"]',
        'unknown': '[]',
      });
      expect(
        () => parsed.seriesReadingEditions['other'] = '[]',
        throwsUnsupportedError,
      );
      expect(
        AppPreferences.fromJson({
          'seriesReadingEditions': ['台版'],
        }).seriesReadingEditions,
        isEmpty,
      );
    },
  );

  test('failed preference writes preserve the previous selected edition', () {
    final directory = Directory.systemTemp.createTempSync(
      'reading-edition-failure-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/preferences.json');
    final store = AppPreferencesStore(file: file);
    addTearDown(store.dispose);
    store.setSeriesReadingEdition('series', '["日版"]');
    final saved = file.readAsStringSync();
    Directory('${file.path}.tmp').createSync();
    var notifications = 0;
    store.addListener(() => notifications++);
    expect(
      () => store.setSeriesReadingEdition('series', '["台版"]'),
      throwsA(isA<FileSystemException>()),
    );
    expect(store.value.seriesReadingEditions, {'series': '["日版"]'});
    expect(file.readAsStringSync(), saved);
    expect(notifications, 0);
  });
}

const _seriesId = SeriesId('reading-edition-series');
const _title = '海贼王';
LibraryEntry _entry(
  String id,
  int? number, {
  required String edition,
  int? page,
  bool completed = false,
  int day = 18,
  PublicationType? type,
  String? title,
  String? publicationId,
  String? fileTitle,
}) {
  final documentId = DocumentId(id);
  return LibraryEntry(
    series: Series(id: _seriesId, title: _title),
    publication: Publication(
      id: PublicationId(
        publicationId ?? (number == null ? 'extra' : 'volume-$number'),
      ),
      seriesId: _seriesId,
      title: title ?? (number == null ? '番外篇' : '第 $number 卷'),
      number: number,
      type:
          type ??
          (number == null ? PublicationType.special : PublicationType.volume),
    ),
    document: Document(
      id: documentId,
      format: DocumentFormat.cbz,
      pageCount: 20,
      fingerprint: 'fixture-$id',
      title: fileTitle,
    ),
    edition: edition,
    editionIsManual: true,
    replica: DocumentReplica(
      id: DocumentReplicaId('local-$id'),
      documentId: documentId,
      sourceId: const SourceId('local'),
      locator: SourceLocator('fixture/$id.cbz'),
      kind: DocumentReplicaKind.managedLocal,
    ),
    progress: page == null
        ? null
        : DocumentProgress(
            documentId: documentId,
            pageId: PageId('$id-$page'),
            pageIndex: page,
            completed: completed,
            updatedAt: DateTime.utc(2026, 11, day),
          ),
  );
}

Finder _row(String id) => find.byKey(ValueKey(DocumentId(id)));
Finder _section(String name) =>
    find.byKey(ValueKey('series-publication-section-$name'));
Finder _headerPage(String position) => find.descendant(
  of: find.byType(SeriesDetailHeader),
  matching: find.textContaining(
    RegExp(
      '(^| · )${RegExp.escape(position)}'
      r'$',
    ),
  ),
);
void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<AppPreferencesStore> _open(
  WidgetTester tester,
  MemoryLibraryCatalog catalog,
  List<DocumentId> opened, {
  SeriesDetailStyle style = SeriesDetailStyle.cinematic,
  bool allMedia = false,
}) async {
  _viewport(tester, const Size(1200, 1000));
  final preferences = AppPreferencesStore()
    ..setStartupPage(AppStartupPage.library)
    ..setSeriesDetailStyle(style);
  addTearDown(preferences.dispose);
  await tester.pumpWidget(
    ComicNotesApp(
      catalog: catalog,
      appPreferences: preferences,
      openDocument: (id) async {
        opened.add(id);
        return _Pages(id);
      },
    ),
  );
  await tester.pumpAndSettle();
  if (allMedia) await _tap(tester, libraryDestination('媒体库'));
  await _enterSeries(tester);
  return preferences;
}

Future<void> _enterSeries(WidgetTester tester) async {
  await _tap(
    tester,
    find.byWidgetPredicate(
      (widget) => widget is CNPosterCard && widget.title == _title,
    ),
  );
}

Future<void> _chooseEdition(
  WidgetTester tester,
  List<LibraryEntry> entries,
  String label,
) async {
  final key = seriesReadingEditions(
    entries,
  ).singleWhere((edition) => edition.label == label).key;
  await _tap(tester, find.byKey(const ValueKey('series-reading-edition-menu')));
  await _tap(tester, find.byKey(ValueKey('series-reading-edition-$key')));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: .3);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _waitForReader(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100; i++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(ready(), isTrue, reason: 'Reader did not finish loading its page');
}

Future<void> _unmount(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

class _Pages extends ComicDocument implements ComicInfoDocument {
  _Pages(this.id);
  @override
  final DocumentId id;
  @override
  String get fingerprint => 'fixture-${id.value}';
  @override
  ComicInfo get embeddedComicInfo => ComicInfo(
    chapters: [ComicChapter(title: '${id.value} 章节', pageIndex: 2)],
  );
  static final _image = Uint8List.fromList(
    img.encodePng(img.Image(width: 32, height: 48)),
  );
  @override
  late final pages = [
    for (var i = 0; i < 20; i++)
      ComicPage(
        id: PageId('${id.value}-$i'),
        index: i,
        name: '$i.png',
        size: _image.length,
        locator: SourcePageLocator(
          entryName: '$i.png',
          entryOccurrence: 0,
          archiveOrder: i,
          uncompressedSize: _image.length,
          crc32: 0,
        ),
      ),
  ];
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async => _image;
  @override
  void close() {}
}
