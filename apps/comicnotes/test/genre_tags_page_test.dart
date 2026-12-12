import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/library/genre_tags_page.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

void main() {
  test('genre colors are stable and adapt to brightness', () {
    final colors = {
      for (final tag in ['冒险', '恋爱', '日常', '悬疑', '校园', '科幻'])
        tag: genreTagColor(tag, dark: false),
    };
    for (final tag in colors.keys.toList().reversed) {
      expect(genreTagColor(tag, dark: false), colors[tag]);
      expect(genreTagColor(tag, dark: true), isNot(colors[tag]));
    }
    expect(colors.values.toSet().length, greaterThan(1));
  });

  for (final dark in [false, true]) {
    testWidgets('large genre directory searches and clears ($dark)', (
      tester,
    ) async {
      _viewport(tester, const Size(900, 650));
      final selected = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? CNTheme.dark() : CNTheme.light(),
          home: Scaffold(
            body: GenreTagsPage(
              tagCounts: {for (var i = 0; i < 100; i++) '题材$i': i + 1},
              onSelected: selected.add,
            ),
          ),
        ),
      );
      expect(find.text('100 个标签'), findsOneWidget);
      final first = find.byKey(const ValueKey('genre-tag-题材99'));
      final second = find.byKey(const ValueKey('genre-tag-题材98'));
      expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
      expect(
        tester.getTopLeft(second).dx,
        greaterThan(tester.getTopLeft(first).dx),
      );
      await tester.enterText(
        find.byKey(const ValueKey('genre-tag-search')),
        '题材42',
      );
      await tester.pump();
      expect(find.text('1 个匹配标签'), findsOneWidget);
      expect(find.text('43 个作品'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('genre-tag-题材42')));
      expect(selected, ['题材42']);
      await tester.enterText(
        find.byKey(const ValueKey('genre-tag-search')),
        '不存在',
      );
      await tester.pump();
      expect(find.text('没有找到匹配的标签'), findsOneWidget);
      await tester.tap(find.byTooltip('清除标签搜索'));
      await tester.pump();
      expect(find.text('100 个标签'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'empty genres explain how to populate the directory in a narrow view',
    (tester) async {
      _viewport(tester, const Size(340, 420));
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: GenreTagsPage(tagCounts: const {}, onSelected: (_) {}),
          ),
        ),
      );
      expect(find.text('还没有题材标签'), findsOneWidget);
      expect(find.textContaining('Bangumi'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tag search is prominent and keyboard accessible in a short narrow view',
    (tester) async {
      _viewport(tester, const Size(340, 260));
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: GenreTagsPage(
              tagCounts: const {'Manga': 2, '漫画': 1},
              onSelected: (_) {},
            ),
          ),
        ),
      );
      final field = find.byKey(const ValueKey('genre-tag-search'));
      expect(
        tester.getTopLeft(field).dy,
        greaterThan(tester.getBottomLeft(find.text('题材标签')).dy),
      );
      expect(tester.getSize(field).width, greaterThan(250));
      expect(tester.getSize(field).height, greaterThanOrEqualTo(40));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      await tester.enterText(field, '  mAnGa  ');
      await tester.pump();
      expect(find.text('1 个匹配标签'), findsOneWidget);
      expect(find.text('Manga'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GenreTagsPage),
          matching: find.text('漫画'),
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.text('2 个标签'), findsOneWidget);
      await tester.enterText(field, '没有此标签');
      await tester.pump();
      expect(find.text('没有找到匹配的标签'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'external tag query survives navigation and controller replacement',
    (tester) async {
      _viewport(tester, const Size(900, 650));
      final original = TextEditingController(text: '冒险');
      final replacement = TextEditingController(text: '校园');
      addTearDown(original.dispose);
      addTearDown(replacement.dispose);
      Widget mount(TextEditingController? controller) => MaterialApp(
        home: Scaffold(
          body: GenreTagsPage(
            key: const ValueKey('directory'),
            tagCounts: const {'冒险': 2, '校园': 1},
            onSelected: (_) {},
            searchController: controller,
          ),
        ),
      );
      await tester.pumpWidget(mount(original));
      expect(find.text('1 个匹配标签'), findsOneWidget);
      expect(find.byKey(const ValueKey('genre-tag-冒险')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      original.text = '校园';
      await tester.pumpWidget(mount(original));
      expect(find.byKey(const ValueKey('genre-tag-校园')), findsOneWidget);
      await tester.pumpWidget(mount(replacement));
      original.text = '冒险';
      await tester.pump();
      expect(find.byKey(const ValueKey('genre-tag-校园')), findsOneWidget);
      replacement.text = '冒险';
      await tester.pump();
      expect(find.byKey(const ValueKey('genre-tag-冒险')), findsOneWidget);
      await tester.pumpWidget(mount(null));
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('genre-tag-search')))
            .controller!
            .text,
        '冒险',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      replacement.clear();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'sidebar opens genre directory and filtered books return without expanding it',
    (tester) async {
      _viewport(tester, const Size(1200, 900));
      final entries = [
        for (final record in [('a', '1'), ('a', '2'), ('b', '1')])
          LibraryEntry(
            series: Series(id: SeriesId(record.$1), title: '系列${record.$1}'),
            publication: Publication(
              id: PublicationId('${record.$1}-${record.$2}'),
              seriesId: SeriesId(record.$1),
              title: '卷${record.$2}',
            ),
            document: Document(
              id: DocumentId('${record.$1}-${record.$2}'),
              format: DocumentFormat.cbz,
              pageCount: 1,
            ),
          ),
      ];
      final catalog = MemoryLibraryCatalog(entries);
      final store = _MetadataStore({
        'a': {
          'tags': ['共同', '共同', for (var i = 0; i < 80; i++) '题材$i'],
        },
        'b': {
          'tags': ['共同', '日常'],
        },
      });
      final discovery = _Discovery(store);
      addTearDown(discovery.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, sources: _Sources(discovery)),
      );
      await tester.pumpAndSettle();
      final railCount = tester
          .widgetList<CNSidebarItem>(find.byType(CNSidebarItem))
          .length;
      await tapLibraryDestination(tester, '题材标签');
      await tester.pumpAndSettle();
      expect(find.byType(GenreTagsPage), findsOneWidget);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(
        tester.widgetList<CNSidebarItem>(find.byType(CNSidebarItem)).length,
        railCount,
      );
      await tester.enterText(
        find.byKey(const ValueKey('genre-tag-search')),
        '共同',
      );
      await tester.pump();
      expect(
        find.text('2 个作品'),
        findsOneWidget,
        reason:
            'Multiple volumes and repeated metadata tags count each series once',
      );
      await tester.tap(find.byKey(const ValueKey('genre-tag-共同')));
      await tester.pumpAndSettle();
      expect(find.byType(GenreTagsPage), findsNothing);
      expect(find.text('共同'), findsOneWidget);
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      expect(
        tester.widget<IconButton>(libraryDestination('题材标签')).isSelected,
        isTrue,
      );
      await tester.tap(find.text('全部题材标签'));
      await tester.pumpAndSettle();
      expect(find.byType(GenreTagsPage), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('genre-tag-search')))
            .controller!
            .text,
        '共同',
      );
      expect(find.text('1 个匹配标签'), findsOneWidget);
      expect(
        catalog.entries.map((entry) => entry.document.id),
        entries.map((entry) => entry.document.id),
      );
      expect(catalog.entries.every((entry) => entry.progress == null), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _MetadataStore extends Fake implements DiscoveryStore {
  _MetadataStore(this.values);
  final Map<String, Map<String, dynamic>> values;
  @override
  Map<String, Set<String>> tagsForSeries(Iterable<String> seriesIds) => {
    for (final id in seriesIds)
      id: (values[id]!['tags'] as List).cast<String>().toSet(),
  };
}

class _Discovery extends ChangeNotifier implements ComicDiscovery {
  _Discovery(this.store);
  @override
  final DiscoveryStore store;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sources extends Fake implements SourcesController {
  _Sources(this.discovery);
  @override
  final ComicDiscovery discovery;
  @override
  final registry = SourceRegistry(const []);
}
