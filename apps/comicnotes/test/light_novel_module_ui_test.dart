import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/light_novel/light_novel_library_page.dart';
import 'package:comicnotes/features/light_novel/light_novel_module_panel.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

const _seriesId = SeriesId('novel-series');
const _publicationId = PublicationId('novel-v1');
const _documentId = DocumentId('novel-zh');
final _unitToggle = find.byKey(const ValueKey('library-unit-toggle'));
const _anchor = LightNovelTextAnchor(
  documentId: _documentId,
  fingerprint: 'epub-text-v1:zh',
  href: 'OPS/chapter.xhtml',
  cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
  quote: '这段合成原文用来验证段落摘录。',
  chapterTitle: '第一章',
);

void main() {
  testWidgets(
    'light novel section links to setup when the optional module is disabled',
    (tester) async {
      final store = LightNovelStore();
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryScreen(
            catalog: _catalog(),
            lightNovelStore: store,
            openDocument: (_) async =>
                throw StateError('No book opened by module settings'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final novels = find.widgetWithText(CNSidebarItem, '轻小说');
      expect(novels, findsOneWidget);
      await tester.tap(novels);
      await tester.pumpAndSettle();
      expect(find.text('启用轻小说模块'), findsOneWidget);
      expect(_unitToggle, findsNothing);
      expect(store.enabled, isFalse);
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      expect(find.text('轻小说模块'), findsOneWidget);
      await tester.tap(find.text('管理模块…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('启用轻小说模块'));
      await tester.pumpAndSettle();
      expect(store.installed, isTrue);
      expect(store.enabled, isTrue);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(novels, findsOneWidget);
      await tapLibraryManagement(tester, '轻小说');
      await tester.pumpAndSettle();
      expect(find.text('把轻小说加入书架'), findsOneWidget);
      await tester.tap(find.text('从书库添加系列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('合成轻小说'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(store.isLightNovelSeries(_seriesId), isTrue);
      expect(find.text('1 卷 · 2 个版本'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('comics, albums and novels open their own collections', (
    tester,
  ) async {
    final store = _store();
    final catalog = _catalog()
      ..add(_visualBook('comic', '合成漫画', PublicationType.volume))
      ..add(_visualBook('album', '合成画集', PublicationType.artbook));
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light(),
        home: LibraryScreen(
          catalog: catalog,
          lightNovelStore: store,
          openDocument: (_) async =>
              throw StateError('Browsing must not open books'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final (section, title, id) in [
      ('漫画', '合成漫画', 'comic'),
      ('画集', '合成画集', 'album'),
      ('轻小说', '合成轻小说', _seriesId.value),
    ]) {
      await tapLibrarySidebar(tester, section);
      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      for (final other in {'合成漫画', '合成画集', '合成轻小说'}..remove(title)) {
        expect(find.text(other), findsNothing);
      }
      await tester.tap(find.byKey(ValueKey('media-wanted-$id')));
      await tester.pumpAndSettle();
      expect(catalog.wantToReadSeriesIds, contains(SeriesId(id)));
    }
    await tapLibrarySidebar(tester, '欲读清单');
    await tester.pumpAndSettle();
    expect(find.byType(MediaLibraryScreen), findsOneWidget);
    for (final title in ['合成漫画', '合成画集', '合成轻小说']) {
      expect(find.text(title).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('media-wanted-album')));
    await tester.pumpAndSettle();
    expect(find.text('合成画集'), findsNothing);
    expect(catalog.wantToReadSeriesIds, {_seriesId, const SeriesId('comic')});
    expect(catalog.entries, hasLength(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'album and novel single books stay in their media layout and collection',
    (tester) async {
      tester.view.physicalSize = const Size(1040, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _store();
      addTearDown(store.dispose);
      final catalog = _catalog();
      final series = catalog.entries.first.series;
      final artbook = _visualBook(
        'album',
        '合成画集',
        PublicationType.artbook,
        series: series,
      );
      final secondArtbook = _visualBook(
        'another-album',
        '概念设计图册',
        PublicationType.artbook,
        series: series,
      );
      final comic = _visualBook(
        'comic',
        '合成漫画',
        PublicationType.volume,
        series: series,
      );
      catalog
        ..add(artbook)
        ..add(secondArtbook)
        ..add(comic);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: LibraryScreen(
            catalog: catalog,
            lightNovelStore: store,
            openDocument: (_) async => throw StateError('Browsing only'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final screen = find.byType(MediaLibraryScreen);
      final scroll = find.byKey(const ValueKey('media-library-scroll'));
      final search = find.byKey(const ValueKey('media-search'));
      final seriesPoster = find.byKey(
        ValueKey('media-poster-${series.id.value}'),
      );
      final posters = find.descendant(
        of: scroll,
        matching: find.byType(CNPosterCard),
      );
      final stableControls = [
        _unitToggle,
        find.byKey(const ValueKey('media-sort')),
        find.byKey(const ValueKey('media-toggle-filters')),
        find.byTooltip('媒体库封面尺寸'),
        find.byTooltip('卡片显示'),
        librarySectionManagement,
        search,
        find.byKey(const ValueKey('media-category-all')),
      ];

      List<Rect> layout() =>
          [...stableControls, posters.first].map(tester.getRect).toList();

      final sections = [
        ('画集', [artbook.document.id, secondArtbook.document.id]),
        ('轻小说', [_documentId, const DocumentId('novel-ja')]),
      ];
      for (final (section, expectedDocuments) in sections) {
        await tapLibrarySidebar(tester, section);
        await tester.pumpAndSettle();
        expect(seriesPoster, findsOneWidget);
        expect(posters, findsOneWidget);
        expect(find.byTooltip('切换到单本').hitTestable(), findsOneWidget);
        final mediaElement = tester.element(screen);
        final scrollElement = tester.element(scroll);
        await tester.enterText(search, series.title);
        await tester.pumpAndSettle();
        final seriesLayout = layout();

        await tester.tap(_unitToggle);
        await tester.pumpAndSettle();
        expect(screen, findsOneWidget);
        expect(tester.element(screen), same(mediaElement));
        expect(tester.element(scroll), same(scrollElement));
        expect(find.byTooltip('切换到系列').hitTestable(), findsOneWidget);
        expect(seriesPoster, findsNothing);
        expect(posters, findsNWidgets(expectedDocuments.length));
        expect(layout(), seriesLayout);
        expect(tester.widget<TextField>(search).controller!.text, series.title);
        for (final entry in catalog.entries) {
          final id = entry.document.id;
          final book = find.descendant(
            of: scroll,
            matching: find.byKey(ValueKey(id)),
          );
          if (expectedDocuments.contains(id)) {
            final cover = find.descendant(
              of: book,
              matching: find.byType(ComicCover),
            );
            expect(tester.widget<ComicCover>(cover).document.id, id);
          } else {
            expect(book, findsNothing);
          }
        }
        final (query, match) = section == '画集'
            ? ('概念设计图册', secondArtbook.document.id)
            : ('测试译者', _documentId);
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(posters, findsOneWidget);
        expect(find.byKey(ValueKey(match)), findsOneWidget);
        await tester.enterText(search, series.title);
        await tester.pumpAndSettle();
      }

      for (final (section, expectedDocuments) in sections) {
        await tapLibrarySidebar(tester, section);
        await tester.pumpAndSettle();
        expect(seriesPoster, findsNothing);
        expect(posters, findsNWidgets(expectedDocuments.length));
        expect(find.byTooltip('切换到系列').hitTestable(), findsOneWidget);
        final mediaElement = tester.element(screen);
        final singleLayout = layout();
        await tester.tap(_unitToggle);
        await tester.pumpAndSettle();
        expect(tester.element(screen), same(mediaElement));
        expect(seriesPoster, findsOneWidget);
        expect(posters, findsOneWidget);
        expect(layout(), singleLayout);
        expect(find.byTooltip('切换到单本').hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('hiding library sections preserves books and module setup', (
    tester,
  ) async {
    const albumId = SeriesId('album');
    const comicId = SeriesId('comic');
    final store = _store();
    final preferences = AppPreferencesStore();
    final catalog = _catalog()
      ..add(_visualBook('comic', '合成漫画', PublicationType.volume))
      ..add(_visualBook('album', '合成画集', PublicationType.artbook))
      ..saveShelf(
        Shelf(id: const ShelfId('retained'), title: '保留的书架'),
        initialSeries: albumId,
      )
      ..setWantToRead(albumId, true)
      ..setWantToRead(comicId, true)
      ..setWantToRead(_seriesId, true);
    addTearDown(store.dispose);
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light(),
        home: LibraryScreen(
          catalog: catalog,
          appPreferences: preferences,
          lightNovelStore: store,
          openDocument: (_) async => throw StateError('Browsing only'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapLibrarySidebar(tester, '画集');
    await tester.pumpAndSettle();
    expect(find.text('合成画集'), findsOneWidget);
    preferences.setShowArtbookSection(false);
    await tester.pumpAndSettle();
    expect(librarySidebarItem('画集'), findsNothing);
    expect(librarySidebarItem('轻小说'), findsOneWidget);
    final home = tester.widget<LibraryHome>(find.byType(LibraryHome));
    expect(home.series.map((s) => s.series.id).toSet(), {comicId, _seriesId});

    await tapLibraryDestination(tester, '媒体库');
    await tester.pumpAndSettle();
    expect(find.text('合成画集'), findsNothing);
    expect(find.text('合成轻小说'), findsOneWidget);
    await tapLibrarySidebar(tester, '保留的书架');
    await tester.pumpAndSettle();
    expect(find.text('合成画集'), findsOneWidget);

    await tapLibrarySidebar(tester, '设置');
    await tester.pumpAndSettle();
    expect(find.text('书库分区显示'), findsOneWidget);
    final album = find.byKey(const ValueKey('setting-showArtbookSection'));
    final novel = find.byKey(const ValueKey('setting-showLightNovelSection'));
    expect(tester.widget<Switch>(album).value, isFalse);
    expect(tester.widget<Switch>(novel).value, isTrue);
    await tester.tap(album);
    await tester.pumpAndSettle();
    await tester.tap(novel);
    await tester.pumpAndSettle();
    expect(librarySidebarItem('画集'), findsOneWidget);
    expect(librarySidebarItem('轻小说'), findsNothing);
    expect(store.enabled, isTrue);
    expect(store.installed, isTrue);
    expect(store.isLightNovelSeries(_seriesId), isTrue);

    await tapLibrarySidebar(tester, '欲读清单');
    await tester.pumpAndSettle();
    expect(find.text('合成画集'), findsOneWidget);
    expect(find.text('合成轻小说'), findsNothing);
    expect(catalog.wantToReadSeriesIds, {albumId, comicId, _seriesId});
    expect(catalog.entries, hasLength(4));

    store.disable();
    await tester.pumpAndSettle();
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    expect(find.text('合成轻小说'), findsNothing);

    await tapLibrarySidebar(tester, '设置');
    await tester.pumpAndSettle();
    await tester.tap(novel);
    await tester.pumpAndSettle();
    await tapLibrarySidebar(tester, '轻小说');
    await tester.pumpAndSettle();
    expect(find.text('启用轻小说模块'), findsOneWidget);
    expect(store.enabled, isFalse);
    store.enable();
    await tester.pumpAndSettle();
    expect(find.text('合成轻小说'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'comic and novel detail keep their own volumes in a mixed series',
    (tester) async {
      final store = _store();
      final catalog = _catalog();
      final series = catalog.entries.first.series;
      const comicId = DocumentId('comic-edition');
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('comic-volume'),
            seriesId: series.id,
            title: '漫画第 1 卷',
          ),
          document: Document(
            id: comicId,
            format: DocumentFormat.cbz,
            pageCount: 1,
          ),
        ),
      );
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: LibraryScreen(
            catalog: catalog,
            lightNovelStore: store,
            openDocument: (_) async =>
                throw StateError('Browsing must not open books'),
          ),
        ),
      );
      for (final (section, documentIds) in [
        ('漫画', [comicId]),
        ('轻小说', [_documentId, const DocumentId('novel-ja')]),
      ]) {
        await tapLibrarySidebar(tester, section);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('media-poster-${series.id.value}')),
        );
        await tester.pumpAndSettle();
        final title = tester.widget<SeriesDetailHeader>(
          find.byType(SeriesDetailHeader),
        );
        expect(
          title.summary.documents.map((entry) => entry.document.id),
          unorderedEquals(documentIds),
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tester.tap(_unitToggle);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(_documentId)));
      await tester.pumpAndSettle();
      final novel = tester.widget<SeriesDetailHeader>(
        find.byType(SeriesDetailHeader),
      );
      expect(
        novel.summary.documents.map((entry) => entry.document.id),
        unorderedEquals([_documentId, const DocumentId('novel-ja')]),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('novel search clears both the visible text and active filter', (
    tester,
  ) async {
    final store = _store();
    addTearDown(store.dispose);
    await _mount(tester, store);
    final field = find.byType(TextField);
    String input() =>
        tester.widget<EditableText>(find.byType(EditableText)).controller.text;
    await tester.enterText(field, 'no match');
    await tester.pumpAndSettle();
    expect(find.text('合成轻小说'), findsNothing);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(input(), isEmpty);
    expect(find.byTooltip('清除搜索'), findsNothing);
    expect(find.text('合成轻小说'), findsOneWidget);
    await tester.enterText(field, '合成');
    await tester.pumpAndSettle();
    await tester.tap(find.text('合成轻小说'));
    await tester.pumpAndSettle();
    expect(input(), isEmpty);
    await tester.enterText(field, '版本');
    await tester.tap(find.text('文字笔记'));
    await tester.pumpAndSettle();
    expect(input(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('series opens volumes and keeps translated editions separate', (
    tester,
  ) async {
    final store = _store();
    addTearDown(store.dispose);
    LibraryEntry? opened;
    await _mount(tester, store, onRead: (entry) => opened = entry);
    await tester.tap(find.text('合成轻小说'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 卷'), findsOneWidget);
    expect(find.textContaining('正式译本'), findsOneWidget);
    expect(find.textContaining('原文版'), findsOneWidget);
    await tester.tap(find.text('阅读').first);
    expect(opened?.document.id, _documentId);
    await tester.tap(find.byTooltip('版本信息').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '修订信息'), '第二次校订');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.editionFor(_documentId)?.revision, '第二次校订');
    expect(store.editionFor(const DocumentId('novel-ja'))?.revision, '初版');
    expect(find.textContaining('第二次校订'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('notes can be edited and read but changed revisions never jump', (
    tester,
  ) async {
    final store = _store();
    addTearDown(store.dispose);
    final current = store.addNote(
      seriesId: _seriesId,
      publicationId: _publicationId,
      anchor: _anchor,
      kind: LightNovelNoteKind.note,
      body: '人物线索',
      tags: const ['人物'],
    );
    store.addNote(
      seriesId: _seriesId,
      publicationId: _publicationId,
      anchor: _anchor.copyWith(fingerprint: 'epub-text-v1:old'),
      kind: LightNovelNoteKind.excerpt,
    );
    LightNovelTextNote? opened;
    await _mount(tester, store, onReadNote: (_, note) => opened = note);
    await tester.tap(find.text('文字笔记'));
    await tester.pumpAndSettle();
    final readButtons = tester
        .widgetList<TextButton>(find.widgetWithText(TextButton, '回到原文'))
        .toList();
    expect(readButtons.where((button) => button.onPressed != null).length, 1);
    expect(readButtons.where((button) => button.onPressed == null).length, 1);
    await tester.tap(find.widgetWithText(TextButton, '回到原文').last);
    expect(opened?.id, current.id);
    await tester.tap(find.byTooltip('编辑文字笔记').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('novel-note-body')),
      '修改后的感想',
    );
    await tester.enterText(
      find.byKey(const ValueKey('novel-note-tags')),
      '人物，伏笔',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.noteFor(current.id)?.body, '修改后的感想');
    expect(store.noteFor(current.id)?.tags, ['人物', '伏笔']);
    expect(store.noteFor(current.id)?.anchor.quote, _anchor.quote);
    expect(store.noteFor(current.id)?.anchor.cfi, _anchor.cfi);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('removing the module keeps data and a later enable restores it', (
    tester,
  ) async {
    final store = _store();
    addTearDown(store.dispose);
    store.addNote(
      seriesId: _seriesId,
      publicationId: _publicationId,
      anchor: _anchor,
      kind: LightNovelNoteKind.excerpt,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showLightNovelModulePanel(context, store),
              child: const Text('模块'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('模块'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除模块入口，保留资料'));
    await tester.pumpAndSettle();
    expect(store.enabled, isFalse);
    expect(store.installed, isFalse);
    expect(store.notes(), hasLength(1));
    expect(store.editions(), hasLength(2));
    await tester.tap(find.text('启用轻小说模块'));
    await tester.pumpAndSettle();
    expect(store.enabled, isTrue);
    expect(store.isLightNovelSeries(_seriesId), isTrue);
    expect(store.notes(), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('module works with large text in a narrow reader window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = _store();
    addTearDown(store.dispose);
    final catalog = _catalog()
      ..updateProgress(
        DocumentProgress(
          documentId: _documentId,
          pageIndex: 1,
          updatedAt: DateTime.utc(2026),
        ),
      );
    await _mount(tester, store, catalog: catalog);
    await tester.tap(find.text('合成轻小说'));
    await tester.pumpAndSettle();
    tester.platformDispatcher.textScaleFactorTestValue = 2.5;
    await tester.pumpAndSettle();
    expect(find.text('卷册与版本'), findsOneWidget);
    final resume = find.text('继续阅读');
    await tester.ensureVisible(resume);
    await tester.pumpAndSettle();
    expect(resume.hitTestable(), findsOneWidget);
    final edition = find.byTooltip('版本信息').first;
    await tester.ensureVisible(edition);
    await tester.pumpAndSettle();
    expect(edition.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('文字笔记'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _mount(
  WidgetTester tester,
  LightNovelStore store, {
  LibraryCatalog? catalog,
  ValueChanged<LibraryEntry>? onRead,
  void Function(LibraryEntry, LightNovelTextNote)? onReadNote,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LightNovelLibraryPage(
          catalog: catalog ?? _catalog(),
          store: store,
          onRead: onRead ?? (_) {},
          onReadNote: onReadNote ?? (_, _) {},
          onImport: () {},
          onManageModule: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

MemoryLibraryCatalog _catalog() {
  final series = Series(id: _seriesId, title: '合成轻小说', author: '测试作者');
  const publication = Publication(
    id: _publicationId,
    seriesId: _seriesId,
    title: '第 1 卷',
    number: 1,
  );
  return MemoryLibraryCatalog([
    for (final language in ['zh', 'ja'])
      LibraryEntry(
        series: series,
        publication: publication,
        document: Document(
          id: DocumentId('novel-$language'),
          format: DocumentFormat.epub,
          fingerprint: 'epub-text-v1:$language',
          originalFilename: '合成轻小说 01-$language.epub',
          pageCount: 3,
        ),
      ),
  ]);
}

LibraryEntry _visualBook(
  String id,
  String title,
  PublicationType type, {
  Series? series,
}) {
  final bookSeries = series ?? Series(id: SeriesId(id), title: title);
  return LibraryEntry(
    series: bookSeries,
    publication: Publication(
      id: PublicationId(id),
      seriesId: bookSeries.id,
      title: title,
      type: type,
    ),
    document: Document(
      id: DocumentId(id),
      format: DocumentFormat.cbz,
      pageCount: 1,
    ),
  );
}

LightNovelStore _store() => LightNovelStore()
  ..install()
  ..classifySeries(_seriesId)
  ..saveEdition(
    const LightNovelEdition(
      seriesId: _seriesId,
      publicationId: _publicationId,
      documentId: _documentId,
      language: 'zh-Hans',
      kind: LightNovelEditionKind.officialTranslation,
      translator: '测试译者',
      revision: '初版',
    ),
  )
  ..saveEdition(
    const LightNovelEdition(
      seriesId: _seriesId,
      publicationId: _publicationId,
      documentId: DocumentId('novel-ja'),
      language: 'ja',
      kind: LightNovelEditionKind.original,
      revision: '初版',
    ),
  );
