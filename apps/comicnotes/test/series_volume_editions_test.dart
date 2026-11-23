import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/series_volume_editions.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets('artbook browsing has its own edition filter', (tester) async {
    final catalog = MemoryLibraryCatalog([
      _entry('main-taiwan', 1, edition: '台版'),
      _entry('album-japan', 8, edition: '日版', type: PublicationType.artbook),
    ]);
    await _open(tester, catalog);
    await _chooseFilter(tester, '台版');
    expect(_row('main-taiwan'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapLibrarySidebar(tester, '画集');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is CNPosterCard && widget.title == '第 8 卷',
      ),
    );
    await tester.pumpAndSettle();
    expect(_row('album-japan'), findsOneWidget);
    await _chooseFilter(tester, '日版');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    await _enterDetail(tester);
    expect(_filter('台版'), findsOneWidget);
    expect(_row('main-taiwan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('counts each visible tag once per file and matches all chosen tags', () {
    final entries = [
      _entry('taiwan', 1, edition: '臺版'),
      _entry('japan', 1, edition: '日版'),
      _entry('color', 1, edition: '彩版 / 臺版 / 彩版'),
      _entry('legacy', 2, fileName: '版本测试 台版第2卷 [4K].cbz', manual: false),
      _entry('cleared', 3, fileName: '版本测试 台版第3卷 [4K].cbz'),
      _entry('unknown', 4, fileName: '講談社 日本語 原文第4卷'),
      _entry('custom', 5, edition: '台版 · 首刷特装'),
    ];
    final options = seriesEditionOptions([...entries, entries[2]]);
    expect(
      {for (final option in options) option.label: option.count},
      {'台版': 4, '日版': 1, '彩版': 1, '4K': 1, '首刷特装': 1, null: 2},
    );
    final combination = SeriesEditionFilter.byTags(['台版', '彩版', '台版']);
    final reordered = SeriesEditionFilter.byTags(['彩版', '台版']);
    expect(combination.tags, {'台版', '彩版'});
    expect(combination, reordered);
    expect(combination.hashCode, reordered.hashCode);
    expect(SeriesEditionFilter.byTags([]), const SeriesEditionFilter.all());
    expect(
      const SeriesEditionFilter.untagged(),
      isNot(const SeriesEditionFilter.all()),
    );
    Iterable<String> matching(SeriesEditionFilter filter) =>
        entries.where(filter.matches).map((entry) => entry.document.id.value);
    expect(matching(SeriesEditionFilter.byTags(['台版'])), [
      'taiwan',
      'color',
      'legacy',
      'custom',
    ]);
    expect(matching(combination), ['color']);
    final inverse = combination.inverted();
    expect(inverse, isNot(combination));
    expect(inverse.inverted(), combination);
    expect(matching(inverse), [
      'taiwan',
      'japan',
      'legacy',
      'cleared',
      'unknown',
      'custom',
    ]);
    expect(matching(SeriesEditionFilter.byTags(['4K'])), ['legacy']);
    expect(matching(const SeriesEditionFilter.untagged()), [
      'cleared',
      'unknown',
    ]);
    expect(matching(const SeriesEditionFilter.untagged().inverted()), [
      'taiwan',
      'japan',
      'color',
      'legacy',
      'custom',
    ]);
    expect(const SeriesEditionFilter.all().inverted().isAll, isTrue);

    final selected = SeriesEditionFilter.byTags(['港版', '4K']);
    final missing = seriesEditionOptions(
      entries,
      selected: selected,
    ).singleWhere((option) => option.label == '港版');
    expect(missing.count, 0);
    expect(
      seriesEditionOptions(
        entries.take(2),
        selected: const SeriesEditionFilter.untagged(),
      ).singleWhere((option) => option.label == null).count,
      0,
    );
    expect(
      filterSeriesEdition(summarizeSeries(entries).single, selected).documents,
      isEmpty,
    );
  });

  testWidgets(
    'resource filter inverts the applied combination and restores it',
    (tester) async {
      final catalog = MemoryLibraryCatalog([
        _entry('taiwan', 1, edition: '台版'),
        _entry('color', 2, edition: '台版 · 彩版'),
        _entry('japan', 3, edition: '日版'),
        _entry('unknown', 4),
      ]);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      await _open(tester, catalog, preferences: preferences);
      await tester.tap(
        find.byKey(const ValueKey('series-workspace-page-resources')),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('series-edition-invert'));
      final condition = SeriesEditionFilter.byTags(['台版', '彩版']);
      expect(toggle, findsNothing);
      await _openFilter(tester);
      await tester.tap(_tagOption('台版'));
      await tester.pumpAndSettle();
      await tester.tap(_tagOption('彩版'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(_row('color'), findsOneWidget);
      expect(_row('taiwan'), findsNothing);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(condition.inverted())), findsOneWidget);
      expect(_row('color'), findsNothing);
      for (final id in ['taiwan', 'japan', 'unknown']) {
        expect(_row(id), findsOneWidget);
      }

      await _openFilter(tester);
      final inverseOption = find.byKey(
        const ValueKey('series-edition-draft-invert'),
      );
      expect(tester.widget<CheckboxListTile>(inverseOption).value, isTrue);
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(condition.inverted())), findsOneWidget);

      await tester.tap(find.byTooltip('多选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选筛选结果'));
      await tester.pumpAndSettle();
      expect(find.text('已选 3 项'), findsOneWidget);
      await tester.tap(find.text('反选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 0 项'), findsOneWidget);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(condition)), findsOneWidget);
      expect(_row('color'), findsOneWidget);
      expect(_row('unknown'), findsNothing);
      expect(find.byTooltip('退出多选'), findsNothing);
      expect(catalog.entries, hasLength(4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('version selector matches the icon-only volume tools', (
    tester,
  ) async {
    _viewport(tester, const Size(280, 640));
    final edition = '自定义版本${'长名称' * 22}';
    final selected = SeriesEditionFilter.byTags([edition]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SeriesEditionFilterMenu(
              options: seriesEditionOptions([
                _entry('custom', 1, edition: edition),
                _entry('unknown', 2),
              ]),
              selected: selected,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('series-edition-filter-menu')),
      findsOneWidget,
    );
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('版本'), findsNothing);
    expect(find.byIcon(CupertinoIcons.tag), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('series-edition-filter-menu'))),
      const Size(32, 32),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('version dialog applies a draft and discards cancelled changes', (
    tester,
  ) async {
    _viewport(tester, const Size(360, 640));
    final options = seriesEditionOptions([
      _entry('taiwan-1', 1, edition: '台版'),
      _entry('color', 2, edition: '台版 · 彩版'),
      _entry('japan-1', 1, edition: '日版'),
      _entry('unknown', 3),
    ]);
    var selected = const SeriesEditionFilter.all();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => SeriesEditionFilterMenu(
              options: options,
              selected: selected,
              onChanged: (value) => update(() => selected = value),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openFilter(tester);
    expect(find.text('按版本标签筛选'), findsOneWidget);
    expect(find.text('台版 · 彩版'), findsNothing);
    expect(_tagOption('台版'), findsOneWidget);
    expect(_tagOption('彩版'), findsOneWidget);
    await tester.tap(_tagOption('台版'));
    await tester.pumpAndSettle();
    await tester.tap(_tagOption('彩版'));
    await tester.pumpAndSettle();
    expect(selected.isAll, isTrue);
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(selected, SeriesEditionFilter.byTags(['彩版', '台版']));
    expect(_tagFilter(['台版', '彩版']), findsOneWidget);

    await _openFilter(tester);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(_tagFilter(['台版', '彩版']), findsOneWidget);
    await _openFilter(tester);
    await tester.tap(_tagOption(null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(selected.isUntagged, isTrue);
    expect(_filter(null), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'filter survives detail rebuild and reopening without changing data',
    (tester) async {
      final entries = [
        _entry('taiwan-1', 1, edition: '台版'),
        _entry('taiwan-2', 2, edition: '台版'),
        _entry('japan', 1, edition: '日版'),
        _entry('color', 1, edition: '台版 · 彩版'),
        _entry('unknown', 3),
      ];
      final catalog = MemoryLibraryCatalog(entries);
      final preferences = await _open(tester, catalog);
      await _chooseFilter(tester, '台版');
      expect(_row('taiwan-1'), findsOneWidget);
      expect(_row('taiwan-2'), findsOneWidget);
      expect(_row('color'), findsOneWidget);
      for (final id in ['japan', 'unknown']) {
        expect(_row(id), findsNothing);
      }
      expect(_filter('台版'), findsOneWidget);
      preferences.setSeriesVolumeLayout(SeriesVolumeLayout.comfortable);
      await tester.pumpAndSettle();
      expect(_filter('台版'), findsOneWidget);
      expect(_row('japan'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _enterDetail(tester);
      expect(_filter('台版'), findsOneWidget);
      expect(_row('japan'), findsNothing);

      await _openFilter(tester);
      await tester.tap(_tagOption('彩版'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(_tagFilter(['台版', '彩版']), findsOneWidget);
      expect(_row('color'), findsOneWidget);
      expect(_row('taiwan-1'), findsNothing);
      expect(_row('japan'), findsNothing);

      await _openFilter(tester);
      await tester.tap(_tagOption('日版'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(_tagFilter(['台版', '彩版', '日版']), findsOneWidget);
      expect(find.text('没有同时符合所选标签的卷册。'), findsOneWidget);
      expect(_row('color'), findsNothing);
      final toolbar = find
          .ancestor(
            of: find.byKey(const ValueKey('series-volume-tools')),
            matching: find.byType(Column),
          )
          .first;
      expect(
        tester
            .widgetList<EditionTag>(
              find.descendant(of: toolbar, matching: find.byType(EditionTag)),
            )
            .map((tag) => tag.label),
        unorderedEquals(['台版', '彩版', '日版']),
      );
      await tester.tap(find.text('显示全部版本'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(SeriesEditionFilter.all())),
        findsOneWidget,
      );
      expect(_row('color'), findsOneWidget);
      expect(_row('japan'), findsOneWidget);

      await _chooseFilter(tester, null);
      expect(_row('unknown'), findsOneWidget);
      expect(_row('taiwan-1'), findsNothing);
      expect(catalog.entries, entries);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'macOS keeps the volume actions usable in a narrow series window',
    (tester) async {
      final previousToolbar = CNCompactWindowToolbar.available;
      final previousGlass = CNNativeGlass.available;
      CNCompactWindowToolbar.available = true;
      CNNativeGlass.available = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNCompactWindowToolbar.available = previousToolbar;
        CNNativeGlass.available = previousGlass;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      final catalog = MemoryLibraryCatalog([
        for (var number = 1; number <= 21; number++)
          _entry('volume-$number', number, edition: '日版'),
      ]);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesVolumesPerPage(20);
      addTearDown(preferences.dispose);
      await _open(tester, catalog, preferences: preferences);
      tester.view.physicalSize = const Size(350, 1000);
      await tester.pumpAndSettle();

      final heading = find.byKey(const ValueKey('series-volume-list-heading'));
      final tools = find.byKey(const ValueKey('series-volume-tools'));
      expect(
        tester.getRect(heading).bottom,
        lessThan(tester.getRect(tools).top),
      );
      final toolbar = find.ancestor(
        of: tools,
        matching: find.byType(CNMacControlGroup),
      );
      final glass = find.descendant(
        of: toolbar,
        matching: find.byType(AppKitView),
      );
      final toolBounds = tester.getRect(tools);
      expect(glass, findsNothing);
      preferences.setLiquidGlass(true);
      await tester.pumpAndSettle();
      expect(glass, findsOneWidget);
      expect(tester.getRect(tools), toolBounds);
      for (final action in ['下一组卷册', '卷册显示设置', '版本筛选', '卷册排序']) {
        final button = find.byTooltip(action);
        await tester.ensureVisible(button);
        expect(button.hitTestable(), findsOneWidget);
      }

      await tester.tap(find.byTooltip('下一组卷册'));
      await tester.pumpAndSettle();
      expect(_row('volume-21'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('series detail scrollbar hugs the viewport right edge', (
    tester,
  ) async {
    final catalog = MemoryLibraryCatalog([
      for (var number = 1; number <= 24; number++)
        _entry('volume-$number', number),
    ]);
    await _open(tester, catalog);
    final scrollbar = find.byKey(const ValueKey('series-detail-scrollbar'));
    expect(scrollbar, findsOneWidget);
    final widget = tester.widget<RawScrollbar>(scrollbar);
    expect(widget.thumbVisibility, isTrue);
    expect(widget.scrollbarOrientation, ScrollbarOrientation.right);
    expect(widget.crossAxisMargin, 0);
    expect(tester.getRect(scrollbar).right, closeTo(1200, .1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'each version keeps its page anchor across sorting and page sizes',
    (tester) async {
      final catalog = MemoryLibraryCatalog([
        for (var number = 1; number <= 23; number++)
          _entry('taiwan-$number', number, edition: '台版'),
        for (var number = 1; number <= 3; number++)
          _entry('japan-$number', number, edition: '日版'),
      ]);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesVolumesPerPage(10);
      addTearDown(preferences.dispose);
      await _open(tester, catalog, preferences: preferences);
      await _chooseFilter(tester, '台版');
      expect(find.text('1 / 3'), findsNothing);
      await tester.tap(find.byTooltip('下一组卷册'));
      await tester.pumpAndSettle();
      expect(_row('taiwan-11'), findsOneWidget);
      await _chooseFilter(tester, '日版');
      expect(find.byTooltip('选择卷册范围'), findsNothing);
      expect(_row('japan-1'), findsOneWidget);
      await _chooseFilter(tester, '台版');
      expect(find.text('2 / 3'), findsNothing);
      expect(_row('taiwan-11'), findsOneWidget);
      await tester.tap(find.byTooltip('卷册显示设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('每页 20 卷'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsNothing);
      await tester.tap(find.byTooltip('卷册排序'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('series-chapters-menu-item')),
        findsNothing,
      );
      await tester.tap(find.text('卷号降序').last);
      await tester.pumpAndSettle();
      expect(_row('taiwan-23'), findsOneWidget);
      expect(_row('japan-1'), findsNothing);
      tester.view.physicalSize = const Size(360, 1000);
      await tester.pumpAndSettle();
      expect(find.text('聚合目录'), findsNothing);
      expect(
        find.byKey(const ValueKey('series-chapters-action')),
        findsOneWidget,
      );
      expect(find.byTooltip('卷册排序'), findsOneWidget);
      expect(find.text('卷号升序'), findsNothing);
      expect(find.text('1 / 2'), findsNothing);
      expect(
        find.byKey(const ValueKey('series-edition-filter-menu')),
        findsOneWidget,
      );
      expect(_filter('台版'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'switching version clears hidden selections and scopes batch changes',
    (tester) async {
      final catalog = MemoryLibraryCatalog([
        _entry('taiwan-1', 1, edition: '台版'),
        _entry('taiwan-2', 2, edition: '台版'),
        _entry('taiwan-4', 4, edition: '台版'),
        _entry('japan-1', 1, edition: '日版'),
        _entry('japan-2', 2, edition: '日版'),
        _entry('japan-3', 3, edition: '日版'),
      ]);
      await _open(tester, catalog);
      await _chooseFilter(tester, '台版');
      final tools = find.byKey(const ValueKey('series-volume-tools'));
      expect(
        find.descendant(of: tools, matching: find.byTooltip('多选')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('多选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选筛选结果'));
      await tester.pumpAndSettle();
      expect(find.text('已选 3 项'), findsOneWidget);
      await _chooseFilter(tester, '日版');
      expect(find.textContaining('已选 '), findsNothing);
      expect(find.byTooltip('退出多选'), findsNothing);
      await tester.tap(find.byTooltip('多选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 0 项'), findsOneWidget);
      await tester.tap(find.text('全选筛选结果'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('批量修改卷名'));
      await tester.pumpAndSettle();
      expect(find.text('批量修改卷名 · 3 卷'), findsOneWidget);
      expect(find.byKey(const ValueKey('batch-title-volume-4')), findsNothing);
      expect(find.text('同一卷册的其他版本也会使用此卷名。'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('退出多选'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('卷册管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('批量设置版本…'));
      await tester.pumpAndSettle();
      expect(find.text('漫画 · 日版 3 个文件，已选 0 个'), findsOneWidget);
      expect(find.byKey(const ValueKey('edition-pick-taiwan-4')), findsNothing);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edition-preset-港版')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(_filter('日版'), findsOneWidget);
      expect(find.text('「日版」中暂无文件。'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('series-chapters-action')),
        findsNothing,
      );
      expect(
        catalog.entries
            .where((entry) => entry.edition == '港版')
            .map((entry) => entry.document.id.value),
        ['japan-1', 'japan-2', 'japan-3'],
      );
      expect(
        catalog.entries.where((entry) => entry.edition == '台版'),
        hasLength(3),
      );
      expect(catalog.entries, hasLength(6));
      await tester.tap(find.text('显示全部版本'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(SeriesEditionFilter.all())),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('aggregated chapters only open files from the chosen version', (
    tester,
  ) async {
    final requested = <DocumentId>[];
    final catalog = MemoryLibraryCatalog([
      _entry('taiwan-1', 1, edition: '台版'),
      _entry('taiwan-2', 2, edition: '台版'),
      _entry('japan-1', 1, edition: '日版'),
      _entry('japan-3', 3, edition: '日版'),
    ]);
    await _open(
      tester,
      catalog,
      openDocument: (id) async {
        requested.add(id);
        return _ChapterDocument(id);
      },
    );
    await _chooseFilter(tester, '日版');
    await tester.tap(find.byKey(const ValueKey('series-chapters-action')));
    await tester.pumpAndSettle();
    expect(requested, [
      const DocumentId('japan-1'),
      const DocumentId('japan-3'),
    ]);
    expect(find.text('japan-1 章节'), findsOneWidget);
    expect(find.text('japan-3 章节'), findsOneWidget);
    expect(find.text('taiwan-2 章节'), findsNothing);
    await tester.tap(find.byTooltip('关闭聚合目录'));
    await tester.pumpAndSettle();
    await _chooseFilter(tester, '台版');
    await tester.tap(find.byKey(const ValueKey('series-chapters-action')));
    await tester.pumpAndSettle();
    expect(requested.skip(2), [
      const DocumentId('taiwan-1'),
      const DocumentId('taiwan-2'),
    ]);
    expect(find.text('taiwan-1 章节'), findsOneWidget);
    expect(find.text('taiwan-2 章节'), findsOneWidget);
    expect(find.text('japan-3 章节'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

const _seriesId = SeriesId('edition-series');
const _seriesTitle = '版本筛选测试';
LibraryEntry _entry(
  String id,
  int number, {
  String? edition,
  String? fileName,
  bool manual = true,
  PublicationType type = PublicationType.volume,
}) => LibraryEntry(
  series: Series(id: _seriesId, title: _seriesTitle),
  publication: Publication(
    id: PublicationId('volume-$number'),
    seriesId: _seriesId,
    title: '第 $number 卷',
    number: number,
    type: type,
  ),
  document: Document(
    id: DocumentId(id),
    title: fileName,
    format: DocumentFormat.cbz,
    pageCount: 20,
  ),
  edition: edition,
  editionIsManual: manual,
);
Finder _tagFilter(Iterable<String> tags) =>
    find.byKey(ValueKey(SeriesEditionFilter.byTags(tags)));

Finder _filter(String? edition) => edition == null
    ? find.byKey(const ValueKey(SeriesEditionFilter.untagged()))
    : _tagFilter([edition]);

Finder _tagOption(String? label) => find.byKey(
  ValueKey(
    label == null ? 'series-edition-untagged' : 'series-edition-tag-$label',
  ),
);
Finder _row(String id) => find.byKey(ValueKey(DocumentId(id)));
void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<AppPreferencesStore> _open(
  WidgetTester tester,
  MemoryLibraryCatalog catalog, {
  AppPreferencesStore? preferences,
  Future<ComicDocument> Function(DocumentId)? openDocument,
}) async {
  _viewport(tester, const Size(1200, 1000));
  if (preferences == null) {
    preferences = AppPreferencesStore()..setStartupPage(AppStartupPage.library);
    addTearDown(preferences.dispose);
  }
  await tester.pumpWidget(
    ComicNotesApp(
      catalog: catalog,
      appPreferences: preferences,
      openDocument: openDocument,
    ),
  );
  await tester.pumpAndSettle();
  await _enterDetail(tester);
  return preferences;
}

Future<void> _enterDetail(WidgetTester tester) async {
  await tester.tap(
    find.byWidgetPredicate(
      (widget) => widget is CNPosterCard && widget.title == _seriesTitle,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openFilter(WidgetTester tester) async {
  final menu = find.byKey(const ValueKey('series-edition-filter-menu'));
  await tester.ensureVisible(menu);
  await tester.tap(menu);
  await tester.pumpAndSettle();
}

Future<void> _chooseFilter(WidgetTester tester, String? edition) async {
  await _openFilter(tester);
  final clear = find.descendant(
    of: find.byType(CNDialog),
    matching: find.widgetWithText(TextButton, '清除筛选'),
  );
  if (tester.widget<TextButton>(clear).onPressed != null) {
    await tester.tap(clear);
    await tester.pumpAndSettle();
  }
  final option = _tagOption(edition);
  await tester.ensureVisible(option);
  await tester.tap(option);
  await tester.pumpAndSettle();
  await tester.tap(find.text('应用'));
  await tester.pumpAndSettle();
}

class _ChapterDocument extends ComicDocument implements ComicInfoDocument {
  _ChapterDocument(this.id);
  @override
  final DocumentId id;
  @override
  ComicInfo get embeddedComicInfo => ComicInfo(
    chapters: [ComicChapter(title: '${id.value} 章节', pageIndex: 2)],
  );
  @override
  String get fingerprint => 'fixture-${id.value}';
  @override
  List<ComicPage> get pages => throw StateError('Directory reads no pages');
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  Future<Uint8List> readPage(int index) async =>
      throw StateError('Directory reads no images');
  @override
  void close() {}
}
