import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show Endian;

import 'package:archive/archive.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/reader/epub_reader_screen.dart';
import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/widget_io.dart';

const _first = EpubReaderLocation(
  cfi: 'epubcfi(/6/2[first]!/4/2/1:12)',
  href: 'OPS/first.xhtml',
  spineIndex: 0,
  page: 2,
  pageCount: 10,
);
const _second = EpubReaderLocation(
  cfi: 'epubcfi(/6/4[second]!/4/2/1:48)',
  href: 'OPS/second.xhtml',
  spineIndex: 1,
  page: 4,
  pageCount: 12,
);

Map<String, Object?> _webKitLocation(EpubReaderLocation location) => {
  ...location.toJson(),
  'spineIndex': location.spineIndex.toDouble(),
  'page': location.page.toDouble(),
  'pageCount': location.pageCount.toDouble(),
};

void main() {
  testWidgets(
    'closing waits for the location request and retains a newer native event',
    (tester) async {
      final document = _TextDocument();
      final store = EpubReaderStateStore();
      final messenger = tester.binding.defaultBinaryMessenger;
      final reply = Completer<Map<String, Object?>>();
      var requested = false, closed = false;
      MethodChannel? channel;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          final id = (call.arguments as Map)['id'];
          final native = channel = MethodChannel('comicnotes/epub-view/$id');
          messenger.setMockMethodCallHandler(native, (request) async {
            if (request.method == 'command' &&
                (request.arguments as Map)['name'] == 'location') {
              requested = true;
              return reply.future;
            }
            return null;
          });
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        if (channel case final native?) {
          messenger.setMockMethodCallHandler(native, null);
        }
      });
      late NativeEpubView surface;
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReaderScreen(
            document: document,
            title: '关闭时保存',
            stateStore: store,
            onReturnHome: () => closed = true,
            surfaceBuilder: (view) => surface = view,
          ),
        ),
      );
      await tester.pump();
      surface.onReady!();
      surface.onLocation!(_webKitLocation(_first));
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      expect(requested, isTrue);
      expect(closed, isFalse);
      surface.onLocation!(_webKitLocation(_second));
      reply.complete(_webKitLocation(_first));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(
        store.locationFor(document.id.value, document.fingerprint),
        _second,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('text selection creates an anchored excerpt and editable note', (
    tester,
  ) async {
    final document = _TextDocument();
    final novels = LightNovelStore()..install();
    addTearDown(novels.dispose);
    late NativeEpubView surface;
    await _mount(
      tester,
      document,
      lightNovels: novels,
      capture: (view) => surface = view,
    );
    surface.onReady!();
    surface.onLocation!(_first.toJson());
    surface.onSelection!({
      'cfi': 'epubcfi(/6/2[first]!/4/2,/1:0,/1:8)',
      'href': 'OPS/first.xhtml',
      'spineIndex': 0,
      'text': '合成文字的摘录。',
      'prefix': '前文',
      'suffix': '后文',
    });
    await tester.pump();
    await tester.tap(find.text('保存摘录'));
    await tester.pumpAndSettle();
    final excerpt = novels.notes().single;
    expect(excerpt.anchor.documentId, document.id);
    expect(excerpt.anchor.fingerprint, document.fingerprint);
    expect(excerpt.anchor.quote, '合成文字的摘录。');
    expect(excerpt.anchor.prefix, '前文');
    expect(excerpt.anchor.chapterTitle, '第一章');
    expect(excerpt.kind, LightNovelNoteKind.excerpt);
    expect(excerpt.anchor.cfi, 'epubcfi(/6/2[first]!/4/2,/1:0,/1:8)');
    surface.onSelection!({
      'cfi': 'epubcfi(/6/2[first]!/4/2,/1:10,/1:18)',
      'href': 'OPS/first.xhtml',
      'spineIndex': 0,
      'text': '另一段用于记录想法的原文。',
    });
    await tester.pump();
    await tester.tap(find.text('写笔记'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('novel-note-body')),
      '这里埋下了伏笔',
    );
    await tester.enterText(
      find.byKey(const ValueKey('novel-note-tags')),
      '伏笔，人物',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(novels.notes(), hasLength(2));
    expect(novels.notes().first.body, '这里埋下了伏笔');
    expect(novels.notes().first.tags, ['伏笔', '人物']);
    expect(novels.notes().first.kind, LightNovelNoteKind.note);
    await tester.tap(find.byTooltip('文字笔记'));
    await tester.pumpAndSettle();
    expect(find.text('这里埋下了伏笔'), findsOneWidget);
    expect(document.imageReads, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('disabled module does not offer note capture or erase excerpts', (
    tester,
  ) async {
    final document = _TextDocument();
    final novels = LightNovelStore();
    addTearDown(novels.dispose);
    late NativeEpubView surface;
    await _mount(
      tester,
      document,
      lightNovels: novels,
      capture: (view) => surface = view,
    );
    surface.onReady!();
    surface.onSelection!({
      'cfi': 'epubcfi(/6/2!/4/2,/1:0,/1:4)',
      'href': 'OPS/first.xhtml',
      'text': '合成正文',
    });
    await tester.pump();
    expect(find.byTooltip('文字笔记'), findsNothing);
    expect(find.text('保存摘录'), findsNothing);
    expect(novels.notes(), isEmpty);
    novels.install();
    await tester.pump();
    expect(find.byTooltip('文字笔记'), findsOneWidget);
    surface.onSelection!({
      'cfi': 'epubcfi(/6/2!/4/2,/1:0,/1:4)',
      'href': 'OPS/first.xhtml',
      'text': '合成正文',
    });
    await tester.pump();
    await tester.tap(find.text('保存摘录'));
    await tester.pumpAndSettle();
    novels.disable();
    await tester.pump();
    expect(find.byTooltip('文字笔记'), findsNothing);
    expect(novels.notes(), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'a text note opens its CFI in lookup mode without overwriting resume',
    (tester) async {
      final document = _TextDocument();
      final preferences = ReaderPreferencesStore()
        ..epub.saveLocation(document.id.value, document.fingerprint, _second);
      addTearDown(preferences.dispose);
      final catalog = _catalog(document);
      final anchor = LightNovelTextAnchor(
        documentId: document.id,
        fingerprint: document.fingerprint,
        href: 'OPS/first.xhtml',
        cfi: 'epubcfi(/6/2[first]!/4/2,/1:0,/1:8)',
        quote: '原文',
      );
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        openDocument: (_) async => document,
        preferences: preferences,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => launcher.open(
                  context,
                  document.id,
                  targetTextAnchor: anchor,
                ),
                child: const Text('定位笔记'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('定位笔记'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final surface = tester.widget<NativeEpubView>(
        find.byType(NativeEpubView),
      );
      expect(surface.initialLocation?['cfi'], anchor.cfi);
      expect(find.text('正在查阅，未更新阅读进度'), findsOneWidget);
      surface.onReady!();
      surface.onLocation!(_first.toJson());
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        preferences.epub.locationFor(document.id.value, document.fingerprint),
        _second,
      );
      expect(catalog.browseDocument(document.id)?.progress, isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(document.closes, 1);
    },
  );

  testWidgets(
    'a changed file revision rejects a note target and releases its lease',
    (tester) async {
      final document = _TextDocument();
      final catalog = _catalog(document);
      final anchor = LightNovelTextAnchor(
        documentId: document.id,
        fingerprint: 'epub-text-v1:old',
        href: 'OPS/first.xhtml',
        cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
        quote: '旧版本',
      );
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        openDocument: (_) async => document,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => launcher.open(
                  context,
                  document.id,
                  targetTextAnchor: anchor,
                ),
                child: const Text('定位旧笔记'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('定位旧笔记'));
      await tester.pumpAndSettle();
      expect(find.byType(EpubReaderScreen), findsNothing);
      expect(find.textContaining('原文件版本已变化'), findsOneWidget);
      expect(catalog.browseDocument(document.id)?.progress, isNull);
      expect(document.closes, 1);
      expect(document.imageReads, isEmpty);
    },
  );

  testWidgets(
    'resumes semantic position and saves only after a visible frame',
    (tester) async {
      final document = _TextDocument();
      final store = EpubReaderStateStore()
        ..saveLocation(document.id.value, document.fingerprint, _first)
        ..saveSettings(const EpubReaderSettings(fontSize: 26, theme: 'dark'));
      final progress = <EpubReaderLocation>[];
      var ready = 0;
      late NativeEpubView surface;
      await _mount(
        tester,
        document,
        stateStore: store,
        capture: (view) => surface = view,
        onProgress: progress.add,
        onReady: () => ready++,
      );
      expect(surface.initialLocation?['cfi'], _first.cfi);
      expect(surface.settings['fontSize'], 26);
      expect(surface.settings['theme'], 'dark');
      expect(document.imageReads, isEmpty);

      surface.onLocation!(_second.toJson());
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        store.locationFor(document.id.value, document.fingerprint),
        _first,
      );
      expect(progress, isEmpty);
      surface.onReady!();
      surface.onReady!();
      surface.onLocation!(_webKitLocation(_second));
      await tester.pump(const Duration(milliseconds: 300));
      expect(progress, isEmpty);
      await tester.pump(const Duration(milliseconds: 60));
      expect(progress, [_second]);
      expect(ready, 1);
      expect(
        store.locationFor(document.id.value, document.fingerprint),
        _second,
      );
      expect(find.text('2/2 · 4/12'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'章节 2 / 2 · 本章 4 / 12')),
        findsOneWidget,
      );
      expect(find.byType(ComicReaderScreen), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(document.closes, 1);
    },
  );

  testWidgets(
    'lookup preserves progress until the reader explicitly continues',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final document = _TextDocument();
      final store = EpubReaderStateStore()
        ..saveLocation(document.id.value, document.fingerprint, _first);
      final progress = <EpubReaderLocation>[];
      var continued = 0;
      late NativeEpubView surface;
      await _mount(
        tester,
        document,
        stateStore: store,
        lookupOnly: true,
        capture: (view) => surface = view,
        onProgress: progress.add,
        onContinueReading: () => continued++,
      );
      surface.onReady!();
      surface.onLocation!(_second.toJson());
      await tester.pump(const Duration(milliseconds: 400));
      expect(progress, isEmpty);
      expect(
        store.locationFor(document.id.value, document.fingerprint),
        _first,
      );
      expect(find.text('正在查阅，未更新阅读进度'), findsOneWidget);
      final continueReading = find.widgetWithText(TextButton, '继续阅读');
      expect(continueReading.hitTestable(), findsOneWidget);
      expect(tester.getSize(continueReading).height, greaterThanOrEqualTo(44));
      expect(tester.takeException(), isNull);
      await tester.tap(continueReading);
      await tester.pump();
      expect(continued, 1);
      expect(progress, [_second]);
      expect(
        store.locationFor(document.id.value, document.fingerprint),
        _second,
      );
      expect(find.text('正在查阅，未更新阅读进度'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('closing lookup never overwrites the saved semantic position', (
    tester,
  ) async {
    final document = _TextDocument();
    final store = EpubReaderStateStore()
      ..saveLocation(document.id.value, document.fingerprint, _first);
    final progress = <EpubReaderLocation>[];
    late NativeEpubView surface;
    await _mount(
      tester,
      document,
      stateStore: store,
      lookupOnly: true,
      capture: (view) => surface = view,
      onProgress: progress.add,
    );
    surface.onReady!();
    surface.onLocation!(_second.toJson());
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(progress, isEmpty);
    expect(store.locationFor(document.id.value, document.fingerprint), _first);
    expect(document.closes, 1);
  });

  testWidgets(
    'chapter deep link overrides resume without erasing the bookmark',
    (tester) async {
      final document = _TextDocument();
      final store = EpubReaderStateStore()
        ..saveLocation(document.id.value, document.fingerprint, _first);
      late NativeEpubView surface;
      await _mount(
        tester,
        document,
        stateStore: store,
        initialSpineIndex: 1,
        resumeSavedLocation: false,
        capture: (view) => surface = view,
      );
      expect(surface.initialLocation?['cfi'], isNull);
      expect(surface.initialLocation?['href'], 'OPS/second.xhtml');
      expect(surface.initialLocation?['spineIndex'], 1);
      expect(
        store.locationFor(document.id.value, document.fingerprint),
        _first,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'typography settings persist and keep the semantic resume target',
    (tester) async {
      final document = _TextDocument();
      final store = EpubReaderStateStore()
        ..saveLocation(document.id.value, document.fingerprint, _first);
      late NativeEpubView surface;
      await _mount(
        tester,
        document,
        stateStore: store,
        capture: (view) => surface = view,
      );
      surface.onReady!();
      await tester.pump();
      await tester.tap(find.byTooltip('文字与排版'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('滚动'));
      await tester.pump(const Duration(milliseconds: 80));
      expect(surface.settings['flow'], 'paginated');
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.settings.flow, 'scrolled');
      expect(surface.settings['flow'], 'scrolled');
      final fontSlider = find.byType(Slider).first;
      final start = tester.getCenter(fontSlider);
      await tester.dragFrom(start, const Offset(48, 0));
      await tester.pump(const Duration(milliseconds: 180));
      expect(store.settings.fontSize, isNot(20));
      expect(surface.initialLocation?['cfi'], _first.cfi);
      expect(surface.settings['fontSize'], store.settings.fontSize);
      final color = find.byTooltip('深色');
      await tester.scrollUntilVisible(color, 100);
      await tester.pumpAndSettle();
      await tester.tap(color);
      await tester.pump(const Duration(milliseconds: 180));
      expect(store.settings.theme, 'dark');
      expect(surface.settings['theme'], 'dark');
      expect(
        store.locationFor(document.id.value, document.fingerprint),
        _first,
      );
      expect(document.imageReads, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final reopened = _TextDocument();
      await _mount(
        tester,
        reopened,
        stateStore: store,
        capture: (view) => surface = view,
      );
      expect(surface.settings['flow'], 'scrolled');
      expect(surface.settings['fontSize'], store.settings.fontSize);
      expect(surface.initialLocation?['cfi'], _first.cfi);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'text bookmarks persist WebKit positions and can be renamed and removed',
    (tester) async {
      final document = _TextDocument();
      final directory = Directory.systemTemp.createTempSync('epub-bookmarks-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/reader-preferences.json');
      final preferences = ReaderPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      final store = preferences.epub;
      late NativeEpubView surface;
      await _mount(
        tester,
        document,
        stateStore: store,
        capture: (view) => surface = view,
      );
      surface.onReady!();
      surface.onLocation!(_webKitLocation(_second));
      await tester.pump();
      expect(find.text('2/2 · 4/12'), findsOneWidget);
      await tester.tap(find.byTooltip('书签'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加当前位置'));
      await tester.pumpAndSettle();
      expect(
        store
            .bookmarksFor(document.id.value, document.fingerprint)
            .single
            .location,
        _second,
      );
      await finishWidgetIO(tester, preferences.flush());
      final reopened = ReaderPreferencesStore(file: file);
      addTearDown(reopened.dispose);
      expect(
        reopened.epub.locationFor(document.id.value, document.fingerprint),
        _second,
      );
      expect(
        reopened.epub
            .bookmarksFor(document.id.value, document.fingerprint)
            .single
            .location
            .displayTarget,
        _second.cfi,
      );
      await tester.tap(find.byTooltip('书签操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '值得再读的一段');
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(
        store
            .bookmarksFor(document.id.value, document.fingerprint)
            .single
            .title,
        '值得再读的一段',
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('书签操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除书签'));
      await tester.pumpAndSettle();
      expect(
        store.bookmarksFor(document.id.value, document.fingerprint),
        isEmpty,
      );
      await finishWidgetIO(tester, preferences.flush());
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'phone panels use the reading area and preserve the EPUB view and position',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      final document = _TextDocument();
      final store = EpubReaderStateStore();
      late NativeEpubView surface;
      await _mount(
        tester,
        document,
        stateStore: store,
        capture: (view) => surface = view,
      );
      surface.onReady!();
      surface.onLocation!(_webKitLocation(_second));
      await tester.pumpAndSettle();
      final nativeController = surface.controller;
      const viewKey = ValueKey('epub-test-surface');
      final viewport = tester.getRect(find.byKey(viewKey));
      expect(find.byType(CNGlassCapsule), findsNWidgets(3));
      for (final label in ['目录', '文字与排版']) {
        final button = find.byTooltip(label).hitTestable();
        expect(button, findsOneWidget);
        expect(tester.getSize(button), const Size.square(44));
      }

      await tester.tap(find.byTooltip('更多阅读操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书签'));
      await tester.pumpAndSettle();
      expect(find.byKey(viewKey).hitTestable(), findsNothing);
      expect(find.byKey(viewKey, skipOffstage: false), findsOneWidget);
      expect(find.byTooltip('下一页').hitTestable(), findsNothing);
      await tester.tap(find.text('添加当前位置'));
      await tester.pumpAndSettle();
      expect(
        store
            .bookmarksFor(document.id.value, document.fingerprint)
            .single
            .location,
        _second,
      );

      final panelContext = tester.element(find.text('添加当前位置'));
      await tester.tap(
        find.byTooltip(
          MaterialLocalizations.of(panelContext).backButtonTooltip,
        ),
      );
      await tester.pumpAndSettle();
      expect(surface.controller, same(nativeController));
      expect(tester.getRect(find.byKey(viewKey)), viewport);
      expect(find.text('2/2 · 4/12'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Android EPUB keeps its mounted view across window widths and panel back',
    (tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final document = _TextDocument();
      late NativeEpubView surface;
      await _mount(
        tester,
        document,
        theme: CNTheme.light(androidTablet: true),
        capture: (view) => surface = view,
      );
      surface.onReady!();
      surface.onLocation!(_second.toJson());
      await tester.pumpAndSettle();
      const viewKey = ValueKey('epub-test-surface');
      final mountedView = tester.element(find.byKey(viewKey));
      expect(find.byType(ReaderPhoneToolbar), findsNothing);
      expect(find.byTooltip('书签').hitTestable(), findsOneWidget);

      tester.view.physicalSize = const Size(400, 780);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPhoneToolbar), findsOneWidget);
      expect(tester.element(find.byKey(viewKey)), same(mountedView));
      expect(find.text('2/2 · 4/12'), findsOneWidget);
      await tester.tap(find.byTooltip('更多阅读操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书签'));
      await tester.pumpAndSettle();
      expect(find.text('添加当前位置').hitTestable(), findsOneWidget);
      final next = find.byTooltip('下一页').hitTestable();
      expect(next, findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final viewport = find.byKey(viewKey);
      expect(next, findsOneWidget);
      expect(tester.element(viewport), same(mountedView));
      expect(find.text('2/2 · 4/12'), findsOneWidget);

      tester.view.physicalSize = const Size(960, 540);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPhoneToolbar), findsNothing);
      expect(tester.element(viewport), same(mountedView));
      expect(find.text('2/2 · 4/12'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('disposal drains a pending resource before closing the source', (
    tester,
  ) async {
    final resource = Completer<EpubResource>();
    final document = _TextDocument(resource: resource);
    late NativeEpubView surface;
    await _mount(tester, document, capture: (view) => surface = view);
    final pending = surface.readResource('OPS/first.xhtml');
    final rejected = expectLater(pending, throwsStateError);
    expect(document.resourceReads, ['OPS/first.xhtml']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(document.closes, 0);
    resource.complete(
      EpubResource(
        bytes: Uint8List.fromList(utf8.encode('<p>章节</p>')),
        mediaType: 'application/xhtml+xml',
      ),
    );
    await rejected;
    await tester.pump();
    expect(document.closes, 1);
    expect(document.imageReads, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final waitsForBudget in [true, false]) {
    testWidgets(
      waitsForBudget
          ? 'reader exit cancels a text EPUB resource queued behind a CBZ'
          : 'reader exit keeps the text EPUB source open during active I/O',
      (tester) async {
        final source = _GatedZipSource(_textEpub());
        final text = await EpubDocument.openSource(
          source,
          id: const DocumentId('leased-text-epub'),
        );
        expect(text, isA<EpubTextDocument>());
        var releases = 0;
        final document = LeasedDocument(
          SessionDocument(text, SourceSession()),
          () => releases++,
        );
        final holderSource = waitsForBudget
            ? _GatedZipSource(_budgetHoldingCbz(), failPausedRead: true)
            : null;
        final holder = holderSource == null
            ? null
            : await CbzDocument.openSource(
                holderSource,
                id: const DocumentId('zip-budget-holder'),
              );
        if (holderSource != null) {
          holderSource.pauseNext = true;
          holder!.readPage(0).ignore();
        } else {
          source.pauseNext = true;
        }

        const codec = StandardMethodCodec();
        final messenger = tester.binding.defaultBinaryMessenger;
        MethodChannel? native;
        String? session;
        var nativeDisposals = 0;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
          call,
        ) async {
          if (call.method == 'create') {
            final args = call.arguments as Map;
            final params =
                const StandardMessageCodec().decodeMessage(
                      ByteData.sublistView(args['params'] as Uint8List),
                    )
                    as Map;
            session = params['session'] as String;
            final channel = native = MethodChannel(
              'comicnotes/epub-view/${args['id']}',
            );
            messenger.setMockMethodCallHandler(channel, (request) async {
              if (request.method == 'dispose') nativeDisposals++;
              return null;
            });
          }
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(
            SystemChannels.platform_views,
            null,
          );
          if (native case final channel?) {
            messenger.setMockMethodCallHandler(channel, null);
          }
        });
        try {
          await tester.pump();
          if (holderSource != null) expect(holderSource.started, isTrue);
          await tester.pumpWidget(
            MaterialApp(
              home: EpubReaderScreen(document: document, title: '测试小说'),
            ),
          );
          await tester.pump();
          final readsBefore = source.reads;
          final reply = messenger.handlePlatformMessage(
            native!.name,
            codec.encodeMethodCall(
              MethodCall('readResource', {
                'url': 'manjian-epub://$session/book/OPS/second.xhtml',
              }),
            ),
            null,
          );
          final rejected = expectLater(
            reply.then((message) => codec.decodeEnvelope(message!)),
            throwsA(
              isA<PlatformException>().having(
                (error) => error.code,
                'code',
                'epub_resource_unavailable',
              ),
            ),
          );
          await tester.pump();
          expect(source.started, !waitsForBudget);
          expect(source.reads, readsBefore + (waitsForBudget ? 0 : 1));

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          expect(nativeDisposals, 1);
          if (holderSource != null) {
            expect(holderSource.resume.isCompleted, isFalse);
            expect(source.reads, readsBefore);
          } else {
            expect(source.closes, 0);
            expect(releases, 0);
            source.resume.complete();
            await tester.pump();
          }
          expect(source.closes, 1);
          expect(releases, 1);
          await rejected;
        } finally {
          if (!source.resume.isCompleted) source.resume.complete();
          holderSource?.resume.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await Future.wait([
            document.close(),
            if (holder != null) holder.close(),
          ]);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets('a failed EPUB stop signal still releases the document', (
    tester,
  ) async {
    final document = _FailingEpubStopDocument();
    await _mount(tester, document, capture: (_) {});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(document.closes, 1);
    expect(tester.takeException(), same(document.failure));
  });

  testWidgets(
    'narrow reader keeps its mounted surface while panels change',
    (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final document = _TextDocument();
      late NativeEpubView surface;
      var mounts = 0;
      var disposals = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 420,
            child: EpubReaderScreen(
              document: document,
              title: '测试小说',
              surfaceBuilder: (view) {
                surface = view;
                return _MountedSurface(
                  onMount: () => mounts++,
                  onDispose: () => disposals++,
                );
              },
            ),
          ),
        ),
      );
      surface.onReady!();
      await tester.pump();
      final windows = defaultTargetPlatform == TargetPlatform.windows;
      final compactToolbar = find.byType(CNCompactWindowToolbar);
      expect(compactToolbar, windows ? findsOneWidget : findsNothing);
      if (windows) {
        final appBar = find.descendant(
          of: compactToolbar,
          matching: find.byType(AppBar),
        );
        expect(tester.widget<AppBar>(appBar).leadingWidth, 30);
      }
      await tester.tap(find.byTooltip('目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('文字与排版'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭文字与排版'));
      await tester.pumpAndSettle();
      expect(mounts, 1);
      expect(disposals, 0);
      expect(document.resourceReads, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(disposals, 1);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('temporary text EPUB can turn pages without saving a resume', (
    tester,
  ) async {
    final source = _GatedZipSource(_textEpub());
    final catalog = MemoryLibraryCatalog();
    final preferences = ReaderPreferencesStore()..rememberLastRead('saved');
    addTearDown(preferences.dispose);
    final launcher = ReaderLauncher(
      catalog: catalog,
      annotationStore: MemoryAnnotationStore(),
      openDocument: (_) async => throw StateError('Unexpected library read'),
      preferences: preferences,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => launcher.openTemporaryLocal(
                context,
                '/external/临时小说.epub',
                openSource: () async => source,
              ),
              child: const Text('打开文字 EPUB'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开文字 EPUB'));
    final screen = find.byType(EpubReaderScreen);
    for (var frame = 0; frame < 120 && screen.evaluate().isEmpty; frame++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    final reader = tester.widget<EpubReaderScreen>(screen);
    final surface = tester.widget<NativeEpubView>(find.byType(NativeEpubView));
    expect(reader.lookupOnly, isFalse);
    expect(reader.stateStore, isNull);
    expect(reader.onContinueReading, isNull);
    expect(reader.lightNovels, isNull);
    surface.onReady!();
    surface.onLocation!(_second.toJson());
    await tester.pumpAndSettle();
    expect(
      preferences.epub.locationFor(
        reader.document.id.value,
        reader.document.fingerprint,
      ),
      isNull,
    );
    expect(preferences.lastReadDocumentId, 'saved');
    expect(catalog.entries, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(source.closes, 1);
  });

  testWidgets(
    'a newer synced EPUB chapter wins over a stale CFI even on immediate close',
    (tester) async {
      final document = _TextDocument();
      final preferences = ReaderPreferencesStore()
        ..epub.saveLocation(document.id.value, document.fingerprint, _first);
      addTearDown(preferences.dispose);
      final synced = DocumentProgress(
        documentId: document.id,
        pageId: document.pageAt(1).id,
        pageIndex: 1,
        updatedAt: preferences.epub.syncVersions.single.updatedAt.add(
          const Duration(microseconds: 1),
        ),
      );
      final catalog = _catalog(document)..updateProgress(synced);
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        openDocument: (_) async => document,
        preferences: preferences,
      );
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final route = launcher.open(
        tester.element(find.byType(Scaffold)),
        document.id,
      );
      await tester.pumpAndSettle();
      final surface = tester.widget<NativeEpubView>(
        find.byType(NativeEpubView),
      );
      expect(surface.initialLocation, {'href': _second.href, 'spineIndex': 1});
      surface.onReady!();
      // No native location event arrived before closing.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await route;
      expect(catalog.browseDocument(document.id)?.progress, same(synced));
      expect(
        preferences.epub.locationFor(document.id.value, document.fingerprint),
        _first,
      );
      expect(document.closes, 1);
    },
  );

  testWidgets('launcher routes remote text EPUB without decoding image pages', (
    tester,
  ) async {
    final document = _TextDocument();
    final catalog = _catalog(document);
    final preferences = ReaderPreferencesStore()
      ..epub.saveLocation(document.id.value, document.fingerprint, _first);
    addTearDown(preferences.dispose);
    var releases = 0;
    final leased = LeasedDocument(
      document,
      () => releases++,
      replicaKind: DocumentReplicaKind.remote,
    );
    final launcher = ReaderLauncher(
      catalog: catalog,
      annotationStore: MemoryAnnotationStore(),
      openDocument: (_) async => leased,
      preferences: preferences,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => launcher.open(context, document.id),
              child: const Text('打开文本'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开文本'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(EpubReaderScreen), findsOneWidget);
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(document.imageReads, isEmpty);
    final surface = tester.widget<NativeEpubView>(find.byType(NativeEpubView));
    expect(surface.initialLocation?['cfi'], _first.cfi);
    surface.onReady!();
    surface.onLocation!(_second.toJson());
    await tester.pump(const Duration(milliseconds: 400));
    expect(catalog.browseDocument(document.id)?.progress?.pageIndex, 1);
    expect(catalog.browseDocument(document.id)?.progress?.completed, isFalse);
    expect(catalog.browseDocument(document.id)?.hasResumePosition, isTrue);
    expect(catalog.browseDocument(document.id)?.progressFraction, 0.5);
    expect(preferences.lastReadDocumentId, document.id.value);
    surface.onLocation!({..._second.toJson(), 'atEnd': true, 'page': 12});
    await tester.pump(const Duration(milliseconds: 400));
    expect(catalog.browseDocument(document.id)?.progress?.completed, isTrue);
    expect(catalog.browseDocument(document.id)?.progressFraction, 1);
    expect(catalog.browseDocument(document.id)?.hasResumePosition, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pump();
    expect(document.closes, 1);
    expect(releases, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing with a failed progress write still releases the source', (
    tester,
  ) async {
    final document = _TextDocument();
    final progress = <EpubReaderLocation>[];
    final store = EpubReaderStateStore(
      onPersist: (_) =>
          throw const FileSystemException('read-only preferences'),
    );
    late NativeEpubView surface;
    await _mount(
      tester,
      document,
      stateStore: store,
      capture: (view) => surface = view,
      onProgress: progress.add,
    );
    surface.onReady!();
    surface.onLocation!(_second.toJson());
    // Dispose before the debounce: there is no live Scaffold to show a warning.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(document.closes, 1);
    expect(progress, [_second]);
  });

  for (final chapters in [1, 7]) {
    test(
      '${chapters == 1 ? 'single chapter' : 'last chapter'} EPUB resumes until the text reaches its end',
      () {
        final series = Series(id: const SeriesId('s'), title: '文字书');
        LibraryEntry entry({required bool completed}) => LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('p'),
            seriesId: series.id,
            title: '正文',
          ),
          document: Document(
            id: const DocumentId('text'),
            title: '文字书',
            format: DocumentFormat.epub,
            fingerprint: 'epub-text-v1:book',
            pageCount: chapters,
          ),
          progress: DocumentProgress(
            documentId: const DocumentId('text'),
            pageIndex: chapters - 1,
            updatedAt: DateTime.utc(2026, 11, 18),
            completed: completed,
          ),
        );

        final reading = entry(completed: false);
        expect(reading.isReading, isTrue);
        expect(reading.isRead, isFalse);
        expect(reading.hasResumePosition, isTrue);
        expect(reading.progressFraction, lessThan(1));

        final finished = entry(completed: true);
        expect(finished.isRead, isTrue);
        expect(finished.hasResumePosition, isFalse);
        expect(finished.progressFraction, 1);
      },
    );
  }

  test(
    'local text EPUB import validates XHTML without rendering it as an image',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'epub-local-import-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final original = File('${directory.path}/novel.epub');
      final sourceBytes = _textEpub();
      await original.writeAsBytes(sourceBytes);
      final imported = await LocalDocumentFactory.importCopy(
        original.path,
        '${directory.path}/managed',
        const DocumentId('imported-text'),
      );
      final document = imported.document;
      try {
        expect(document.epubPublication, isNotNull);
        expect(document.epubPublication!.title, '文字与插图');
        expect(document.pageCount, 2);
        expect(document.fingerprint, startsWith('epub-text-v1:'));
        final chapter = await document.readEpubResource('OPS/first.xhtml');
        expect(utf8.decode(chapter.bytes), contains('第一段正文'));
        expect(File(imported.replicaLocation).existsSync(), isTrue);
        expect(await original.readAsBytes(), sourceBytes);
      } finally {
        await document.close();
      }
    },
  );
}

Future<void> _mount(
  WidgetTester tester,
  _TextDocument document, {
  required ValueChanged<NativeEpubView> capture,
  ThemeData? theme,
  EpubReaderStateStore? stateStore,
  LightNovelStore? lightNovels,
  int initialSpineIndex = 0,
  bool resumeSavedLocation = true,
  bool lookupOnly = false,
  ValueChanged<EpubReaderLocation>? onProgress,
  VoidCallback? onReady,
  VoidCallback? onContinueReading,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: EpubReaderScreen(
        document: document,
        title: '测试小说',
        stateStore: stateStore,
        lightNovels: lightNovels,
        seriesId: const SeriesId('novel-series'),
        publicationId: const PublicationId('novel-publication'),
        initialSpineIndex: initialSpineIndex,
        resumeSavedLocation: resumeSavedLocation,
        lookupOnly: lookupOnly,
        onProgress: onProgress,
        onReady: onReady,
        onContinueReading: onContinueReading,
        surfaceBuilder: (view) {
          capture(view);
          return const SizedBox.expand(key: ValueKey('epub-test-surface'));
        },
      ),
    ),
  );
}

MemoryLibraryCatalog _catalog(_TextDocument document) {
  final series = Series(id: const SeriesId('novel-series'), title: '测试小说系列');
  return MemoryLibraryCatalog([
    LibraryEntry(
      series: series,
      publication: Publication(
        id: const PublicationId('novel-publication'),
        seriesId: series.id,
        title: '第一卷',
      ),
      document: Document(
        id: document.id,
        title: '测试小说',
        format: DocumentFormat.epub,
        fingerprint: document.fingerprint,
        pageCount: document.pageCount,
      ),
    ),
  ]);
}

class _TextDocument extends ComicDocument implements EpubResourceDocument {
  _TextDocument({this.resource});

  final Completer<EpubResource>? resource;
  final imageReads = <int>[];
  final resourceReads = <String>[];
  int closes = 0;

  @override
  DocumentId get id => const DocumentId('novel');

  @override
  String get fingerprint => 'epub-text-v1:test';

  @override
  final EpubPublication epubPublication = EpubPublication(
    packagePath: 'OPS/package.opf',
    title: '测试小说',
    rightToLeft: false,
    spine: const [
      EpubSpineItem(
        index: 0,
        path: 'OPS/first.xhtml',
        mediaType: 'application/xhtml+xml',
        title: '第一章',
      ),
      EpubSpineItem(
        index: 1,
        path: 'OPS/second.xhtml',
        mediaType: 'application/xhtml+xml',
        title: '第二章',
      ),
    ],
    navigation: const [
      EpubNavigationItem(title: '第一章', href: 'OPS/first.xhtml', spineIndex: 0),
      EpubNavigationItem(title: '第二章', href: 'OPS/second.xhtml', spineIndex: 1),
    ],
  );

  @override
  late final List<ComicPage> pages = [
    for (final item in epubPublication.spine)
      ComicPage(
        id: PageId('${id.value}/${item.index}'),
        index: item.index,
        name: item.title,
        size: 40,
        chapterResource: item.path,
        locator: SourcePageLocator(
          entryName: item.path,
          entryOccurrence: 0,
          archiveOrder: item.index,
          uncompressedSize: 40,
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
        fingerprint: fingerprint,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    imageReads.add(index);
    throw StateError('Text chapters must not enter the image reader');
  }

  @override
  Future<EpubResource> readEpubResource(String path) async {
    if (closes > 0) throw StateError('Read after close');
    resourceReads.add(path);
    if (resource != null) return resource!.future;
    return EpubResource(
      bytes: Uint8List.fromList(utf8.encode('<p>正文</p>')),
      mediaType: 'application/xhtml+xml',
    );
  }

  @override
  void close() => closes++;
}

class _FailingEpubStopDocument extends _TextDocument
    implements ComicReadShutdown {
  final failure = StateError('synthetic EPUB stop failure');

  @override
  void stopPendingReads() => throw failure;
}

class _GatedZipSource implements RandomAccessDataSource {
  _GatedZipSource(this.bytes, {this.failPausedRead = false});

  final Uint8List bytes;
  final bool failPausedRead;
  final resume = Completer<void>();
  bool pauseNext = false;
  bool started = false;
  int reads = 0;
  int closes = 0;

  @override
  String get identifier => 'epub-exit-fixture';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    reads++;
    if (pauseNext) {
      pauseNext = false;
      started = true;
      await resume.future;
      if (failPausedRead) throw const ComicDocumentException('Fixture stopped');
    }
    if (closes != 0) throw StateError('Source closed during a read');
    return Uint8List.sublistView(
      bytes,
      offset,
      math.min(bytes.length, offset + maxLength),
    );
  }

  @override
  Future<void> close() async {
    closes++;
  }
}

Uint8List _budgetHoldingCbz() {
  final encoded = ZipEncoder().encodeBytes(
    Archive()..addFile(ArchiveFile.bytes('page.jpg', Uint8List(4096))),
  );
  final bytes = ByteData.sublistView(encoded);
  final directory = bytes.getUint32(encoded.length - 6, Endian.little);
  expect(bytes.getUint16(directory + 10, Endian.little), 8);
  // Reserve the entire shared ZIP budget without allocating a large payload.
  bytes.setUint32(directory + 24, 64 * 1024 * 1024, Endian.little);
  return encoded;
}

class _MountedSurface extends StatefulWidget {
  const _MountedSurface({required this.onMount, required this.onDispose});
  final VoidCallback onMount, onDispose;

  @override
  State<_MountedSurface> createState() => _MountedSurfaceState();
}

class _MountedSurfaceState extends State<_MountedSurface> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Uint8List _textEpub() {
  final archive = Archive();
  final entries = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml': '''<?xml version="1.0" encoding="utf-8"?>
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
<rootfile full-path="OPS/package.opf" media-type="application/oebps-package+xml"/>
</rootfiles></container>''',
    'OPS/package.opf': '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="uid">test-text-book</dc:identifier><dc:title>文字与插图</dc:title>
<dc:language>zh</dc:language><meta property="rendition:layout">reflowable</meta>
</metadata><manifest>
<item id="first" href="first.xhtml" media-type="application/xhtml+xml"/>
<item id="second" href="second.xhtml" media-type="application/xhtml+xml"/>
</manifest><spine><itemref idref="first"/><itemref idref="second"/></spine></package>''',
    'OPS/first.xhtml': '''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head>
<body><h1>第一章</h1><p>第一段正文，不应交给图片解码器。</p></body></html>''',
    'OPS/second.xhtml': '''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第二章</title></head>
<body><h1>第二章</h1><p>第二段正文。</p></body></html>''',
  };
  for (final entry in entries.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return ZipEncoder().encodeBytes(archive);
}
