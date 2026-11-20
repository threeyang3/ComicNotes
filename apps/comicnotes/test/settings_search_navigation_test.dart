import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes/features/search/global_search_page.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'remote_fixture.dart';

void main() {
  testWidgets('home scrolls beneath its fixed title and search button', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const seriesId = SeriesId('scroll-series');
    const bookId = DocumentId('scroll-book');
    final catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: Series(id: seriesId, title: '长途列车'),
        publication: const Publication(
          id: PublicationId('scroll-volume'),
          seriesId: seriesId,
          title: '第 1 卷',
        ),
        document: Document(
          id: bookId,
          format: DocumentFormat.cbz,
          pageCount: 40,
        ),
        progress: DocumentProgress(
          documentId: bookId,
          pageIndex: 4,
          updatedAt: DateTime.utc(2026),
        ),
      ),
    ]);
    final prefs = AppPreferencesStore()..setSidebarCollapsed(true);
    addTearDown(prefs.dispose);
    await tester.pumpWidget(
      ComicNotesApp(catalog: catalog, appPreferences: prefs),
    );
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('library-search-button'));
    final home = find.byKey(const ValueKey('library-home-scroll'));
    final title = find.byKey(const ValueKey('library-window-title'));
    final searchBounds = tester.getRect(search);
    final titleY = tester.getTopLeft(title).dy;
    await tester.dragFrom(
      tester.getTopLeft(home) + const Offset(8, 400),
      const Offset(0, -260),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title).dy, titleY);
    expect(tester.getRect(search), searchBounds);
    expect(search.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  const capture = bool.fromEnvironment('UI_CAPTURE');
  setUpAll(() async {
    if (!capture) return;
    final chinese = FontLoader('.AppleSystemUIFont')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File('/System/Library/Fonts/STHeiti Medium.ttc').readAsBytesSync(),
          ),
        ),
      );
    await chinese.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(
          rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
        ))
        .load();
  });
  testWidgets(
    'home search keeps the same field and opens the exact orphan note without reading a source',
    (tester) async {
      tester.view.physicalSize = const Size(1320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var opens = 0;
      final orphan = Annotation(
        id: 'orphan',
        documentId: 'removed',
        pageId: 'original-page',
        kind: AnnotationKind.pageNote,
        title: '雨夜与月亮',
        body: '原作失联后继续整理',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final store = MemoryAnnotationStore([orphan]);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          annotationStore: store,
          openDocument: (_) async {
            opens++;
            throw StateError('Source must not be read');
          },
        ),
      );
      await tester.pumpAndSettle();
      final labels = tester
          .widgetList<CNSidebarItem>(find.byType(CNSidebarItem))
          .map((w) => w.label)
          .toList();
      expect(labels.first, '主页');
      expect(labels, isNot(contains('搜索')));
      final field = find.byKey(const ValueKey('global-search-field'));
      final search = find.byKey(const ValueKey('library-search-button'));
      final import = find.byKey(const ValueKey('library-import-menu'));
      expect(find.byType(GlobalSearchPage), findsNothing);
      expect(field, findsNothing);
      final searchBounds = tester.getRect(search);
      final sidebar = find.byKey(const ValueKey('sidebar-collapse'));
      final sidebarBounds = tester.getRect(sidebar);
      final importBounds = tester.getRect(import);
      expect(sidebarBounds.width, lessThan(30));
      expect(importBounds.left, sidebarBounds.right);
      final title = find.byKey(const ValueKey('library-window-title'));
      expect(tester.getRect(title).left, greaterThan(importBounds.right));
      expect(searchBounds.right, greaterThan(tester.getRect(title).right));
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.byType(GlobalSearchPage), findsOneWidget);
      expect(tester.getRect(field).right, closeTo(searchBounds.right, 3));
      expect(tester.getRect(field).width, greaterThan(searchBounds.width));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('library-window-toolbar')),
          matching: field,
        ),
        findsOneWidget,
      );
      final position = tester.getTopLeft(field);
      final element = tester.element(field);
      await tester.enterText(field, '月亮');
      await tester.pumpAndSettle();
      expect(find.byType(GlobalSearchPage), findsOneWidget);
      expect(tester.getTopLeft(field), position);
      expect(tester.element(field), same(element));
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(find.text('1 则笔记'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('search-note-orphan')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NoteComposer>(find.byType(NoteComposer)).note.id,
        orphan.id,
      );
      expect(opens, 0);
      await tester.tap(find.byTooltip('关闭详情'));
      await tester.pumpAndSettle();
      await _searchShortcut(tester);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('global-search-field')),
            )
            .controller!
            .text,
        '月亮',
      );
      expect(find.byKey(const ValueKey('search-note-orphan')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(GlobalSearchPage), findsNothing);
      expect(field, findsNothing);
      expect(search, findsOneWidget);
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search opens a page bookmark directly at the saved reader page',
    (tester) async {
      tester.view.physicalSize = const Size(1320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const id = DocumentId('bookmark-comic');
      const seriesId = SeriesId('bookmark-series');
      // Parse the same real CBZ bytes without mixing file-handle I/O into this
      // fake-clock navigation test. File drain/close has its own tests.
      final archive = RemoteFixture(remoteArchive(count: 3));
      final original = await CbzDocument.openSource(
        await archive.openRandomAccess(candidate.locator),
        id: id,
      );
      try {
        final savedPage = original.pageAt(2);
        final catalog = MemoryLibraryCatalog([
          LibraryEntry(
            series: Series(id: seriesId, title: '查阅原作'),
            publication: const Publication(
              id: PublicationId('bookmark-volume'),
              seriesId: seriesId,
              title: '第 1 卷',
            ),
            document: Document(
              id: id,
              format: DocumentFormat.cbz,
              pageCount: 3,
            ),
          ),
        ]);
        final note = Annotation(
          id: 'search-bookmark',
          documentId: id,
          pageId: savedPage.id,
          pageIndex: savedPage.index,
          kind: AnnotationKind.bookmark,
          body: '',
          title: '仅用于定位的书签',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        );
        await tester.pumpWidget(
          ComicNotesApp(
            catalog: catalog,
            annotationStore: MemoryAnnotationStore([note]),
            openDocument: (_) async => original,
          ),
        );
        await tester.pumpAndSettle();
        await _searchShortcut(tester);
        await tester.enterText(
          find.byKey(const ValueKey('global-search-field')),
          '仅用于定位',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('search-note-search-bookmark')),
        );
        final reader = find.byType(ComicReaderScreen);
        for (var i = 0; i < 100 && reader.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(
          reader,
          findsOneWidget,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data)
              .whereType<String>()
              .join('\n'),
        );
        expect(tester.widget<ComicReaderScreen>(reader).initialPage, 2);
        expect(find.byType(NoteComposer), findsNothing);
        expect(catalog.browseDocument(id)!.progress, isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await original.close();
      }
      expect(archive.closes, 1);
    },
  );

  testWidgets(
    'global shortcuts reach search and settings while protecting an unsaved note',
    (tester) async {
      tester.view.physicalSize = const Size(1320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final note = Annotation(
        id: 'note',
        documentId: 'removed',
        pageId: 'p',
        kind: AnnotationKind.pageNote,
        title: '草稿',
        body: '已保存',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final store = MemoryAnnotationStore([note]);
      await tester.pumpWidget(
        ComicNotesApp(catalog: MemoryLibraryCatalog(), annotationStore: store),
      );
      await tester.pumpAndSettle();
      // Focus an ordinary sidebar action before invoking the global shortcuts.
      await _section(tester, '全部');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      await _searchShortcut(tester);
      await tester.enterText(
        find.byKey(const ValueKey('global-search-field')),
        '草稿',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('search-note-note')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('note-body')),
        '尚未保存的文字',
      );
      await _section(tester, '设置');
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '取消').last);
      await tester.pumpAndSettle();
      expect(find.byType(NoteComposer), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-body')))
            .controller!
            .text,
        '尚未保存的文字',
      );
      expect(store.forDocument('removed').single.body, '已保存');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'macOS settings opens the native window and keeps the current note draft',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        tester.view.physicalSize = const Size(1320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const channel = MethodChannel('comicnotes/settings');
        final calls = <MethodCall>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'show' ? true : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final note = Annotation(
          id: 'native-draft',
          documentId: 'gone',
          pageId: 'p',
          kind: AnnotationKind.pageNote,
          body: '保存的感想',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        );
        final store = MemoryAnnotationStore([note]);
        await tester.pumpWidget(
          ComicNotesApp(
            catalog: MemoryLibraryCatalog(),
            annotationStore: store,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('library-search-button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('global-search-field')),
          '保存的感想',
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('search-note-native-draft')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('note-body')),
          '保留当前未保存的草稿',
        );
        await _section(tester, '设置');
        expect(find.byType(SettingsPage), findsNothing);
        expect(find.text('放弃未保存的修改？'), findsNothing);
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('note-body')))
              .controller!
              .text,
          '保留当前未保存的草稿',
        );
        expect(store.forDocument('gone').single.body, '保存的感想');
        expect(calls.where((call) => call.method == 'show'), hasLength(1));
        final arguments = calls.single.arguments as Map;
        expect(arguments['appearance'], 'system');
        expect(arguments['reader'], containsPair('fit', 'page'));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  if (capture) {
    for (final variant in ['light', 'dark', 'compact']) {
      testWidgets('capture search and settings $variant', (tester) async {
        tester.view.physicalSize = variant == 'compact'
            ? const Size(760, 900)
            : const Size(1320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final preferences = AppPreferencesStore()
          ..setTheme(variant == 'dark' ? ThemeMode.dark : ThemeMode.light);
        addTearDown(preferences.dispose);
        final series = Series(
          id: const SeriesId('rain'),
          title: '雨中的城市',
          author: '林间',
        );
        final note = Annotation(
          id: 'rain-note',
          documentId: 'rain-book',
          pageId: 'page',
          kind: AnnotationKind.pageNote,
          title: '雨夜中的告别',
          body: '这一页的留白让告别显得很安静。',
          tags: ['构图', '情绪'],
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        );
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: ComicNotesApp(
              appPreferences: preferences,
              annotationStore: MemoryAnnotationStore([note]),
              catalog: MemoryLibraryCatalog([
                LibraryEntry(
                  series: series,
                  publication: Publication(
                    id: const PublicationId('volume'),
                    seriesId: series.id,
                    title: '第一卷',
                  ),
                  document: Document(
                    id: const DocumentId('rain-book'),
                    title: '雨中的城市 第一卷',
                    format: DocumentFormat.cbz,
                    pageCount: 72,
                  ),
                ),
              ]),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _searchShortcut(tester);
        await tester.enterText(
          find.byKey(const ValueKey('global-search-field')),
          '雨',
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _capture(tester, boundary, '/tmp/manjian-search-$variant.png');
        await _section(tester, '设置');
        expect(tester.takeException(), isNull);
        await _capture(tester, boundary, '/tmp/manjian-settings-$variant.png');
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String path) =>
    tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(path).writeAsBytes(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });

Future<void> _section(WidgetTester tester, String name) async {
  await tester.tap(
    find.byWidgetPredicate((w) => w is CNSidebarItem && w.label == name),
  );
  await tester.pumpAndSettle();
}

Future<void> _searchShortcut(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}
