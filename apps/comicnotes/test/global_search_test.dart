import 'dart:io';

import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/search/global_search_page.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'remote_fixture.dart';

LibraryEntry _book(
  String id, {
  String title = '雨夜漫画',
  String author = '作者青山',
  String volume = '第三卷',
  String? edition,
}) => LibraryEntry(
  series: Series(
    id: SeriesId('series-$id'),
    title: title,
    originalTitle: 'Rain Story $id',
    author: author,
  ),
  publication: Publication(
    id: PublicationId('volume-$id'),
    seriesId: SeriesId('series-$id'),
    title: volume,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    title: '文件名$id',
    pageCount: 10,
  ),
  edition: edition,
);

Annotation _note(
  String id, {
  String document = 'book',
  String title = '',
  String body = '',
  List<String> tags = const [],
  AnnotationSourceSnapshot? source,
  bool deleted = false,
  int minute = 0,
}) => Annotation(
  id: id,
  documentId: document,
  pageId: 'page-$id',
  pageIndex: 2,
  kind: AnnotationKind.bookmark,
  title: title,
  body: body,
  tags: tags,
  source: source,
  deletedAt: deleted ? DateTime.utc(2026, 11, 3) : null,
  createdAt: DateTime.utc(2026, 11, 3, 0, minute),
  updatedAt: DateTime.utc(2026, 11, 3, 0, minute),
);

void main() {
  test(
    'book metadata search trims, folds case, searches user metadata and deduplicates documents',
    () {
      final a = _book('a', edition: '台版修订');
      final b = _book('b', title: '另一部作品', author: '别的作者', volume: '特别篇');
      final entries = [a, b, a];
      for (final query in [
        '  RAIN STORY A ',
        '作者青山',
        '第三卷',
        '台版修订',
        '文件名a',
        '雨夜',
      ]) {
        expect(
          searchLibraryEntries(entries, query).map((e) => e.document.id.value),
          ['a'],
        );
      }
      expect(
        searchLibraryEntries(
          entries,
          '悬疑',
          tagsBySeries: {
            'series-a': {'悬疑'},
          },
        ).single.document.id,
        a.document.id,
      );
      expect(searchLibraryEntries(entries, ' '), isEmpty);
    },
  );

  test(
    'controller preserves navigation state and ignores selection-only changes',
    () {
      final controller = GlobalSearchController();
      addTearDown(controller.dispose);
      controller.field.text = '雨夜';
      controller.setScope(GlobalSearchScope.notes);
      controller.setNotePage(2);
      controller.field.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 2,
      );
      expect(controller.notePage, 2);
      controller.field.text = '新的文字';
      expect(controller.notePage, 0);
      expect(controller.scope, GlobalSearchScope.notes);
      controller.clear();
      expect(controller.query, isEmpty);
    },
  );

  testWidgets(
    'search groups books and active notes and opens their exact identities',
    (tester) async {
      _viewport(tester);
      final controller = GlobalSearchController();
      final book = _book('book', title: '共同关键词');
      final notes = MemoryAnnotationStore([
        _note('title', title: '共同关键词的收藏'),
        _note(
          'orphan',
          document: 'gone',
          title: '共同关键词的旧笔记',
          source: const AnnotationSourceSnapshot(
            seriesTitle: '失联作品',
            publicationTitle: '旧版',
          ),
        ),
        _note('deleted', title: '共同关键词的回收站笔记', deleted: true),
      ]);
      final openedBooks = <DocumentId>[], openedNotes = <AnnotationId>[];
      await _mount(
        tester,
        controller,
        MemoryLibraryCatalog([book]),
        notes,
        onBook: (entry) async => openedBooks.add(entry.document.id),
        onNote: (note) async => openedNotes.add(note.id),
      );
      expect(find.text('查找书库与笔记'), findsOneWidget);
      expect(find.byKey(const ValueKey('search-book-book')), findsNothing);
      await _search(tester, '共同关键词');
      expect(find.text('1 本漫画'), findsOneWidget);
      expect(find.text('2 则笔记'), findsOneWidget);
      expect(find.byKey(const ValueKey('search-note-deleted')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-book-book')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('search-note-orphan')));
      await tester.pumpAndSettle();
      expect(openedBooks, [book.document.id]);
      expect(openedNotes, [const AnnotationId('orphan')]);
      expect(find.textContaining('失联作品 · 旧版'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets(
    'note search covers title body tags and captured source without a live book',
    (tester) async {
      _viewport(tester);
      final controller = GlobalSearchController();
      final store = MemoryAnnotationStore([
        _note('title', title: '雨夜中的告别'),
        _note('body', body: '这段叙事有伏笔'),
        _note('tag', tags: ['人物表情']),
        _note(
          'source',
          document: 'removed',
          source: const AnnotationSourceSnapshot(
            seriesTitle: '失联作品',
            publicationTitle: '初版',
          ),
        ),
      ]);
      await _mount(tester, controller, MemoryLibraryCatalog(), store);
      for (final (query, identity) in [
        ('雨夜', 'title'),
        ('伏笔', 'body'),
        ('表情', 'tag'),
        ('失联作品', 'source'),
      ]) {
        await _search(tester, query);
        expect(find.text('1 则笔记'), findsOneWidget);
        expect(find.byKey(ValueKey('search-note-$identity')), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets(
    'book results show cached covers without opening a comic source',
    (tester) async {
      _viewport(tester);
      final controller = GlobalSearchController()..field.text = '雨夜';
      addTearDown(controller.dispose);
      final book = _book('cached');
      final missing = _book('uncached');
      final cachedRow = find.byKey(const ValueKey('search-book-cached'));
      final missingRow = find.byKey(const ValueKey('search-book-uncached'));
      final thumbnail = find.descendant(
        of: cachedRow,
        matching: find.byType(Image),
      );
      var opens = 0;
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'manjian-search-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final source = await File(
          '${directory.path}/sample.cbz',
        ).writeAsBytes(remoteArchive(count: 1));
        final covers = CoverCache(
          directory: directory.path,
          openDocument: (id) {
            opens++;
            return CbzDocument.open(source.path, id: id);
          },
        );
        addTearDown(covers.dispose);
        expect(await covers.load(book.document), isNotNull);
        expect(opens, 1);
        await _mount(
          tester,
          controller,
          MemoryLibraryCatalog([book, missing]),
          MemoryAnnotationStore(),
          covers: covers,
        );
        for (final row in [cachedRow, missingRow]) {
          final builder = tester
              .widget<FutureBuilder<({File file, bool preferred})?>>(
                find.descendant(
                  of: row,
                  matching: find.byType(
                    FutureBuilder<({File file, bool preferred})?>,
                  ),
                ),
              );
          await builder.future;
        }
        await tester.pump();
        await precacheImage(
          tester.widget<Image>(thumbnail).image,
          tester.element(thumbnail),
        );
      });
      await tester.pumpAndSettle();
      expect(thumbnail, findsOneWidget);
      expect(
        find.descendant(
          of: missingRow,
          matching: find.byType(CNPosterPlaceholder),
        ),
        findsOneWidget,
      );
      expect(opens, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'author-only metadata matches do not match every note from that author',
    (tester) async {
      _viewport(tester);
      final controller = GlobalSearchController();
      await _mount(
        tester,
        controller,
        MemoryLibraryCatalog([_book('book', author: '专属作者')]),
        MemoryAnnotationStore([_note('not-about-author', body: '画面的构图')]),
      );
      await _search(tester, '专属作者');
      expect(find.text('1 本漫画'), findsOneWidget);
      expect(find.text('0 则笔记'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('search-note-not-about-author')),
        findsNothing,
      );
      await _search(tester, '雨夜漫画');
      expect(find.text('1 则笔记'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('search-note-not-about-author')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets('scope changes, clearing, and empty results stay explicit', (
    tester,
  ) async {
    _viewport(tester);
    final controller = GlobalSearchController();
    await _mount(
      tester,
      controller,
      MemoryLibraryCatalog([_book('book', title: '同名')]),
      MemoryAnnotationStore([_note('n', title: '同名笔记')]),
    );
    await _search(tester, '同名');
    final scope = find.byType(
      CupertinoSlidingSegmentedControl<GlobalSearchScope>,
    );
    await tester.tap(find.descendant(of: scope, matching: find.text('笔记')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-book-book')), findsNothing);
    expect(find.byKey(const ValueKey('search-note-n')), findsOneWidget);
    await tester.tap(find.descendant(of: scope, matching: find.text('书库')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-book-book')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-note-n')), findsNothing);
    await _search(tester, '不存在');
    expect(find.text('没有找到匹配的内容'), findsOneWidget);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('查找书库与笔记'), findsOneWidget);
    expect(controller.query, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets(
    'notes are filtered before pagination and query/scope/page survive leaving search',
    (tester) async {
      _viewport(tester);
      final controller = GlobalSearchController();
      final store = _QueryStore([
        for (var i = 0; i < 65; i++)
          _note('note-$i', body: 'needle', minute: i),
        _note('trash', body: 'needle', deleted: true),
      ]);
      final catalog = MemoryLibraryCatalog();
      await _mount(tester, controller, catalog, store);
      await _search(tester, 'needle');
      controller.setScope(GlobalSearchScope.notes);
      await tester.pumpAndSettle();
      expect(find.text('65 则笔记'), findsOneWidget);
      final next = find.byTooltip('下一页笔记结果');
      await tester.scrollUntilVisible(
        next,
        600,
        scrollable: find.descendant(
          of: find.byKey(const PageStorageKey('global-search-results')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(controller.notePage, 1);
      expect(store.queries.last.offset, 30);
      expect(store.queries.every((q) => q.limit == 30), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await _mount(tester, controller, catalog, store);
      expect(controller.query, 'needle');
      expect(controller.scope, GlobalSearchScope.notes);
      expect(controller.notePage, 1);
      expect(store.queries.last.offset, 30);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  for (final dark in [false, true]) {
    testWidgets('narrow search layout is usable ($dark)', (tester) async {
      _viewport(tester, size: const Size(340, 520));
      final controller = GlobalSearchController();
      await _mount(
        tester,
        controller,
        MemoryLibraryCatalog([_book('book')]),
        MemoryAnnotationStore([_note('n', body: '雨夜笔记')]),
        dark: dark,
      );
      await _search(tester, '雨夜');
      expect(find.text('1 本漫画'), findsOneWidget);
      expect(find.text('1 则笔记'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    });
  }
}

void _viewport(WidgetTester tester, {Size size = const Size(900, 900)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _mount(
  WidgetTester tester,
  GlobalSearchController controller,
  LibraryCatalog catalog,
  AnnotationStore store, {
  bool dark = false,
  CoverCache? covers,
  Future<void> Function(LibraryEntry)? onBook,
  Future<void> Function(Annotation)? onNote,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? CNTheme.dark() : CNTheme.light(),
      home: Scaffold(
        body: GlobalSearchPage(
          catalog: catalog,
          store: store,
          controller: controller,
          covers: covers,
          onOpenBook: onBook ?? (_) async {},
          onOpenNote: onNote ?? (_) async {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String value) async {
  await tester.enterText(
    find.byKey(const ValueKey('global-search-field')),
    value,
  );
  await tester.pump(const Duration(milliseconds: 180));
  await tester.pumpAndSettle();
}

class _QueryStore extends MemoryAnnotationStore {
  _QueryStore(super.seed);
  final queries = <AnnotationQuery>[];
  @override
  List<Annotation> query(AnnotationQuery query) {
    queries.add(query);
    return super.query(query);
  }
}
