import 'package:comicnotes_reader/src/reader_page_curl.dart';
import 'dart:async';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:image/image.dart' as img;
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/reader_navigator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'reader_fixture_images.dart';

void main() {
  setUp(() async {
    final images = [_TestDocument._png, _TestDocument._portraitPng];
    await prepareReaderFixtureImages(
      images,
      const Size(800, 600),
      pixelRatio: 3,
      split: true,
      continuous: true,
      fitModes: true,
    );
    await prepareReaderFixtureImages(
      images,
      const Size(1280, 900),
      split: true,
      continuous: true,
      fitModes: true,
    );
  });

  testWidgets(
    'Windows comic toolbar shows temporary reading without a caption inset',
    (tester) async {
      await _setViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            title: '本地漫画',
            subtitle: '临时阅读',
          ),
        ),
      );
      await _decodeVisibleImages(tester);
      await tester.pumpAndSettle();
      final toolbar = find.byType(CNCompactWindowToolbar);
      final appBar = find.descendant(
        of: toolbar,
        matching: find.byType(AppBar),
      );
      expect(tester.widget<AppBar>(appBar).leadingWidth, 30);
      expect(find.text('本地漫画'), findsOneWidget);
      expect(find.text('临时阅读'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      'reader canvas keeps one passive glass backdrop on $platform',
      (tester) async {
        await _setViewport(tester);
        final enabled = ValueNotifier(true);
        final windowGlass = ValueNotifier(false);
        final allowed = CNNativeGlass.systemAllowsGlass;
        final originalAvailable = CNNativeGlass.available;
        final originalAllowed = allowed.value;
        final messenger = tester.binding.defaultBinaryMessenger;
        const window = MethodChannel('comicnotes/reader-window');
        final backdropRequests = <Map<Object?, Object?>>[];
        messenger.setMockMethodCallHandler(window, (call) async {
          expect(call.method, 'setReaderBackdrop');
          backdropRequests.add(call.arguments as Map<Object?, Object?>);
          return null;
        });
        messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          (_) async => null,
        );
        CNNativeGlass.available = true;
        allowed.value = true;
        addTearDown(() {
          enabled.dispose();
          windowGlass.dispose();
          allowed.value = originalAllowed;
          CNNativeGlass.available = originalAvailable;
          messenger.setMockMethodCallHandler(window, null);
          messenger.setMockMethodCallHandler(
            SystemChannels.platform_views,
            null,
          );
        });

        final document = _TestDocument(4, portrait: true);
        final changes = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            builder: (_, child) => ValueListenableBuilder(
              valueListenable: windowGlass,
              child: child,
              builder: (_, value, child) =>
                  CNWindowGlassScope(enabled: value, child: child!),
            ),
            home: ValueListenableBuilder(
              valueListenable: enabled,
              builder: (_, value, child) =>
                  CNLiquidGlassScope(enabled: value, child: child!),
              child: ComicReaderScreen(
                document: document,
                preferences: const ReaderPreferences(direction: 'leftToRight'),
                onPageChanged: changes.add,
              ),
            ),
          ),
        );
        await _decodeVisibleImages(tester);
        await tester.pumpAndSettle();

        final canvas = find.byKey(const ValueKey('reader-canvas-glass'));
        final backdrop = _readerCanvasMaterial();
        final reader = find.byType(PageView);
        final bounds = tester.getRect(reader);
        expect(backdrop, findsOneWidget);
        expect(tester.getRect(backdrop), bounds);
        final element = tester.element(backdrop);
        await tester.tapAt(
          Offset(bounds.left + bounds.width * .76, bounds.center.dy),
          kind: platform == TargetPlatform.macOS
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(changes.last, 1);
        expect(tester.element(backdrop), same(element));

        allowed.value = false;
        await tester.pumpAndSettle();
        expect(backdrop, findsNothing);
        expect(tester.getRect(reader), bounds);
        final canvasWidget = tester.widget(canvas);
        expect(switch (canvasWidget) {
          ColoredBox(:final color) => color,
          CNLiquidGlass(:final fallbackDecoration) => fallbackDecoration?.color,
          _ => null,
        }, const Color(0xffe9e9e7));
        await tester.tapAt(
          Offset(bounds.left + bounds.width * .94, bounds.center.dy),
          kind: platform == TargetPlatform.macOS
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(changes.last, 2);

        enabled.value = false;
        allowed.value = true;
        await tester.pumpAndSettle();
        expect(backdrop, findsNothing);
        enabled.value = true;
        await tester.pumpAndSettle();
        expect(backdrop, findsOneWidget);
        if (platform == TargetPlatform.macOS) {
          expect(tester.widget<ColoredBox>(canvas).color.a, .40);
          windowGlass.value = true;
          await tester.pumpAndSettle();
          expect(tester.widget<ColoredBox>(canvas).color.a, .40);
          enabled.value = false;
          await tester.pumpAndSettle();
          expect(tester.widget<ColoredBox>(canvas).color.a, .40);
          expect(backdropRequests, hasLength(3));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        if (platform == TargetPlatform.macOS) {
          expect(backdropRequests.map((request) => request['active']), [
            true,
            false,
            true,
            false,
          ]);
          expect(
            backdropRequests.map((request) => request['owner']).toSet(),
            hasLength(1),
          );
        } else {
          expect(backdropRequests, isEmpty);
        }
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final (kind, label) in [
    (SourceErrorKind.rangeUnsupported, '此文件暂时无法在线读取。可从书库尝试下载整本后阅读。'),
    (SourceErrorKind.originalUnavailable, '当前来源限制访问此文件的原件。'),
    (SourceErrorKind.integrity, '文件内容已改变或校验失败，原阅读记录仍保留。'),
  ]) {
    testWidgets('reports $kind when a later page fails', (tester) async {
      final document = _TestDocument(
        20,
        pageFailure: SourceException(
          kind: kind,
          message: 'upstream details',
          retryable: false,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: document)),
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();

      expect(find.text(label), findsWidgets);
      expect(find.textContaining('upstream details'), findsNothing);
    });
  }

  testWidgets('switch preparation pauses only speculative page reads', (
    tester,
  ) async {
    final document = _PendingReadAheadDocument();
    late StateSetter update;
    String? loading;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return ComicReaderScreen(
              document: document,
              volumeLoadingLabel: loading,
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(document.readPages, [0, 1]);
    update(() => loading = '正在打开下一卷');
    await tester.pump();
    document.ready.complete();
    await tester.pump();
    expect(document.readPages, [0, 1]);

    update(() => loading = null);
    await tester.pump();
    expect(document.readPages, [0, 1, 2, 3, 4, 5, 6]);
  });

  testWidgets('reports decoded frames for opening and a distant page jump', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _DelayedDocument();
    final observed = <(int?, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onPageFrameReady: (sample) =>
              observed.add((sample.fromPage, sample.page)),
        ),
      ),
    );
    await tester.pump();
    await _decodeVisibleImages(tester);
    expect(observed, [(null, 0)]);
    expect(document.readPages, contains(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(document.readPages, contains(19));
    expect(observed, [(null, 0)]);

    document.complete();
    await tester.pump();
    await _decodeVisibleImages(tester);
    await tester.pumpAndSettle();
    expect(observed, [(null, 0), (0, 19)]);

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(observed, [(null, 0), (0, 19), (19, 0)]);
  });

  for (final byButton in [false, true]) {
    testWidgets('leaving the reader stops read-ahead before its exit animation '
        '(back button: $byButton)', (tester) async {
      final document = _PendingReadAheadDocument();
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const Scaffold()),
      );
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => ComicReaderScreen(document: document),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(document.readPages, [0, 1]);

      if (byButton) {
        await tester.pageBack();
      } else {
        navigator.currentState!.pop();
      }
      document.ready.complete();
      await tester.pump();
      expect(
        document.closeCount,
        0,
        reason: 'The exit animation still owns the reader.',
      );
      expect(document.readPages, [0, 1]);
      await tester.pumpAndSettle();
      expect(document.closeCount, 1);
      expect(document.readPages, [0, 1]);
    });
  }

  for (final asynchronous in [false, true]) {
    testWidgets('source close failure does not interrupt leaving and reopening '
        '(asynchronous: $asynchronous)', (tester) async {
      final document = _FailingCloseDocument(asynchronous: asynchronous);
      final reported = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.library == 'comicnotes_reader' &&
            details.context?.toDescription() ==
                'while closing a comic reader document') {
          reported.add(details);
        } else {
          previousErrorHandler?.call(details);
        }
      };
      addTearDown(() => FlutterError.onError = previousErrorHandler);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Library')),
        ),
      );
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => ComicReaderScreen(document: document),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final readerState = tester.state(find.byType(ComicReaderScreen));

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(document.closeCount, 1);
      expect(readerState.mounted, isFalse);
      expect(find.text('Library'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(reported, hasLength(1));
      expect(reported.single.exception, isA<StateError>());
      expect(reported.single.stack, isNotNull);

      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => ComicReaderScreen(document: _TestDocument(2)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  Annotation draft(
    int page,
    PageId pageId,
    NormalizedRect? region,
    AnnotationKind kind, {
    NormalizedPoint? point,
  }) {
    final now = DateTime.utc(2026, 11, 2);
    return Annotation(
      id: 'capture-$page-${kind.name}',
      documentId: 'memory-document',
      pageId: pageId,
      pageIndex: page,
      kind: kind,
      body: '',
      region: region,
      point: point,
      createdAt: now,
      updatedAt: now,
    );
  }

  testWidgets(
    'volume preparation keeps the draft and disables repeat actions',
    (tester) async {
      await _setViewport(tester);
      final document = _TestDocument(2);
      final editor = TextEditingController();
      addTearDown(editor.dispose);
      var requests = 0;
      var cancellations = 0;
      var discardPrompts = 0;
      String? loadingLabel;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, refresh) => ComicReaderScreen(
              document: document,
              initialPage: 1,
              createAnnotation: draft,
              annotationEditorBuilder: (_, _, _, _) => TextField(
                key: const ValueKey('volume-test-draft'),
                controller: editor,
              ),
              confirmDiscardAnnotation: () async {
                discardPrompts++;
                return false;
              },
              nextVolumeTitle: '第 4 卷 · 台版',
              nextVolumeWarning: '当前未登记第 3 卷',
              showVolumeEnd: true,
              onNextVolume: () => refresh(() {
                requests++;
                loadingLabel = '正在打开第 4 卷';
              }),
              volumeLoadingLabel: loadingLabel,
              onCancelVolume: () => refresh(() {
                cancellations++;
                loadingLabel = null;
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _captureAction(tester, '整页笔记');
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('volume-test-draft'));
      await tester.enterText(field, '未保存的笔记');
      final editorState = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      final endAction = find.text('继续阅读下一本');
      expect(find.text('下个已入库卷册：第 4 卷 · 台版'), findsOneWidget);
      expect(find.text('当前未登记第 3 卷'), findsOneWidget);
      await tester.tap(endAction);
      await tester.pump();

      expect(find.text('正在打开第 4 卷'), findsOneWidget);
      expect(find.text('取消换卷'), findsOneWidget);
      final capture = find.byWidgetPredicate(
        (widget) => widget is PopupMenuButton && widget.tooltip == '添加笔记',
      );
      expect(tester.widget<PopupMenuButton>(capture).enabled, isFalse);
      for (final action in ['导航', '阅读', '画面', '下一卷']) {
        final button = find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == action,
        );
        expect(tester.widget<IconButton>(button).onPressed, isNull);
      }
      await tester.tap(endAction, warnIfMissed: false);
      await tester.tap(field, warnIfMissed: false);
      await tester.pump();
      expect(requests, 1);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(cancellations, 1);
      expect(find.text('正在打开第 4 卷'), findsNothing);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editorState),
      );
      expect(editor.text, '未保存的笔记');

      await tester.tap(endAction);
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(cancellations, 2);
      expect(discardPrompts, 1);
      expect(find.text('正在打开第 4 卷'), findsNothing);
      expect(editor.text, '未保存的笔记');
    },
  );

  testWidgets('continuous volume footer follows the decoded last image', (
    tester,
  ) async {
    await _setViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TallVolumeDocument(),
          preferences: const ReaderPreferences(layout: 'continuous'),
          showVolumeEnd: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final image = tester.element(find.byType(Image).first);
    await tester.runAsync(
      () => precacheImage((image.widget as Image).image, image),
    );
    await tester.pumpAndSettle();
    final scroller = tester.widget<ListView>(find.byType(ListView)).controller!;
    expect(scroller.position.maxScrollExtent, greaterThan(800));
    final footer = find.text('当前书库没有后续卷册').hitTestable();
    expect(footer, findsNothing);
    scroller.jumpTo(scroller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(footer, findsOneWidget);
    expect(find.text('结束阅读').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'quick capture saves an empty region note; bookmark has no region',
    (tester) async {
      await _setViewport(tester);
      final saved = <Annotation>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            createAnnotation: draft,
            onSaveAnnotation: (note) async => saved.add(note),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _captureAction(tester, '收藏画面');
      await tester.pump();
      final region = NormalizedRect(.2, .3, .7, .8);
      tester
          .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
          .onRegionCreated!(region);
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
      expect(saved.single.kind, AnnotationKind.region);
      expect(saved.single.body, isEmpty);
      expect(saved.single.pageId, const PageId('page-1'));
      expect(saved.single.region!.toJson(), region.toJson());
      expect(find.text('已收藏画面'), findsOneWidget);
      await _captureAction(tester, '页面书签');
      await tester.pumpAndSettle();
      expect(saved, hasLength(2));
      expect(saved.last.kind, AnnotationKind.bookmark);
      expect(saved.last.region, isNull);
      expect(saved.last.pageId, const PageId('page-1'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'whole page note opens an anchored draft without selection even after quick capture was armed',
    (tester) async {
      await _setViewport(tester);
      final saved = <Annotation>[];
      Annotation? editing;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            createAnnotation: draft,
            onSaveAnnotation: (note) async => saved.add(note),
            annotationEditorBuilder: (context, note, cancel, complete) {
              editing = note;
              return Column(
                children: [
                  Text('whole-page:${note.pageId.value}'),
                  TextButton(
                    onPressed: () {
                      saved.add(note);
                      complete(note);
                    },
                    child: const Text('保存整页'),
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _captureAction(tester, '收藏画面');
      await tester.pump();
      await _captureAction(tester, '整页笔记');
      await tester.pumpAndSettle();
      expect(editing!.kind, AnnotationKind.pageNote);
      expect(editing!.region, isNull);
      expect(editing!.pageIndex, 0);
      expect(editing!.pageId, const PageId('page-1'));
      expect(saved, isEmpty);
      final origin = editing;
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 4'), findsOneWidget);
      expect(editing, same(origin));
      await tester.tap(find.text('保存整页'));
      await tester.pumpAndSettle();
      expect(saved.single.pageId, const PageId('page-1'));
      expect(saved.single.pageIndex, 0);
      expect(find.text('whole-page:page-1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('N selects a region and P drafts a note for the current page', (
    tester,
  ) async {
    await _setViewport(tester);
    final drafts = <Annotation>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(4),
          initialPage: 1,
          createAnnotation: (page, pageId, region, kind) {
            final note = draft(page, pageId, region, kind);
            drafts.add(note);
            return note;
          },
          annotationEditorBuilder: (_, _, _, _) => const Text('笔记草稿'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pump();
    final selectionHint = find.textContaining('拖动框选画面，在侧栏记录笔记');
    expect(selectionHint, findsOneWidget);
    expect(drafts, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(selectionHint, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pumpAndSettle();
    expect(selectionHint, findsNothing);
    expect(find.text('笔记草稿'), findsOneWidget);
    expect(drafts.single.kind, AnnotationKind.pageNote);
    expect(drafts.single.pageId, const PageId('page-2'));
    expect(drafts.single.region, isNull);
  });

  testWidgets('opening a paged reader accesses only nearby page metadata', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _CountingMetadataDocument(1000);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(document: document, initialPage: 499),
      ),
    );
    await tester.pumpAndSettle();
    await _decodeVisibleImages(tester);
    await tester.pumpAndSettle();

    expect(document.readPages, contains(499));
    expect(find.text('500 / 1000'), findsOneWidget);
    expect(document.pageLookups, greaterThan(0));
    expect(document.pageLookups, lessThan(100));
  });

  testWidgets('continuous region overlays avoid full-book scans on rebuild', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _CountingMetadataDocument(1000);
    final region = NormalizedRect(.1, .2, .4, .5);
    final unrelated = NormalizedRect(.6, .2, .9, .5);
    final now = DateTime.utc(2026);
    final annotations = [
      for (var index = 0; index < 240; index++)
        Annotation(
          id: 'saved-$index',
          // A reopened replica may have a different runtime document ID.
          documentId: 'previous-replica-document',
          pageId: PageId('page-${index + 1}'),
          pageIndex: 999,
          kind: AnnotationKind.region,
          body: '',
          region: region,
          createdAt: now,
          updatedAt: now,
        ),
      Annotation(
        id: 'missing-stable-page',
        documentId: document.id,
        pageId: const PageId('missing-page'),
        pageIndex: 0,
        kind: AnnotationKind.region,
        body: '',
        region: unrelated,
        createdAt: now,
        updatedAt: now,
      ),
      Annotation(
        id: 'page-note-without-region',
        documentId: document.id,
        pageId: document.pageAt(0).id,
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: '',
        createdAt: now,
        updatedAt: now,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(layout: 'continuous'),
          annotations: annotations,
          createAnnotation: draft,
          annotationEditorBuilder: (_, _, cancel, _) =>
              TextButton(onPressed: cancel, child: const Text('Dismiss draft')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _decodeVisibleImages(tester);
    await tester.pumpAndSettle();
    List<NormalizedRect> firstPageRegions() => tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
        .regions;
    expect(firstPageRegions(), [region]);

    document.pageLookups = 0;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    debugPrint('Region overlay rebuild: ${document.pageLookups} page lookups.');
    expect(
      document.pageLookups,
      lessThan(100),
      reason:
          'Rebuilding visible overlays must not scan 1000 pages '
          'for each saved annotation.',
    );
    expect(firstPageRegions(), [region]);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    await _captureAction(tester, '画面笔记');
    final draftRegion = NormalizedRect(.25, .55, .75, .85);
    tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
        .onRegionCreated!(draftRegion);
    await tester.pumpAndSettle();
    expect(firstPageRegions(), [region]);
    expect(
      tester
          .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
          .draftRegions,
      [draftRegion],
    );
    await tester.tap(find.text('Dismiss draft'));
    await tester.pumpAndSettle();
    expect(firstPageRegions(), [region]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'side editor remains anchored while paging; typing does not trigger reader shortcuts; cancel writes nothing',
    (tester) async {
      await _setViewport(tester);
      final saved = <Annotation>[];
      Annotation? editing;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            createAnnotation: draft,
            onSaveAnnotation: (note) async => saved.add(note),
            annotationEditorBuilder: (context, note, cancel, complete) {
              editing = note;
              return Column(
                children: [
                  Text('draft:${note.pageId.value}'),
                  const TextField(key: ValueKey('capture-body')),
                  TextButton(onPressed: cancel, child: const Text('取消采集')),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _captureAction(tester, '画面笔记');
      await tester.pump();
      final region = NormalizedRect(.2, .2, .6, .6);
      tester
          .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
          .onRegionCreated!(region);
      await tester.pumpAndSettle();
      expect(editing!.pageId, const PageId('page-1'));
      expect(saved, isEmpty);
      final origin = editing;
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 4'), findsOneWidget);
      expect(identical(editing, origin), isTrue);
      expect(editing!.region!.toJson(), region.toJson());
      await tester.tap(find.byKey(const ValueKey('capture-body')));
      await tester.enterText(
        find.byKey(const ValueKey('capture-body')),
        'g f 0',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 4'), findsOneWidget);
      expect(find.byType(ReaderNavigator), findsNothing);
      expect(find.byTooltip('阅读'), findsOneWidget);
      await tester.tap(find.text('取消采集'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('capture-body')), findsNothing);
      expect(saved, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed quick capture retains the source region for retry', (
    tester,
  ) async {
    await _setViewport(tester);
    var attempts = 0;
    final saved = <Annotation>[];
    final attempted = <Annotation>[];
    Future<void> save(Annotation note) async {
      attempted.add(note);
      if (++attempts == 1) throw StateError('disk full');
      saved.add(note);
    }

    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(4),
          createAnnotation: draft,
          onSaveAnnotation: save,
          annotationEditorBuilder: (context, note, cancel, complete) => Column(
            children: [
              Text('retry:${note.pageId.value}'),
              TextButton(
                onPressed: () async {
                  await save(note);
                  complete(note);
                },
                child: const Text('重试采集'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _captureAction(tester, '收藏画面');
    await tester.pump();
    final region = NormalizedRect(.1, .2, .6, .7);
    tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
        .onRegionCreated!(region);
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(find.text('retry:page-1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
          .draftRegions
          .single
          .toJson(),
      region.toJson(),
    );
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    await tester.tap(find.text('重试采集'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(saved.single.id, attempted.first.id);
    expect(saved.single.pageId, const PageId('page-1'));
    expect(saved.single.region!.toJson(), region.toJson());
    expect(find.text('retry:page-1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (layout, quarterTurns) in [
    ('horizontal', 0),
    ('continuous', 0),
    ('horizontal', 1),
  ]) {
    testWidgets('point capture follows the tapped page in $layout at '
        '${quarterTurns * 90} degrees', (tester) async {
      await _setViewport(tester);
      final document = _TestDocument(2);
      final saved = <Annotation>[];
      final changed = <int>[];
      final editor = TextEditingController();
      addTearDown(editor.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            preferences: ReaderPreferences(
              layout: layout,
              annotationDisplay: ReaderAnnotationDisplay.hidden,
            ),
            pageRotations: {
              if (quarterTurns != 0)
                document.pageAt(0).id: ReaderPageRotation(
                  quarterTurns: quarterTurns,
                  sourceAspectRatio: 2,
                ),
            },
            createAnnotation: draft,
            createPointAnnotation: (page, pageId, point) => draft(
              page,
              pageId,
              null,
              AnnotationKind.pageNote,
              point: point,
            ),
            onPageChanged: changed.add,
            annotationEditorBuilder: (context, note, cancel, complete) =>
                Column(
                  children: [
                    TextField(controller: editor),
                    TextButton(
                      onPressed: () {
                        final edited = Annotation.fromJson({
                          ...note.toJson(),
                          'body': editor.text,
                        });
                        saved.add(edited);
                        complete(edited);
                      },
                      child: const Text('保存点批注'),
                    ),
                  ],
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      await _captureAction(tester, '点批注');
      final bounds = tester.getRect(find.byType(AnnotationCanvas).first);
      await tester.tapAt(
        bounds.topLeft + Offset(bounds.width * .67, bounds.height * .54),
      );
      await tester.pumpAndSettle();
      expect(find.text('保存点批注'), findsOneWidget);
      expect(saved, isEmpty);
      final canvas = tester.widget<AnnotationCanvas>(
        find.byType(AnnotationCanvas).first,
      );
      expect(canvas.displayMode, ReaderAnnotationDisplay.hidden);
      expect(canvas.draftPoint!.x, closeTo(.67, .005));
      expect(canvas.draftPoint!.y, closeTo(.54, .005));
      await tester.enterText(find.byType(TextField), '这里用了同一构图');
      await tester.tap(find.text('保存点批注'));
      await tester.pumpAndSettle();
      expect(saved.single.pageId, document.pageAt(0).id);
      expect(saved.single.body, '这里用了同一构图');
      expect(
        saved.single.point!.x,
        closeTo(quarterTurns == 0 ? .67 : .54, .005),
      );
      expect(
        saved.single.point!.y,
        closeTo(quarterTurns == 0 ? .54 : .33, .005),
      );
      expect(saved.single.region, isNull);
      expect(saved.single.spread, isNull);
      expect(changed, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final rtl in [false, true]) {
    testWidgets(
      'trackpad turns once, respects direction and ignores pinch ($rtl)',
      (tester) async {
        await _setViewport(tester);
        final pages = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _TestDocument(4),
              onPageChanged: pages.add,
              preferences: ReaderPreferences(
                direction: rtl ? 'rightToLeft' : 'leftToRight',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final position = tester.getCenter(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        var pointer = 10;
        Future<void> gesture(double distance, {double scale = 1}) async {
          pointer++;
          tester.binding.handlePointerEvent(
            PointerPanZoomStartEvent(pointer: pointer, position: position),
          );
          tester.binding.handlePointerEvent(
            PointerPanZoomUpdateEvent(
              pointer: pointer,
              position: position,
              pan: const Offset(2, 0),
              panDelta: const Offset(2, 0),
            ),
          );
          await tester.pump();
          tester.binding.handlePointerEvent(
            PointerPanZoomUpdateEvent(
              pointer: pointer,
              position: position,
              pan: Offset(distance, 0),
              panDelta: Offset(distance, 0),
              scale: scale,
            ),
          );
          await tester.pump();
          tester.binding.handlePointerEvent(
            PointerPanZoomEndEvent(pointer: pointer, position: position),
          );
          await tester.pumpAndSettle();
        }

        await gesture(rtl ? 20 : -20);
        expect(pages, isEmpty);
        await gesture(rtl ? 600 : -600);
        expect(pages, [1]);
        await gesture(rtl ? 200 : -200, scale: 1.5);
        expect(pages, [1]);
        await gesture(rtl ? 200 : -200);
        expect(pages, [1], reason: 'Panning a zoomed page must not turn it');
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final rtl in [false, true]) {
    testWidgets(
      'Mac trackpad uses complete native motion without a second turn ($rtl)',
      (tester) async {
        await _setViewport(tester);
        const channel = MethodChannel('comicnotes/reader-gestures');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.arguments,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        Future<void> send(Map<String, Object> event) async {
          // ignore: deprecated_member_use
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('gesture', event),
            ),
            (_) {},
          );
        }

        final pages = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _TestDocument(6, portrait: true),
              preferences: ReaderPreferences(
                direction: rtl ? 'rightToLeft' : 'leftToRight',
                turnEffect: 'none',
              ),
              onPageChanged: pages.add,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final viewport = tester.getRect(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        final forward = rtl ? 112.0 : -112.0;
        var pointer = 20;
        Future<void> swipe({
          required double engineDistance,
          Offset? start,
          bool cancel = false,
          bool trackpad = true,
        }) async {
          final origin = start ?? viewport.center;
          pointer++;
          tester.binding.handlePointerEvent(
            PointerPanZoomStartEvent(pointer: pointer, position: origin),
          );
          await send({
            'phase': 'began',
            'x': origin.dx,
            'y': origin.dy,
            'trackpad': trackpad,
          });
          tester.binding.handlePointerEvent(
            PointerPanZoomUpdateEvent(
              pointer: pointer,
              position: origin,
              pan: Offset(engineDistance, 0),
              panDelta: Offset(engineDistance, 0),
            ),
          );
          await send({'phase': 'changed', 'dx': forward, 'dy': 0.0});
          await send({'phase': cancel ? 'cancelled' : 'ended'});
          tester.binding.handlePointerEvent(
            PointerPanZoomEndEvent(pointer: pointer, position: origin),
          );
          await tester.pumpAndSettle();
        }

        // A precise mouse can page with no trackpad contact. Flutter only
        // exposes movement from AppKit's changed phase.
        await swipe(engineDistance: forward.sign * 12, trackpad: false);
        expect(pages, [1]);
        await swipe(engineDistance: forward);
        expect(pages, [1, 2]);
        await swipe(engineDistance: forward, cancel: true);
        await swipe(
          engineDistance: forward,
          start: Offset(viewport.right + 5, viewport.center.dy),
        );
        expect(pages, [1, 2]);

        await tester.tap(find.byTooltip('阅读'));
        await tester.pumpAndSettle();
        await swipe(engineDistance: forward);
        expect(pages, [1, 2]);
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        await swipe(engineDistance: forward);
        expect(pages, [1, 2, 3]);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  for (final layout in ReaderLayout.values) {
    testWidgets(
      'Mac trackpad tracks progress and returns home on release ($layout)',
      (tester) async {
        await _setViewport(tester);
        const channel = MethodChannel('comicnotes/reader-gestures');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final listening = <bool>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'setListening') {
            listening.add(call.arguments as bool);
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        Future<void> send(Object event, {bool settle = true}) async {
          // ignore: deprecated_member_use
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('gesture', event),
            ),
            (_) {},
          );
          if (settle) {
            await tester.pumpAndSettle();
          } else {
            await tester.pump();
          }
        }

        var returned = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (readerContext) => ComicReaderScreen(
                        document: _TestDocument(6, portrait: true),
                        preferences: ReaderPreferences(layout: layout.name),
                        onRegionCreated: (_, _, _) async => null,
                        onReturnHome: () {
                          returned++;
                          Navigator.of(readerContext).pop();
                        },
                      ),
                    ),
                  ),
                  child: const Text('主页'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('主页'));
        await tester.pumpAndSettle();
        expect(listening, [true]);
        final center = tester.getCenter(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        final start = {'phase': 'began', 'x': center.dx, 'y': center.dy};
        final horizontal = layout == ReaderLayout.horizontal;
        Map<String, Object> move(double distance, {double cross = 0}) => {
          'phase': 'changed',
          'dx': horizontal ? cross : distance,
          'dy': horizontal ? distance : cross,
        };
        const end = {'phase': 'ended'};
        const cancel = {'phase': 'cancelled'};
        final viewport = find.byKey(const ValueKey('reader-trackpad'));
        final ring = find.byKey(const ValueKey('reader-return-progress'));
        final originalPosition = tester.getTopLeft(viewport);

        await send({...start, 'trackpad': false});
        await send(move(130));
        expect(ring, findsNothing);
        await send(end);
        expect(returned, 0);

        await send(move(130));
        await send(end);
        await send({...start, 'x': -1.0});
        await send(move(130));
        await send(end);
        await send(start);
        await send(move(0, cross: 130));
        await send(move(110, cross: 130));
        await send(end);
        expect(ring, findsNothing);
        expect(returned, 0);

        await send(start);
        await send(move(2, cross: 28));
        expect(ring, findsNothing);
        await send(move(40, cross: 28));
        if (layout == ReaderLayout.continuous) {
          expect(
            tester.widget<ListView>(find.byType(ListView)).physics,
            isA<NeverScrollableScrollPhysics>(),
          );
        }
        expect(
          tester.getTopLeft(viewport) - originalPosition,
          horizontal ? const Offset(0, 40) : const Offset(40, 0),
        );
        expect(tester.widget<CircularProgressIndicator>(ring).value, .5);
        expect(
          horizontal
              ? tester.getBottomLeft(ring).dy < tester.getTopLeft(viewport).dy
              : tester.getTopRight(ring).dx < tester.getTopLeft(viewport).dx,
          isTrue,
        );
        expect(returned, 0);
        await send(end);
        if (layout == ReaderLayout.continuous) {
          expect(
            tester.widget<ListView>(find.byType(ListView)).physics,
            isNot(isA<NeverScrollableScrollPhysics>()),
          );
        }
        expect(tester.getTopLeft(viewport), originalPosition);
        expect(ring, findsNothing);
        expect(returned, 0);

        await send(start);
        await send(move(-14, cross: 6));
        await send(move(84, cross: 16));
        expect(tester.widget<CircularProgressIndicator>(ring).value, 1);
        expect(returned, 0);
        await send(move(30));
        expect(
          tester.widget<CircularProgressIndicator>(ring).value,
          lessThan(1),
        );
        await send(end);
        expect(returned, 0);
        expect(tester.getTopLeft(viewport), originalPosition);

        await send(start);
        await send(move(130));
        await send(cancel);
        await send(end);
        expect(returned, 0);
        expect(ring, findsNothing);

        await send(start);
        await send(move(28, cross: 11));
        expect(ring, findsOneWidget);
        await send(move(20, cross: 67));
        await send(end);
        expect(returned, 0);
        expect(ring, findsNothing);

        if (horizontal) {
          await send(start);
          await tester.sendKeyEvent(LogicalKeyboardKey.equal);
          await tester.pumpAndSettle();
          await send(move(130));
          await send(end);
          expect(returned, 0);
          await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
          await tester.pumpAndSettle();

          // The native gestures can outlast the initial toolbar reveal. Pin
          // the controls for the slider and annotation interactions below.
          final sliderFinder = find.byType(CNPreviewSlider);
          await tester.pump(const Duration(seconds: 3));
          expect(sliderFinder, findsNothing);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.pumpAndSettle();
          final slider = tester.getRect(sliderFinder);
          final drag = await tester.startGesture(
            Offset(slider.left + 10, slider.center.dy),
          );
          await drag.moveBy(const Offset(25, 0));
          await send(start);
          await send(move(130));
          await send(end);
          expect(returned, 0);
          await drag.up();
          await tester.pumpAndSettle();

          await tester.tap(find.byTooltip('选择区域添加批注'));
          await tester.pumpAndSettle();
          await send(start);
          await send(move(130));
          await send(end);
          expect(returned, 0);
          await tester.tap(find.byTooltip('退出批注模式'));
          await tester.pumpAndSettle();

          await send(start);
          await send(move(130));
          final closeModal = CNModalActivity.begin();
          try {
            await send(end);
            expect(returned, 0);
            expect(ring, findsNothing);
          } finally {
            closeModal();
          }
        }

        await send(start);
        await send(move(135));
        expect(tester.widget<CircularProgressIndicator>(ring).value, 1);
        expect(returned, 0);
        final releasedAt = tester.getTopLeft(viewport);
        await send(end, settle: false);
        await tester.pump(const Duration(milliseconds: 80));
        expect(returned, 0);
        expect(
          horizontal
              ? tester.getTopLeft(viewport).dy
              : tester.getTopLeft(viewport).dx,
          greaterThan(horizontal ? releasedAt.dy : releasedAt.dx),
        );
        await tester.pumpAndSettle();
        await send(end);
        expect(returned, 1);
        expect(find.text('主页'), findsOneWidget);
        expect(listening, [true, false]);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'first Mac trackpad swipe returns from an inactive reader',
    (tester) async {
      await _setViewport(tester);
      final binding = tester.binding;
      final initialLifecycle = binding.lifecycleState;
      addTearDown(() {
        binding.handleAppLifecycleStateChanged(
          initialLifecycle ?? AppLifecycleState.resumed,
        );
      });
      const channel = MethodChannel('comicnotes/reader-gestures');
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.arguments,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> send(Map<String, Object> event) async {
        // ignore: deprecated_member_use
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('gesture', event),
          ),
          (_) {},
        );
      }

      final navigator = GlobalKey<NavigatorState>();
      final frames = <int>[];
      var returned = 0;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('主页')),
        ),
      );
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);

      Future<void> openReader() async {
        unawaited(
          navigator.currentState!.push<void>(
            MaterialPageRoute(
              builder: (context) => ComicReaderScreen(
                document: _TestDocument(4, portrait: true),
                preferences: const ReaderPreferences(layout: 'horizontal'),
                showOpeningIndicator: true,
                onPageFrameReady: (sample) => frames.add(sample.page),
                onReturnHome: () {
                  returned++;
                  Navigator.of(context).pop();
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await _decodeVisibleImages(tester);
        await tester.pumpAndSettle();
      }

      final viewport = find.byKey(const ValueKey('reader-trackpad'));
      final progress = find.byKey(const ValueKey('reader-return-progress'));
      Future<void> pullDown({required bool trackpad}) async {
        final origin = tester.getCenter(viewport);
        await send({
          'phase': 'began',
          'x': origin.dx,
          'y': origin.dy,
          'trackpad': trackpad,
          'windowKey': false,
        });
        await send({'phase': 'changed', 'dx': 0, 'dy': 130});
        binding.scheduleForcedFrame();
        await tester.pump();
      }

      await openReader();
      expect(frames, [0]);
      expect(binding.lifecycleState, AppLifecycleState.inactive);
      await pullDown(trackpad: true);
      expect(progress, findsOneWidget);
      expect(returned, 0);
      await send({'phase': 'ended'});
      await tester.pumpAndSettle();
      expect(returned, 1);
      expect(find.text('主页'), findsOneWidget);
      expect(viewport, findsNothing);

      await openReader();
      expect(frames, [0, 0]);
      await pullDown(trackpad: false);
      expect(progress, findsNothing);
      await send({'phase': 'ended'});
      await tester.pumpAndSettle();
      expect(returned, 1);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await pullDown(trackpad: true);
      expect(progress, findsNothing);
      await send({'phase': 'ended'});
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(returned, 1);
      expect(viewport, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'macOS reading panel keeps grouping, selection and values with glass off',
    (tester) async {
      await _setViewport(tester);
      final glassAvailable = CNNativeGlass.available;
      final systemAllows = CNNativeGlass.systemAllowsGlass.value;
      final enabled = ValueNotifier(true);
      final messenger = tester.binding.defaultBinaryMessenger;
      CNNativeGlass.available = true;
      CNNativeGlass.systemAllowsGlass.value = true;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = glassAvailable;
        CNNativeGlass.systemAllowsGlass.value = systemAllows;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        enabled.dispose();
      });

      final theme = CNTheme.dark().copyWith(platform: TargetPlatform.macOS);
      ReaderPreferences? saved;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (_, child) => ValueListenableBuilder(
            valueListenable: enabled,
            child: child,
            builder: (_, value, child) =>
                CNLiquidGlassScope(enabled: value, child: child!),
          ),
          home: ComicReaderScreen(
            document: _TestDocument(8, portrait: true),
            preferences: const ReaderPreferences(
              doublePage: true,
              coverAlone: true,
              splitWide: true,
              direction: 'rightToLeft',
            ),
            onPreferencesChanged: (value) => saved = value,
            onEditDocument: (_, _) async => null,
            onSetDefaults: (_) {},
            onResetPreferences: () => const ReaderPreferences(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();

      const headings = ['阅读预设', '翻页方式', '阅读方向', '页面显示', '跨页设置', '偏好保存范围'];
      final headingPositions = headings
          .map((label) => tester.getTopLeft(find.text(label)).dy)
          .toList();
      expect(headingPositions, orderedEquals([...headingPositions]..sort()));
      expect(
        tester
            .widget<CNSegmentedButton<ComicReadingDirection>>(
              find.byType(CNSegmentedButton<ComicReadingDirection>),
            )
            .selected,
        {ComicReadingDirection.rightToLeft},
      );
      expect(
        tester
            .widget<CNSegmentedButton<bool>>(
              find.byType(CNSegmentedButton<bool>),
            )
            .selected,
        {true},
      );
      expect(
        tester
            .widget<CNSwitchListTile>(
              find.widgetWithText(CNSwitchListTile, '宽页分半阅读'),
            )
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '双页配对前移一页'))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '双页配对后移一页'))
            .onPressed,
        isNotNull,
      );

      final panel = find.byKey(const ValueKey('reader-reading-panel'));
      final glass = find.descendant(
        of: panel,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is AppKitView &&
              widget.viewType == 'comicnotes/glass-backdrop',
        ),
      );
      expect(glass, findsOneWidget);
      final cover = find.widgetWithText(CNSwitchListTile, '双页时封面独立');
      await tester.ensureVisible(cover);
      final bounds = tester.getRect(cover);
      enabled.value = false;
      await tester.pumpAndSettle();
      expect(glass, findsNothing);
      expect(tester.getRect(cover), bounds);

      await tester.tap(find.text('双页时封面独立'));
      await tester.pumpAndSettle();
      expect(saved!.coverAlone, isFalse);
      expect(saved!.splitWide, isTrue);
      expect(saved!.doublePage, isTrue);

      await tester.ensureVisible(find.text('垂直翻页'));
      await tester.tap(find.text('垂直翻页'));
      await tester.pumpAndSettle();
      expect(saved!.layout, 'vertical');
      expect(panel, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'picture controls save live display adjustments without changing double-page mode',
    (tester) async {
      await _setViewport(tester);
      ReaderPreferences? saved;
      ReaderAnnotationDisplay? annotationDisplay;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(8),
            preferences: const ReaderPreferences(doublePage: true),
            onPreferencesChanged: (value) => saved = value,
            onAnnotationDisplayChanged: (mode) => annotationDisplay = mode,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _choose(tester, ReaderPreset.manga.label);
      expect(saved!.direction, 'rightToLeft');
      expect(saved!.doublePage, isTrue);
      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('reader-picture-panel'));
      expect(panel, findsOneWidget);

      await tester.tap(find.text('适合宽度'));
      await tester.pumpAndSettle();
      expect(saved!.fit, 'width');
      final brightness = find.descendant(
        of: panel,
        matching: find.byType(Slider),
      );
      tester.widget<Slider>(brightness).onChanged!(.55);
      await tester.pumpAndSettle();
      expect(saved!.brightness, .55);
      expect(saved!.doublePage, isTrue);
      expect(panel, findsOneWidget);
      final outline = find.byKey(
        const ValueKey('reader-annotation-display-outline'),
      );
      await tester.ensureVisible(outline);
      await tester.tap(outline);
      await tester.pumpAndSettle();
      expect(annotationDisplay, ReaderAnnotationDisplay.outline);
      expect(tester.widget<ChoiceChip>(outline).selected, isTrue);
      expect(saved!.annotationDisplay, ReaderAnnotationDisplay.filled);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      final canvases = tester.widgetList<AnnotationCanvas>(
        find.byType(AnnotationCanvas),
      );
      expect(canvases, isNotEmpty);
      expect(
        canvases.map((canvas) => canvas.displayMode),
        everyElement(ReaderAnnotationDisplay.outline),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'compact iOS panels expose active choices and remain usable with larger text',
    (tester) async {
      tester.view.physicalSize = const Size(390, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
          home: ComicReaderScreen(
            document: _TestDocument(8, portrait: true),
            title: '手机上的漫画阅读',
            subtitle: '第 1 卷',
            preferences: const ReaderPreferences(doublePage: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();
      final effect = find.byType(CNSegmentedButton<ReaderTurnEffect>);
      expect(
        tester.widget<CNSegmentedButton<ReaderTurnEffect>>(effect).selected,
        {ReaderTurnEffect.slide},
      );
      await tester.ensureVisible(find.text('仿真翻页'));
      await tester.tap(find.text('仿真翻页'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CNSegmentedButton<ReaderTurnEffect>>(effect).selected,
        {ReaderTurnEffect.curl},
      );
      await tester.ensureVisible(find.text('跨页白缝…'));
      expect(tester.getSize(find.text('跨页白缝…')).width, greaterThan(0));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('整页预览…'));
      expect(find.text('整页预览…').hitTestable(), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'tablet page and volume controls keep their full touch targets',
    (tester) async {
      await _setViewport(tester);
      var volumeChoices = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(androidTablet: true),
          home: ComicReaderScreen(
            document: _TestDocument(4),
            initialPage: 1,
            onChooseVolume: () => volumeChoices++,
            onPreviousVolume: () {},
            onNextVolume: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['选择卷册', '上一卷', '下一卷', '上一页', '下一页']) {
        final control = find.byTooltip(label).hitTestable();
        expect(control, findsOneWidget);
        final size = tester.getSize(control);
        expect(size.width, greaterThanOrEqualTo(44), reason: label);
        expect(size.height, greaterThanOrEqualTo(44), reason: label);
      }
      await tester.tap(find.byTooltip('选择卷册'));
      await tester.pumpAndSettle();
      expect(volumeChoices, 1);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'phone reader keeps page turns clear and exposes bookmarks and volumes',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      final originalAvailable = CNNativeGlass.available;
      final allowsGlass = CNNativeGlass.systemAllowsGlass;
      final originalAllowance = allowsGlass.value;
      CNNativeGlass.available = true;
      allowsGlass.value = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = originalAvailable;
        allowsGlass.value = originalAllowance;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      final saved = <Annotation>[];
      final pages = <int>[];
      var volumeChoices = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: CNLiquidGlassScope(
            enabled: true,
            child: ComicReaderScreen(
              document: _TestDocument(8, portrait: true),
              title: '手机上的漫画阅读',
              subtitle: '第 1 卷',
              preferences: const ReaderPreferences(direction: 'rightToLeft'),
              createAnnotation: draft,
              onSaveAnnotation: (note) async => saved.add(note),
              onPageChanged: pages.add,
              onChooseVolume: () => volumeChoices++,
            ),
          ),
        ),
      );
      await _decodeVisibleImages(tester);
      await tester.pumpAndSettle();

      final pageViewport = find.byType(PageView);
      final pageBounds = tester.getRect(pageViewport);
      final glass = find.byWidgetPredicate(
        (widget) =>
            widget is UiKitView &&
            widget.viewType == 'comicnotes/ipad-native-glass',
      );
      expect(glass, findsNWidgets(3));
      expect(_readerCanvasMaterial(), findsNothing);
      allowsGlass.value = false;
      await tester.pumpAndSettle();
      expect(glass, findsNothing);
      expect(tester.getRect(pageViewport), pageBounds);
      allowsGlass.value = true;
      await tester.pumpAndSettle();
      expect(glass, findsNWidgets(3));

      expect(find.byTooltip('导航').hitTestable(), findsOneWidget);
      expect(find.byTooltip('阅读').hitTestable(), findsOneWidget);
      expect(find.byTooltip('选择卷册'), findsNothing);
      final next = find.byTooltip('下一页');
      expect(tester.getCenter(next).dx, lessThan(375 / 2));
      expect(tester.getRect(next).bottom, lessThanOrEqualTo(812 - 34));
      expect(tester.getSize(next), const Size.square(44));
      await tester.tap(next);
      await _decodeVisibleImages(tester);
      await tester.pumpAndSettle();
      expect(pages.last, 1);

      final more = find.byTooltip('更多阅读操作');
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('笔记与书签…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('页面书签'));
      await tester.pumpAndSettle();
      expect(saved.single.kind, AnnotationKind.bookmark);
      expect(saved.single.pageId, const PageId('page-2'));

      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择卷册…'));
      await tester.pumpAndSettle();
      expect(volumeChoices, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Android narrow reader keeps tools and image export reachable',
    (tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const shareChannel = MethodChannel('comicnotes/reader-share');
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(shareChannel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(shareChannel, null));
      final document = _TestDocument(4, portrait: true);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(androidTablet: true),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.pushNamed(context, '/reader'),
              child: const Text('打开漫画'),
            ),
          ),
          routes: {
            '/reader': (_) => ComicReaderScreen(
              document: document,
              title: '测试漫画',
              initialPage: 1,
              createAnnotation: draft,
              onTranslate: (_) async {},
            ),
          },
        ),
      );
      await tester.tap(find.text('打开漫画'));
      await _decodeVisibleImages(tester);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPhoneToolbar), findsNothing);
      expect(find.byTooltip('分享').hitTestable(), findsOneWidget);

      tester.view.physicalSize = const Size(400, 780);
      await _decodeVisibleImages(tester);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPhoneToolbar), findsOneWidget);
      expect(find.text('2 / 4'), findsOneWidget);
      for (final label in ['导航', '阅读', '画面', '更多阅读操作']) {
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
      }

      final more = find.byTooltip('更多阅读操作');
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('笔记与书签…').hitTestable(), findsOneWidget);
      expect(find.text('日文阅读辅助…').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('日文阅读辅助…'), findsNothing);
      expect(find.byType(ComicReaderScreen), findsOneWidget);

      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('分享与导出…'));
      await tester.pumpAndSettle();
      expect(find.text('分享图片…').hitTestable(), findsOneWidget);
      expect(find.text('分享图片和笔记…').hitTestable(), findsOneWidget);
      expect(find.text('复制漫画图片').hitTestable(), findsOneWidget);
      expect(find.text('存入相册'), findsNothing);
      await tester.tap(find.text('保存图片…'));
      for (var attempt = 0; attempt < 100 && calls.isEmpty; attempt++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await tester.pumpAndSettle();
      expect(calls.single.method, 'exportPageImage');
      final arguments = calls.single.arguments as Map;
      expect(arguments['filename'], '测试漫画 · 第 2 页.png');
      expect(img.decodePng(arguments['png'] as Uint8List), isNotNull);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ComicReaderScreen), findsNothing);
      expect(find.text('打开漫画').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'desktop shortcut help follows direction and active bindings',
    (tester) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            preferences: const ReaderPreferences(direction: 'rightToLeft'),
            keyboardShortcuts: const {
              ReaderShortcut.nextPage: SingleActivator(LogicalKeyboardKey.keyJ),
              ReaderShortcut.navigator: null,
            },
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('reader-toggle-shortcuts'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('阅读快捷键'), findsOneWidget);
      expect(find.text('J'), findsOneWidget);
      expect(find.text('→'), findsOneWidget);
      expect(find.text('←'), findsNothing);
      expect(find.text('未设定'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('阅读预设'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(changed, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(changed, [1, 0]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('note menu hints follow changed and disabled shortcuts', (
    tester,
  ) async {
    final document = _TestDocument(3);
    final shortcuts = ValueNotifier<Map<ReaderShortcut, SingleActivator?>>({});
    addTearDown(shortcuts.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: shortcuts,
          builder: (_, bindings, _) => ComicReaderScreen(
            document: document,
            keyboardShortcuts: bindings,
            createAnnotation: (_, _, _, _) =>
                throw StateError('the menu stays open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加笔记'));
    await tester.pumpAndSettle();
    expect(find.text('N'), findsOneWidget);
    expect(find.text('P'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    shortcuts.value = {
      ReaderShortcut.captureRegion: const SingleActivator(
        LogicalKeyboardKey.keyB,
        shift: true,
      ),
      ReaderShortcut.capturePage: null,
    };
    await tester.pump();
    await tester.tap(find.byTooltip('添加笔记'));
    await tester.pumpAndSettle();
    expect(find.text('⇧B'), findsOneWidget);
    expect(find.text('N'), findsNothing);
    expect(find.text('P'), findsNothing);
    expect(find.text('画面笔记'), findsOneWidget);
    expect(find.text('整页笔记'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(CNModalActivity.active.value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pair correction advances one page and then continues paired', (
    tester,
  ) async {
    await _setViewport(tester);
    ReaderPreferences? saved;
    final positions = <int>[];
    final progress = <(int, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(8, portrait: true),
          initialPage: 1,
          preferences: const ReaderPreferences(
            doublePage: true,
            direction: 'rightToLeft',
          ),
          onPreferencesChanged: (value) => saved = value,
          onPageChanged: positions.add,
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 8'), findsOneWidget);
    await _choose(tester, '双页配对后移一页');
    expect(find.text('3-4 / 8'), findsOneWidget);
    expect(positions.last, 2);
    expect(progress, [(1, false)]);
    expect(saved!.coverAlone, isFalse);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('5-6 / 8'), findsOneWidget);
    await _choose(tester, '双页配对前移一页');
    expect(find.text('4-5 / 8'), findsOneWidget);
    expect(progress, [(1, false), (4, false)]);
    expect(saved!.coverAlone, isTrue);
  });

  testWidgets(
    'swapping cropped halves also transforms annotation coordinates',
    (tester) async {
      await _setViewport(tester);
      final regions = <NormalizedRect>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(3),
            preferences: const ReaderPreferences(
              swapSplitHalves: true,
              direction: 'rightToLeft',
            ),
            onRegionCreated: (_, _, region) async {
              regions.add(region);
              return null;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _choose(tester, '宽页分半阅读');
      await tester.pumpAndSettle();
      expect(find.text('1a / 3'), findsOneWidget);
      await tester.tap(find.byTooltip('选择区域添加批注'));
      await tester.pumpAndSettle();
      final canvas = tester.widget<AnnotationCanvas>(
        find.byType(AnnotationCanvas).first,
      );
      canvas.onRegionCreated!(NormalizedRect(.2, .2, .6, .6));
      await tester.pump();
      expect(regions.single.left, closeTo(.1, .001));
      expect(regions.single.right, closeTo(.3, .001));
    },
  );

  testWidgets(
    'presets apply RTL paging and spreads, retain brightness and position',
    (tester) async {
      await _setViewport(tester);
      ReaderPreferences? saved;
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(8, portrait: true),
            preferences: const ReaderPreferences(brightness: .5),
            onPreferencesChanged: (value) => saved = value,
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> select(ReaderPreset preset) => _choose(tester, preset.label);

      await select(ReaderPreset.manga);
      expect(tester.widget<PageView>(find.byType(PageView)).reverse, isTrue);
      expect(saved!.direction, 'rightToLeft');
      expect(saved!.brightness, .5);
      expect(positions, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('2 / 8'), findsOneWidget);
      await _choose(tester, '双页');
      expect(find.text('2-3 / 8'), findsOneWidget);
      expect(saved!.doublePage, isTrue);
      expect(saved!.coverAlone, isTrue);
      await select(ReaderPreset.leftToRight);
      expect(tester.widget<PageView>(find.byType(PageView)).reverse, isFalse);
      expect(find.text('2-3 / 8'), findsOneWidget);
      expect(saved!.doublePage, isTrue);
      await select(ReaderPreset.webtoon);
      expect(find.byType(PageView), findsNothing);
      expect(saved!.layout, 'continuous');
      expect(saved!.fit, 'width');
      expect(saved!.brightness, .5);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'navigator without chapters opens on the directory and validates page input',
    (tester) async {
      await _setViewport(tester);
      final document = _TestDocument(30);
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reads = document.readPages.length;
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      expect(document.readPages.length, reads);
      expect(find.text('此卷没有可用的章节目录'), findsOneWidget);
      expect(find.text('笔记 0'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('页面'));
      await tester.pumpAndSettle();
      expect(find.text('系列书签'), findsOneWidget);
      expect(find.text('这个系列还没有页面书签。'), findsOneWidget);
      expect(find.text('第 1 页'), findsNothing);
      await tester.enterText(find.byType(TextField), '31');
      await tester.tap(find.text('跳转'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 1–30'), findsOneWidget);
      expect(positions, isEmpty);
      await tester.enterText(find.byType(TextField), '20');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('20 / 30'), findsOneWidget);
      expect(positions, [19]);
    },
  );

  test('chapter intervals select a unique row and include the last page', () {
    const chapters = [
      ComicChapter(title: '第二话', pageIndex: 6),
      ComicChapter(title: '第一话', pageIndex: 2),
      ComicChapter(title: '第一话（子目录）', pageIndex: 2),
    ];
    expect(readerChapterIndexForPage(chapters, 1), isNull);
    expect(readerChapterIndexForPage(chapters, 2), 1);
    expect(readerChapterIndexForPage(chapters, 5), 1);
    expect(readerChapterIndexForPage(chapters, 6), 0);
    expect(readerChapterIndexForPage(chapters, 10), 0);
  });

  testWidgets(
    'chapter navigator highlights the current interval',
    (tester) async {
      await _setViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(document: _ChapterDocument(), initialPage: 1),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();

      bool isSelected(String title) => tester
          .widget<ListTile>(
            find.ancestor(
              of: find.text(title),
              matching: find.byType(ListTile),
            ),
          )
          .selected;
      expect(isSelected('第一话'), isTrue);
      expect(isSelected('第二话'), isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'chapter navigator opens the directory before notes and pages',
    (tester) async {
      await _setViewport(tester);
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final nativeCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCalls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final document = _ChapterDocument();
      final positions = <int>[];
      final bookmark = Annotation(
        id: 'personal-bookmark',
        documentId: document.id,
        pageId: document.pageAt(1).id,
        kind: AnnotationKind.bookmark,
        body: '我的页面书签',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            annotations: [bookmark],
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reads = document.readPages.length;
      Future<void> openNavigator() async {
        await tester.tap(find.byTooltip('导航'));
        await tester.pumpAndSettle();
      }

      await openNavigator();
      expect(nativeCalls, isEmpty);
      expect(tester.widgetList<Tab>(find.byType(Tab)).map((tab) => tab.text), [
        '目录 2',
        '笔记 1',
        '页面',
      ]);
      expect(find.text('第一话'), findsOneWidget);
      expect(find.text('第二话'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('我的页面书签'), findsNothing);
      await tester.tap(find.text('笔记 1'));
      await tester.pumpAndSettle();
      expect(find.text('我的页面书签'), findsOneWidget);
      await tester.tap(find.text('页面'));
      await tester.pumpAndSettle();
      expect(find.text('我的页面书签'), findsOneWidget);
      await tester.tap(find.text('目录 2'));
      await tester.pumpAndSettle();
      expect(document.readPages.length, reads);
      await tester.tap(find.text('第二话'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 4'), findsOneWidget);
      expect(positions, [2]);

      await openNavigator();
      expect(find.text('第一话'), findsOneWidget);
      await tester.tap(find.text('页面'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '4');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('4 / 4'), findsOneWidget);
      expect(positions, [2, 3]);

      await openNavigator();
      await tester.tap(find.text('页面'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的页面书签'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 4'), findsOneWidget);
      expect(positions, [2, 3, 1]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'pages and notes are usable while a deferred chapter directory loads',
    (tester) async {
      await _setViewport(tester);
      final document = _DeferredChapterDocument();
      final positions = <int>[];
      final note = Annotation(
        id: 'deferred-bookmark',
        documentId: document.id,
        pageId: document.pageAt(1).id,
        kind: AnnotationKind.bookmark,
        body: '尚未加载目录时可用的书签',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            annotations: [note],
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reads = document.readPages.length;

      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      expect(find.text('正在加载章节目录…'), findsOneWidget);
      await tester.tap(find.text('笔记 1'));
      await tester.pumpAndSettle();
      expect(find.text(note.body), findsOneWidget);
      expect(document.readPages, hasLength(reads));
      await tester.tap(find.text('页面'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '2');
      await tester.tap(find.text('跳转'));
      await tester.pumpAndSettle();
      expect(positions, [1]);
      expect(document.metadata.isCompleted, isFalse);

      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      expect(find.text('正在加载章节目录…'), findsOneWidget);
      document.metadata.complete(
        const ComicInfo(chapters: [ComicChapter(title: '远端章节', pageIndex: 3)]),
      );
      await tester.pumpAndSettle();
      expect(find.text('正在加载章节目录…'), findsNothing);
      await tester.tap(find.text('远端章节'));
      await tester.pumpAndSettle();
      expect(positions, [1, 3]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'the Flutter navigator retries a failed directory with embedded chapters visible',
    (tester) async {
      await _setViewport(tester);
      final document = _DeferredChapterDocument()
        ..embeddedComicInfo = const ComicInfo(
          chapters: [ComicChapter(title: '内嵌章节', pageIndex: 0)],
        );
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: document)),
      );
      await tester.pumpAndSettle();
      final pageReads = List.of(document.readPages);
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      document.metadata.completeError(_chapterLookupError);
      await tester.pumpAndSettle();
      expect(find.text('暂时无法加载章节目录'), findsOneWidget);
      expect(find.text('此卷没有可用的章节目录'), findsNothing);
      expect(find.text('内嵌章节'), findsOneWidget);

      final retry = find.text('重试目录');
      await tester.tap(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(document.retries, 1);
      expect(find.text('正在加载章节目录…'), findsOneWidget);
      expect(find.text('内嵌章节'), findsOneWidget);
      expect(retry, findsNothing);

      document.retryMetadata.complete(
        const ComicInfo(
          chapters: [
            ComicChapter(title: '内嵌章节', pageIndex: 0),
            ComicChapter(title: '恢复后的远端章节', pageIndex: 3),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('暂时无法加载章节目录'), findsNothing);
      expect(find.text('恢复后的远端章节'), findsOneWidget);
      expect(document.readPages, pageReads);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'a confirmed missing directory does not offer a retry',
    (tester) async {
      await _setViewport(tester);
      final document = _DeferredChapterDocument();
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: document)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      document.metadata.complete(null);
      await tester.pumpAndSettle();
      expect(find.text('此卷没有可用的章节目录'), findsOneWidget);
      expect(find.text('暂时无法加载章节目录'), findsNothing);
      expect(find.text('重试目录'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'macOS shows and updates one native navigator for deferred chapters',
    (tester) async {
      await _setViewport(tester);
      const channel = MethodChannel('comicnotes/panel');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final selection = Completer<String>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show' ? await selection.future : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final document = _DeferredChapterDocument();
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 1,
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Map navigatorItem(MethodCall call) =>
          (call.arguments['items'] as List).single as Map;

      await tester.tap(find.byTooltip('导航'));
      await tester.pump();
      expect(calls.single.method, 'show');
      final initial = navigatorItem(calls.single);
      expect(initial['pageCount'], 4);
      expect(initial['noteScopes'], hasLength(3));
      expect(initial['chapters'], isEmpty);
      expect(initial['chaptersStatus'], '正在加载章节目录…');

      document.metadata.completeError(_chapterLookupError);
      await tester.pump();
      final failed = navigatorItem(calls.last);
      expect(failed['chaptersStatus'], '暂时无法加载章节目录');
      expect(failed['retryChaptersAction'], 'retryChapters');
      Future<void> retry() => messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('action', {'id': failed['retryChaptersAction']}),
        ),
        (_) {},
      );
      final firstRetry = retry();
      final duplicate = retry();
      await tester.pump();
      expect(document.retries, 1);
      expect(navigatorItem(calls.last)['chaptersStatus'], '正在加载章节目录…');
      expect(navigatorItem(calls.last)['retryChaptersAction'], isNull);
      document.retryMetadata.complete(
        const ComicInfo(
          chapters: [
            ComicChapter(title: '当前章节', pageIndex: 0),
            ComicChapter(title: '远端章节', pageIndex: 2),
          ],
        ),
      );
      await Future.wait([firstRetry, duplicate]);
      await tester.pump();
      expect(calls.map((call) => call.method), [
        'show',
        'update',
        'update',
        'update',
      ]);
      final updated = navigatorItem(calls.last);
      expect(updated['chapters'], [
        {'title': '当前章节', 'page': 0, 'selected': true},
        {'title': '远端章节', 'page': 2},
      ]);
      expect(updated['chaptersStatus'], isNull);
      selection.complete('2');
      await tester.pumpAndSettle();
      expect(positions, [2]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final switchVolume in [false, true]) {
    testWidgets(
      'a late native directory retry cannot update a stale panel (switch: $switchVolume)',
      (tester) async {
        await _setViewport(tester);
        const channel = MethodChannel('comicnotes/panel');
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        final selection = Completer<String?>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'show' ? await selection.future : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final document = _DeferredChapterDocument();
        final next = _TestDocument(4);
        ComicDocument current = document;
        late StateSetter update;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, refresh) {
                update = refresh;
                return ComicReaderScreen(document: current);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('导航'));
        await tester.pump();
        document.metadata.completeError(_chapterLookupError);
        await tester.pump();
        final pending = messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('action', {'id': 'retryChapters'}),
          ),
          (_) {},
        );
        await tester.pump();
        expect(document.retries, 1);
        expect(calls.map((call) => call.method), ['show', 'update', 'update']);
        if (switchVolume) {
          update(() => current = next);
        } else {
          selection.complete(null);
        }
        await tester.pumpAndSettle();

        document.retryMetadata.complete(
          const ComicInfo(
            chapters: [ComicChapter(title: '过期目录', pageIndex: 1)],
          ),
        );
        await pending;
        await tester.pump();
        expect(calls.map((call) => call.method), ['show', 'update', 'update']);
        if (switchVolume) selection.complete(null);
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'macOS chapter navigator sends metadata and jumps to the native selection',
    (tester) async {
      await _setViewport(tester);
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final selection = Completer<String>();
      messenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call);
        return selection.future;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final document = _ChapterDocument();
      final positions = <int>[];
      final bookmark = Annotation(
        id: 'personal-bookmark',
        documentId: document.id,
        pageId: document.pageAt(1).id,
        pageIndex: 0,
        kind: AnnotationKind.bookmark,
        body: '我的页面书签',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 1,
            annotations: [bookmark],
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reads = document.readPages.length;
      await tester.tap(find.byTooltip('导航'));
      await tester.pump();
      expect(calls.single.method, 'show');
      const row = {
        'title': '我的页面书签',
        'page': 1,
        'detail': '第 2 页 · 页面书签',
        'action': 'annotation:0',
      };
      expect(calls.single.arguments, {
        'title': '导航',
        'glassBackground': true,
        'dismissOnOutsideClick': true,
        'items': [
          {
            'type': 'navigator',
            'currentPage': 1,
            'pageCount': 4,
            'chapters': [
              {'title': '第一话', 'page': 0, 'selected': true},
              {'title': '第二话', 'page': 2},
            ],
            'notes': [],
            'bookmarks': [row],
            'initialNoteScope': 0,
            'noteScopes': [
              {
                'label': '本页笔记 1',
                'emptyLabel': '本页还没有笔记或书签。',
                'items': [row],
              },
              {
                'label': '本卷 1',
                'emptyLabel': '本卷还没有笔记或书签。',
                'items': [row],
              },
              {
                'label': '全系列 1',
                'emptyLabel': '这个系列还没有笔记或书签。',
                'items': [row],
              },
            ],
          },
        ],
      });
      expect(find.byType(ReaderNavigator), findsNothing);
      expect(document.readPages.length, reads);
      expect(positions, isEmpty);
      selection.complete('2');
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      expect(find.text('3 / 4'), findsOneWidget);
      expect(positions, [2]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'macOS opens the same navigator for a book without chapters',
    (tester) async {
      await _setViewport(tester);
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return '2';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: _TestDocument(4))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'show');
      expect(calls.single.arguments, {
        'title': '导航',
        'glassBackground': true,
        'dismissOnOutsideClick': true,
        'items': [
          {
            'type': 'navigator',
            'currentPage': 0,
            'pageCount': 4,
            'chapters': [],
            'notes': [],
            'bookmarks': [],
            'initialNoteScope': 2,
            'noteScopes': [
              for (final scope in ReaderNavigatorScope.values)
                {
                  'label': '${scope.label} 0',
                  'emptyLabel': scope.emptyLabel,
                  'items': [],
                },
            ],
          },
        ],
      });
      expect(find.text('3 / 4'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'iPad navigator scopes include bookmarks and the companion page of a spread',
    (tester) async {
      await _setViewport(tester);
      final document = _TestDocument(4);
      final date = DateTime.utc(2026);
      Annotation entry(
        String title,
        int index, {
        DocumentId? otherDocument,
        AnnotationKind kind = AnnotationKind.pageNote,
        AnnotationSpreadCapture? spread,
      }) => Annotation(
        id: title,
        documentId: otherDocument ?? document.id,
        pageId: document.pageAt(index).id,
        pageIndex: index,
        kind: kind,
        title: title,
        body: '',
        createdAt: date,
        updatedAt: date,
        spread: spread,
      );
      final notes = [
        entry('当前页的书签', 1, kind: AnnotationKind.bookmark),
        entry('当前页的整页笔记', 1),
        entry(
          '以相邻页为起点的双页笔记',
          2,
          spread: AnnotationSpreadCapture(
            left: AnnotationSpreadPage(
              pageId: document.pageAt(1).id,
              pageIndex: 1,
              region: NormalizedRect(0, 0, 1, 1),
            ),
            right: AnnotationSpreadPage(
              pageId: document.pageAt(2).id,
              pageIndex: 2,
              region: NormalizedRect(0, 0, 1, 1),
            ),
          ),
        ),
        entry('本卷其他页笔记', 3),
        entry('其他卷同 ID 页面笔记', 1, otherDocument: const DocumentId('other')),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 1,
            navigatorAnnotations: () => [
              for (final note in notes)
                ReaderNavigatorAnnotation(
                  annotation: note,
                  pageIndex: note.pageIndex,
                  volumeLabel: '卷册',
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('笔记 5'));
      await tester.pumpAndSettle();
      expect(find.text('本页笔记 3'), findsOneWidget);
      expect(find.text('当前页的书签'), findsOneWidget);
      expect(find.text('当前页的整页笔记'), findsOneWidget);
      expect(find.text('以相邻页为起点的双页笔记'), findsOneWidget);
      expect(find.text('本卷其他页笔记'), findsNothing);
      expect(find.text('其他卷同 ID 页面笔记'), findsNothing);
      await tester.tap(find.text('本卷 4'));
      await tester.pumpAndSettle();
      expect(find.text('本卷其他页笔记'), findsOneWidget);
      expect(find.text('其他卷同 ID 页面笔记'), findsNothing);
      await tester.tap(find.text('全系列 5'));
      await tester.pumpAndSettle();
      expect(find.text('其他卷同 ID 页面笔记'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('notes navigate by stable page identity without editing notes', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4);
    final note = Annotation(
      id: 'n',
      documentId: document.id,
      pageId: document.pageAt(2).id,
      kind: AnnotationKind.pageNote,
      body: '构图记录',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(document: document, annotations: [note]),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('导航'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('笔记 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('构图记录'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 4'), findsOneWidget);
    expect(note.body, '构图记录');
  });

  testWidgets(
    'zoom feedback changes without rebuilding the reader or covering the next page',
    (tester) async {
      await _setViewport(tester);
      final document = _CountingMetadataDocument(4);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final feedback = find.byKey(const ValueKey('reader-zoom-feedback'));
      expect(feedback, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.equal);
      await tester.pumpAndSettle();
      expect(find.text('125%'), findsOneWidget);
      final badge = tester.widget<Semantics>(feedback).properties;
      expect(badge.liveRegion, isTrue);
      expect(badge.value, '125%');
      final lookups = document.pageLookups;
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await tester.pump();
      }
      expect(document.pageLookups, lookups);
      expect(find.text('244%'), findsOneWidget);
      expect(changed, isEmpty);
      await tester.pump(const Duration(milliseconds: 1200));
      expect(feedback, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.minus);
      await tester.pump();
      expect(feedback, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(feedback, findsNothing);
      expect(changed, [1]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'accessible navigation keeps temporary controls until explicit dismissal',
    (tester) async {
      await _setViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(accessibleNavigation: true),
            child: child!,
          ),
          home: ComicReaderScreen(document: _TestDocument(4)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 10));
      expect(find.byTooltip('阅读'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(find.byTooltip('阅读'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'zoom, dimming and focus preserve progress; next page resets zoom',
    (tester) async {
      await _setViewport(tester);
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('放大'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        1.25,
      );
      final dimmer = tester.widget<Slider>(
        find.descendant(
          of: find.byKey(const ValueKey('reader-picture-panel')),
          matching: find.byType(Slider),
        ),
      );
      dimmer.onChanged!(.5);
      await tester.pump();
      final shade = tester.widget<ColoredBox>(
        find.byKey(const ValueKey('reader-dimming')),
      );
      expect(shade.color.a, closeTo(.5, .01));
      expect(positions, isEmpty);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(find.byTooltip('下一页'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(positions, [1]);
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        1,
      );
    },
  );

  for (final compact in [false, true]) {
    testWidgets('mouse edges reveal usable controls without pinning them '
        '(compact: $compact)', (tester) async {
      await _setViewport(tester);
      CNCompactWindowToolbar.available = compact;
      addTearDown(() => CNCompactWindowToolbar.available = false);
      final document = _CountingMetadataDocument(8);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final canvas = find.byKey(const ValueKey('reader-trackpad'));
      final bounds = tester.getRect(canvas);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(find.byTooltip('阅读'), findsNothing);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: bounds.center);
      await pointer.moveTo(Offset(200, bounds.top + 2));
      await tester.pumpAndSettle();
      expect(find.byTooltip('阅读'), findsOneWidget);
      expect(find.byTooltip('下一页'), findsOneWidget);
      expect(tester.getRect(canvas), bounds);
      await pointer.moveTo(tester.getCenter(find.byTooltip('阅读')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('阅读'), findsOneWidget);

      final lookups = document.pageLookups;
      for (var pixel = 0; pixel < 40; pixel++) {
        await pointer.moveTo(Offset(200 + pixel.toDouble(), bounds.top + 2));
        await tester.pump();
      }
      expect(
        document.pageLookups,
        lookups,
        reason: 'Moving along a visible toolbar must not rebuild pages.',
      );
      expect(changed, isEmpty);
      await pointer.moveTo(bounds.center);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byTooltip('阅读'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byTooltip('阅读'), findsNothing);

      await pointer.moveTo(Offset(200, bounds.bottom - 2));
      await tester.pumpAndSettle();
      final next = tester.getCenter(find.byTooltip('下一页'));
      await pointer.moveTo(next);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('下一页'), findsOneWidget);
      await pointer.down(next);
      await pointer.up();
      await tester.pumpAndSettle();
      expect(changed, [1]);
      expect(find.text('2 / 8'), findsOneWidget);
      await pointer.moveTo(bounds.center);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('下一页'), findsNothing);

      // A center tap uses the longer inactivity timeout, not the edge delay.
      await tester.tapAt(bounds.center);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      await pointer.moveTo(Offset(200, bounds.top + 2));
      await pointer.moveTo(bounds.center);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('下一页'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.byTooltip('下一页'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(find.byTooltip('下一页'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      await pointer.moveTo(Offset(200, bounds.bottom - 2));
      await tester.pump();
      await pointer.removePointer();
      // Unmount with a pending hide delay to cover its lifecycle cleanup.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'macOS initial controls hide after inactivity and F pins them',
    (tester) async {
      await _setViewport(tester);
      final document = _TestDocument(8);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            controlsAutoHideSeconds: 5,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toolbar = find.byTooltip('阅读');
      final dock = find.byType(CNPreviewSlider);
      expect(toolbar, findsOneWidget);
      expect(dock, findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(toolbar, findsOneWidget);
      expect(dock, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(toolbar, findsNothing);
      expect(dock, findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump(const Duration(seconds: 6));
      expect(toolbar, findsOneWidget);
      expect(dock, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('center tap auto-hides after the selected inactivity delay', (
    tester,
  ) async {
    await _setViewport(tester);
    final delay = ValueNotifier(5);
    addTearDown(delay.dispose);
    final document = _TestDocument(12);
    final changed = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: delay,
          builder: (context, value, child) => ComicReaderScreen(
            document: document,
            controlsAutoHideSeconds: value,
            onPageChanged: changed.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bounds = tester.getRect(
      find.byKey(const ValueKey('reader-trackpad')),
    );
    final slider = find.byType(CNPreviewSlider);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    await tester.tapAt(bounds.center);
    await tester.pump(kDoubleTapTimeout);
    expect(slider, findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(slider, findsOneWidget);

    final dock = tester.getRect(slider);
    final pointer = await tester.startGesture(dock.center);
    await pointer.moveBy(const Offset(32, -45));
    await tester.pump(const Duration(seconds: 6));
    expect(slider, findsOneWidget);
    await pointer.up();
    await tester.pumpAndSettle();
    expect(changed, hasLength(1));
    expect(slider, findsOneWidget);
    delay.value = 2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1800));
    expect(slider, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 220));
    expect(slider, findsNothing);
  });

  testWidgets('a slightly moved Mac click reveals immediately and '
      'the second click still zooms', (tester) async {
    await _setViewport(tester);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: _TestDocument(4))),
    );
    await tester.pumpAndSettle();
    final center = tester.getCenter(
      find.byKey(const ValueKey('reader-trackpad')),
    );
    final controls = find.byTooltip('阅读');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    expect(controls, findsNothing);

    final click = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await click.moveBy(const Offset(10, 3));
    await click.up();
    await tester.pump();
    expect(controls, findsOneWidget, reason: 'No double-click timeout needed');

    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump();
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 2);
    expect(controls, findsNothing);

    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(controls, findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(controls, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'a click within the middle of a spread hides reader controls',
    (tester) async {
      await _setViewport(tester);
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(6, portrait: true),
            preferences: const ReaderPreferences(
              doublePage: true,
              coverAlone: false,
            ),
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final controls = find.byTooltip('阅读');
      expect(controls, findsOneWidget);
      await tester.tapAt(
        viewport.center + Offset(viewport.width / 10, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(controls, findsNothing);
      expect(positions, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a middle click hides controls revealed only by edge hover',
    (tester) async {
      await _setViewport(tester);
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: _TestDocument(4))),
      );
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final controls = find.byTooltip('阅读');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(controls, findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: viewport.center);
      await mouse.moveTo(Offset(viewport.center.dx, viewport.top + 5));
      await tester.pump();
      expect(controls, findsOneWidget);
      await mouse.moveTo(viewport.center);
      await tester.pump();
      expect(controls, findsOneWidget);
      await mouse.down(viewport.center);
      await mouse.up();
      await tester.pump();
      expect(controls, findsNothing);
      await mouse.removePointer();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final layout in [ReaderLayout.horizontal, ReaderLayout.continuous]) {
    testWidgets('a click on the page reveals hidden controls in $layout', (
      tester,
    ) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4, portrait: true),
            preferences: ReaderPreferences(
              layout: layout.name,
              doublePage: true,
              coverAlone: false,
            ),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      final controls = find.byTooltip('阅读');
      expect(controls, findsNothing);
      await tester.tapAt(
        Offset(bounds.left + bounds.width * .22, bounds.center.dy),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(controls, findsOneWidget);
      expect(changed, isEmpty);
    });
  }

  testWidgets('side double-click turns once and focus loss clears taps', (
    tester,
  ) async {
    await _setViewport(tester);
    final changed = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(6, portrait: true),
          preferences: const ReaderPreferences(
            direction: 'leftToRight',
            turnEffect: 'none',
          ),
          onPageChanged: changed.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bounds = tester.getRect(
      find.byKey(const ValueKey('reader-trackpad')),
    );
    final edge = Offset(bounds.right - bounds.width * .12, bounds.center.dy);
    await tester.tapAt(edge, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(edge, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(changed, [1]);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    final lostClick = await tester.startGesture(
      bounds.center,
      kind: PointerDeviceKind.mouse,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.tapAt(bounds.center, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(find.byTooltip('阅读'), findsOneWidget);
    await lostClick.cancel();
  });

  testWidgets('hover controls survive reading controls and slider dragging', (
    tester,
  ) async {
    await _setViewport(tester);
    final preferences = <ReaderPreferences>[];
    final changed = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(8),
          onPreferencesChanged: preferences.add,
          onPageChanged: changed.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bounds = tester.getRect(
      find.byKey(const ValueKey('reader-trackpad')),
    );
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: bounds.center);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    await pointer.moveTo(Offset(200, bounds.top + 2));
    await tester.pump();
    final menu = tester.getCenter(find.byTooltip('阅读'));
    await pointer.moveTo(menu);
    await pointer.down(menu);
    await pointer.up();
    await tester.pumpAndSettle();
    final choice = tester.getCenter(find.text('连续滚动'));
    expect(choice.dy, greaterThan(tester.getRect(find.byType(AppBar)).bottom));
    await pointer.moveTo(choice);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('阅读'), findsOneWidget);
    await pointer.down(choice);
    await pointer.up();
    await tester.pumpAndSettle();
    expect(preferences.single.layout, 'continuous');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('阅读'), findsNothing);

    await pointer.moveTo(Offset(200, bounds.bottom - 2));
    await tester.pumpAndSettle();
    final slider = tester.getRect(find.byType(CNPreviewSlider));
    final start = Offset(slider.left + 25, slider.center.dy);
    await pointer.moveTo(start);
    await pointer.down(start);
    await pointer.moveTo(Offset(slider.right - 25, bounds.center.dy));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CNPreviewSlider), findsOneWidget);
    expect(changed, isEmpty);
    await pointer.up();
    await tester.pumpAndSettle();
    expect(changed, isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('下一页'), findsNothing);
    await pointer.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('touch and annotation editing do not trigger edge controls', (
    tester,
  ) async {
    await _setViewport(tester);
    final editor = TextEditingController();
    addTearDown(editor.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(4),
          createAnnotation: draft,
          annotationEditorBuilder: (_, _, _, _) => TextField(
            key: const ValueKey('hover-test-editor'),
            controller: editor,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bounds = tester.getRect(
      find.byKey(const ValueKey('reader-trackpad')),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(200, bounds.top + 2));
    await tester.pump(kDoubleTapTimeout);
    await tester.tapAt(Offset(200, bounds.bottom - 2));
    await tester.pump(kDoubleTapTimeout);
    expect(find.byTooltip('阅读'), findsNothing);
    await tester.tapAt(bounds.center);
    await tester.pump(kDoubleTapTimeout);
    expect(find.byTooltip('阅读'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: bounds.center);
    await pointer.moveTo(Offset(200, bounds.top + 2));
    await tester.pumpAndSettle();
    expect(find.byTooltip('阅读'), findsNothing);
    tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
        .onRegionCreated!(NormalizedRect(.1, .2, .5, .6));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('hover-test-editor')),
      'Keep draft',
    );
    await pointer.moveTo(Offset(200, bounds.bottom - 2));
    await tester.pumpAndSettle();
    expect(find.byTooltip('阅读'), findsNothing);
    expect(editor.text, 'Keep draft');
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await pointer.removePointer();
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'macOS opening plate follows glass availability without moving Cancel',
    (tester) async {
      final available = CNNativeGlass.available;
      final systemAllows = CNNativeGlass.systemAllowsGlass.value;
      final enabled = ValueNotifier(true);
      final messenger = tester.binding.defaultBinaryMessenger;
      CNNativeGlass.available = true;
      CNNativeGlass.systemAllowsGlass.value = true;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = available;
        CNNativeGlass.systemAllowsGlass.value = systemAllows;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        enabled.dispose();
      });
      var cancellations = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
          builder: (_, child) => ValueListenableBuilder(
            valueListenable: enabled,
            child: child,
            builder: (_, value, child) =>
                CNLiquidGlassScope(enabled: value, child: child!),
          ),
          home: Scaffold(
            body: ReaderOpeningIndicator(
              title: '验收漫画',
              onCancel: () => cancellations++,
              blockBackground: true,
            ),
          ),
        ),
      );
      final material = find.byWidgetPredicate(
        (widget) =>
            widget is AppKitView &&
            widget.viewType == 'comicnotes/glass-backdrop',
      );
      final cancel = find.byKey(const ValueKey('reader-cancel-opening'));
      expect(material, findsOneWidget);
      final bounds = tester.getRect(cancel);
      expect(tester.getRect(material).contains(bounds.center), isTrue);

      enabled.value = false;
      await tester.pump();
      expect(material, findsNothing);
      expect(tester.getRect(cancel), bounds);

      CNNativeGlass.systemAllowsGlass.value = false;
      enabled.value = true;
      await tester.pump();
      expect(material, findsNothing);
      expect(tester.getRect(cancel), bounds);

      CNNativeGlass.systemAllowsGlass.value = true;
      await tester.pump();
      expect(material, findsOneWidget);
      await tester.tap(cancel);
      expect(cancellations, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'macOS reader yields canvas and chrome glass to the active menu or preview',
    (tester) async {
      await _setViewport(tester);
      final toolbarAvailable = CNCompactWindowToolbar.available;
      final glassAvailable = CNNativeGlass.available;
      final systemAllows = CNNativeGlass.systemAllowsGlass.value;
      final enabled = ValueNotifier(true);
      final messenger = tester.binding.defaultBinaryMessenger;
      CNCompactWindowToolbar.available = true;
      CNNativeGlass.available = true;
      CNNativeGlass.systemAllowsGlass.value = true;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNCompactWindowToolbar.available = toolbarAvailable;
        CNNativeGlass.available = glassAvailable;
        CNNativeGlass.systemAllowsGlass.value = systemAllows;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        enabled.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
          builder: (_, child) => ValueListenableBuilder(
            valueListenable: enabled,
            child: child,
            builder: (_, value, child) =>
                CNLiquidGlassScope(enabled: value, child: child!),
          ),
          home: ComicReaderScreen(
            document: _TestDocument(3),
            preferences: const ReaderPreferences(layout: 'continuous'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final canvas = _readerCanvasMaterial();
      final material = find.byWidgetPredicate(
        (widget) =>
            widget is AppKitView &&
            widget.viewType == 'comicnotes/glass-backdrop',
      );
      final share = find.byTooltip('分享');
      expect(canvas, findsOneWidget);
      expect(material, findsOneWidget);
      expect(
        tester.getRect(material).contains(tester.getCenter(share)),
        isTrue,
      );

      await tester.tap(share);
      await tester.pumpAndSettle();
      final shareImage = find.text('分享图片…');
      expect(canvas, findsNothing);
      expect(material, findsOneWidget);
      expect(
        tester.getRect(material).contains(tester.getCenter(shareImage)),
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      final view = find.text('整页预览…');
      await tester.ensureVisible(view);
      expect(canvas, findsOneWidget);
      expect(material, findsOneWidget);
      expect(
        tester.getRect(material).contains(tester.getCenter(share)),
        isTrue,
      );
      await tester.tap(view);
      // The preview awaits an asynchronously decoded image.
      await tester.pump();
      await _decodeVisibleImages(tester);
      await tester.pumpAndSettle();
      final close = find.byTooltip('关闭整页预览');
      expect(canvas, findsNothing);
      expect(material, findsOneWidget);
      expect(
        tester.getRect(material).contains(tester.getCenter(close)),
        isTrue,
      );

      final bounds = tester.getRect(close);
      enabled.value = false;
      await tester.pumpAndSettle();
      expect(material, findsNothing);
      expect(tester.getRect(close), bounds);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(close, findsNothing);
      expect(material, findsNothing);
      enabled.value = true;
      await tester.pumpAndSettle();
      expect(canvas, findsOneWidget);
      expect(material, findsOneWidget);
      expect(
        tester.getRect(material).contains(tester.getCenter(share)),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'macOS fullscreen keeps canvas glass while hiding reader controls glass',
    (tester) async {
      await _setViewport(tester);
      CNCompactWindowToolbar.available = true;
      CNNativeGlass.available = true;
      const channel = MethodChannel('comicnotes/reader-window');
      final methods = <String>[];
      var entered = true;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setReaderBackdrop') return null;
        methods.add(call.method);
        return call.method == 'enterFullscreen' ? entered : true;
      });
      addTearDown(() {
        CNNativeGlass.available = false;
        CNCompactWindowToolbar.available = false;
        messenger
          ..setMockMethodCallHandler(channel, null)
          ..setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: CNLiquidGlassScope(
            enabled: true,
            child: ComicReaderScreen(document: _TestDocument(3)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CNCompactWindowToolbar), findsOneWidget);
      final canvasMaterial = _readerCanvasMaterial();
      final material = find.byWidgetPredicate(
        (widget) =>
            widget is AppKitView &&
            widget.viewType == 'comicnotes/glass-backdrop',
      );
      final slider = find.byType(CNPreviewSlider);
      final initialCanvas = tester.element(canvasMaterial);
      expect(material, findsOneWidget);
      expect(
        tester.getRect(material).contains(tester.getCenter(slider)),
        isTrue,
      );
      await tester.tap(find.byTooltip('全屏沉浸'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('下一页'), findsNothing);
      expect(material, findsNothing);
      expect(tester.element(canvasMaterial), same(initialCanvas));
      final canvas = find.byKey(const ValueKey('reader-trackpad'));
      final bounds = tester.getRect(canvas);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: bounds.center);
      await mouse.moveTo(Offset(200, bounds.top + 2));
      await tester.pumpAndSettle();
      expect(find.byType(CNCompactWindowToolbar), findsOneWidget);
      expect(material, findsOneWidget);
      expect(methods, ['enterFullscreen']);
      await mouse.moveTo(bounds.center);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(CNCompactWindowToolbar), findsNothing);
      expect(material, findsNothing);
      expect(tester.element(canvasMaterial), same(initialCanvas));
      await mouse.removePointer();
      await tester.tapAt(bounds.center);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(CNCompactWindowToolbar), findsOneWidget);
      expect(find.byTooltip('下一页'), findsOneWidget);
      expect(tester.getRect(canvas), bounds);
      expect(methods, ['enterFullscreen']);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(methods, ['enterFullscreen', 'exitFullscreen']);

      entered = false; // The window was already fullscreen outside this reader.
      await tester.tap(find.byTooltip('全屏沉浸'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(methods, [
        'enterFullscreen',
        'exitFullscreen',
        'enterFullscreen',
        'exitFullscreen',
      ]);

      await _choose(tester, '连续滚动');
      expect(material, findsOneWidget);
      expect(tester.getBottomLeft(material).dy, lessThan(80));
      expect(slider, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'reader shares original spread in visual order and saves one selected page',
    (tester) async {
      await _setViewport(tester);
      CNCompactWindowToolbar.available = CNNativeForms.available;
      addTearDown(() => CNCompactWindowToolbar.available = false);
      const sharing = MethodChannel('comicnotes/reader-share');
      const clipboard = MethodChannel('comicnotes/image-clipboard');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final channel in [sharing, clipboard]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      final document = _DelayedDocument(portrait: true)..complete();
      final now = DateTime.utc(2026);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            preferences: const ReaderPreferences(
              direction: 'rightToLeft',
              doublePage: true,
              coverAlone: false,
            ),
            annotations: [
              for (final (index, text) in [
                (0, '右页笔记'),
                (1, '左页笔记'),
                (2, '其他页笔记'),
              ])
                Annotation(
                  id: 'share-note-$index',
                  documentId: document.id,
                  pageId: document.pageAt(index).id,
                  kind: AnnotationKind.pageNote,
                  body: text,
                  createdAt: now,
                  updatedAt: now,
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder pageImage(int index) => find.byWidgetPredicate((widget) {
        if (widget is! Image) return false;
        final provider = widget.image;
        final memory = provider is ResizeImage
            ? provider.imageProvider
            : provider;
        return memory is MemoryImage &&
            identical(memory.bytes, document.bytes[index]);
      });
      for (final index in [0, 1]) {
        final element = tester.element(pageImage(index));
        await tester.runAsync(
          () => precacheImage((element.widget as Image).image, element),
        );
      }
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(pageImage(1)).dx,
        lessThan(tester.getCenter(pageImage(0)).dx),
      );

      Future<MethodCall> share(String action, String target) async {
        final count = calls.length;
        const forms = MethodChannel('comicnotes/forms');
        if (CNNativeForms.available) {
          messenger.setMockMethodCallHandler(forms, (call) async {
            expect(call.method, 'alert');
            final options = ((call.arguments as Map)['actions'] as List)
                .cast<Map>();
            expect(options.map((item) => item['label']), [
              '左页（第 2 页）',
              '右页（第 1 页）',
              '双页合并',
              '取消',
            ]);
            return options.singleWhere((item) => item['label'] == target)['id'];
          });
          addTearDown(() => messenger.setMockMethodCallHandler(forms, null));
        }
        await tester.tap(find.byTooltip('分享'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        if (!CNNativeForms.available) {
          expect(find.text('选择漫画页面'), findsOneWidget);
          await tester.tap(find.text(target));
          await tester.pumpAndSettle();
        }
        for (
          var attempt = 0;
          attempt < 100 && calls.length == count;
          attempt++
        ) {
          await tester.pump(const Duration(milliseconds: 16));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        expect(calls, hasLength(count + 1));
        expect(CNModalActivity.active.value, isFalse);
        return calls.last;
      }

      final shareAnchor = tester.getCenter(find.byTooltip('分享'));
      final merged = await share('分享图片和笔记…', '双页合并');
      expect(merged.method, 'shareImage');
      final args = merged.arguments as Map<Object?, Object?>;
      expect(args['text'], '第 2 页\n左页笔记\n\n第 1 页\n右页笔记');
      expect(args['anchorX'], closeTo(shareAnchor.dx, .5));
      expect(args['anchorY'], closeTo(shareAnchor.dy, .5));
      final spread = img.decodePng(args['png'] as Uint8List)!;
      expect((spread.width, spread.height), (4, 4));
      expect(spread.getPixel(0, 0).r, 10);
      expect(spread.getPixel(2, 0).r, 0);

      final image = await share('分享图片…', '左页（第 2 页）');
      expect(image.method, 'shareImage');
      expect((image.arguments as Map).containsKey('text'), isFalse);

      final saved = await share('存入相册', '右页（第 1 页）');
      expect(saved.method, 'saveToPhotos');
      final right = img.decodePng(
        (saved.arguments as Map)['png'] as Uint8List,
      )!;
      expect((right.width, right.height, right.getPixel(0, 0).r), (2, 4, 0));
      final copied = await share('复制漫画图片', '左页（第 2 页）');
      expect(copied.method, 'writeImage');
      final left = img.decodePng(
        (copied.arguments as Map)['png'] as Uint8List,
      )!;
      expect((left.width, left.height, left.getPixel(0, 0).r), (2, 4, 10));
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.iOS}),
  );

  testWidgets(
    'slow remote page never displays preceding page bytes under new page number',
    (tester) async {
      await _setViewport(tester);
      final book = _DelayedDocument();
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: book)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 20'), findsOneWidget);
      final slider = tester.widget<CNPreviewSlider>(
        find.byType(CNPreviewSlider),
      );
      slider.onChangeEnd!(10);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      // Read for page 11 is still pending; a previous page must not masquerade
      // as its artwork. Image bytes, not just the label, are the assertion.
      final pageView = find.byType(PageView);
      final displayed = tester
          .widgetList<Image>(
            find.descendant(of: pageView, matching: find.byType(Image)),
          )
          .where((image) {
            final provider = image.image;
            final memory = provider is ResizeImage
                ? provider.imageProvider
                : provider;
            return memory is MemoryImage &&
                identical(memory.bytes, book.bytes[1]);
          });
      expect(displayed, isEmpty);
      book.complete();
      await tester.pumpAndSettle();
      expect(find.text('11 / 20'), findsOneWidget);
      final images = tester.widgetList<Image>(
        find.descendant(
          of: find.byType(PageView),
          matching: find.byType(Image),
        ),
      );
      expect(
        images.any((image) {
          final provider = image.image;
          final memory = provider is ResizeImage
              ? provider.imageProvider
              : provider;
          return memory is MemoryImage &&
              identical(memory.bytes, book.bytes[10]);
        }),
        isTrue,
      );
    },
  );
  testWidgets(
    'oversized previews reuse small images without retaining encoded image keys',
    (tester) async {
      await _setViewport(tester);
      final book = _OversizedPreviewDocument();
      addTearDown(() {
        imageCache.clear();
        imageCache.clearLiveImages();
      });
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: book)),
      );
      await tester.pumpAndSettle();
      final key = await readerImageProvider(
        book.oversized,
        width: 280,
      ).obtainKey(ImageConfiguration.empty);
      Future<void> preview(int page) async {
        tester
            .widget<CNPreviewSlider>(find.byType(CNPreviewSlider))
            .onPreview(page.toDouble());
        await tester.pump(const Duration(milliseconds: 40));
        await _awaitProgressPreview(tester, page);
        expect(imageCache.containsKey(key), isFalse);
        final image = tester
            .widget<RawImage>(find.byKey(ValueKey('reader-preview-$page')))
            .image!;
        expect(image.width * image.height * 4, lessThanOrEqualTo(403200));
      }

      await preview(20);
      await preview(21);
      tester
          .widget<CNPreviewSlider>(find.byType(CNPreviewSlider))
          .onPreview(null);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-preview-21')), findsNothing);
      expect(imageCache.containsKey(key), isFalse);

      await preview(20);
      expect(book.readPages.where((page) => page == 20), hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(find.byType(CNPreviewSlider), findsNothing);
      expect(find.byKey(const ValueKey('reader-preview-20')), findsNothing);
      expect(imageCache.containsKey(key), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'progress preview follows a new target before the previous slow read finishes',
    (tester) async {
      await _setViewport(tester);
      final book = _SlowPreviewDocument();
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: book)),
      );
      await tester.pumpAndSettle();
      final slider = tester.widget<CNPreviewSlider>(
        find.byType(CNPreviewSlider),
      );
      slider.onPreview(20);
      await tester.pump(const Duration(milliseconds: 40));
      expect(book.readPages, contains(20));
      expect(book.slow.isCompleted, isFalse);
      slider.onPreview(80);
      await tester.pump(const Duration(milliseconds: 40));
      expect(book.readPages, contains(80));
      await _awaitProgressPreview(tester, 80);
      expect(book.slow.isCompleted, isFalse);
      book.slow.complete(_TestDocument._png);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-preview-80')), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-preview-20')), findsNothing);

      slider.onPreview(null);
      await tester.pump();
      slider.onPreview(80);
      // A cached result is visible on the first frame, without the cold timer.
      await tester.pump();
      expect(find.byKey(const ValueKey('reader-preview-80')), findsOneWidget);
      expect(book.readPages.where((page) => page == 80), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'progress preview reads target without committing until release',
    (tester) async {
      await _setViewport(tester);
      final book = _TestDocument(5);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(document: book, onPageChanged: changed.add),
        ),
      );
      await tester.pumpAndSettle();
      var slider = tester.widget<CNPreviewSlider>(find.byType(CNPreviewSlider));
      slider.onPreview(3);
      await tester.pump(const Duration(milliseconds: 40));
      await _awaitProgressPreview(tester, 3);
      expect(find.text('第 4 / 5 页'), findsOneWidget);
      expect(book.readPages, contains(3));
      expect(changed, isEmpty);
      expect(find.text('1 / 5'), findsOneWidget);
      slider.onPreview(null);
      await tester.pumpAndSettle();
      expect(find.text('第 4 / 5 页'), findsNothing);
      slider.onChanged!(2);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      await _awaitProgressPreview(tester, 2);
      await tester.pumpAndSettle();
      expect(changed, isEmpty);
      slider = tester.widget<CNPreviewSlider>(find.byType(CNPreviewSlider));
      slider.onChangeEnd!(2);
      await tester.pumpAndSettle();
      expect(changed, [2]);
      expect(find.text('第 3 / 5 页'), findsNothing);
      expect(find.text('3 / 5'), findsOneWidget);
    },
  );

  testWidgets(
    'right-to-left progress previews and seeks from right to left',
    (tester) async {
      await _setViewport(tester);
      final available = CNNativeGlass.available;
      CNNativeGlass.available = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = available;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: CNLiquidGlassScope(
            enabled: true,
            child: ComicReaderScreen(
              document: _TestDocument(5),
              initialPage: 2,
              preferences: const ReaderPreferences(direction: 'rightToLeft'),
              onPageChanged: changed.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final slider = find.byType(CNPreviewSlider);
      final track = tester.getRect(slider);
      final right = Offset(track.right - 12, track.center.dy);
      final left = Offset(track.left + 12, track.center.dy);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(right);
      await tester.pump();
      final first = find.text('第 1 / 5 页');
      expect(first, findsOneWidget);
      expect(tester.getCenter(first).dx, greaterThan(track.center.dx));

      await pointer.moveTo(left);
      await tester.pump();
      final last = find.text('第 5 / 5 页');
      expect(last, findsOneWidget);
      expect(tester.getCenter(last).dx, lessThan(track.center.dx));
      expect(changed, isEmpty);
      expect(find.text('3 / 5'), findsOneWidget);

      await pointer.down(track.center);
      await tester.pump(const Duration(milliseconds: 160));
      await pointer.moveTo(left);
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.getRect(slider), track);
      expect(last, findsOneWidget);
      expect(changed, isEmpty);
      await pointer.up();
      await pointer.removePointer();
      await tester.pumpAndSettle();
      expect(changed, [4]);
      expect(find.text('5 / 5'), findsOneWidget);

      await tester.tapAt(right);
      await tester.pumpAndSettle();
      expect(changed, [4, 0]);
      expect(find.text('1 / 5'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.iOS}),
  );

  testWidgets(
    'macOS double-page drag keeps its track and moves between page ticks',
    (tester) async {
      await _setViewport(tester);
      final available = CNNativeGlass.available;
      CNNativeGlass.available = true;
      addTearDown(() => CNNativeGlass.available = available);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(192, portrait: true),
            initialPage: 91,
            preferences: const ReaderPreferences(
              doublePage: true,
              direction: 'rightToLeft',
            ),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final slider = find.byType(CNPreviewSlider);
      final track = tester.getRect(slider);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: track.center);
      await pointer.down(track.center);
      await pointer.moveBy(const Offset(-20.35, 0));
      await tester.pump();
      await pointer.moveBy(const Offset(-8.15, 0));
      await tester.pump(const Duration(milliseconds: 180));
      final duringDrag = tester.widget<CNPreviewSlider>(slider);
      expect(tester.getRect(slider), track);
      expect(duringDrag.value, isNot(duringDrag.value.roundToDouble()));
      expect(duringDrag.divisions, isNull);
      expect(changed, isEmpty);
      await pointer.up();
      await pointer.removePointer();
      await tester.pumpAndSettle();
      expect(changed.single, duringDrag.value.round());
      expect(tester.getRect(slider), track);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('toolbar brightness dims only the page and can be reset', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(2);
    ReaderPreferences? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onPreferencesChanged: (value) => saved = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dimmer = find.byKey(const ValueKey('reader-dimming'));
    final foreground = tester
        .widget<AppBar>(find.byType(AppBar))
        .foregroundColor;
    expect(dimmer, findsNothing);

    await tester.tap(find.byTooltip('画面'));
    await tester.pumpAndSettle();
    final percent = find.byKey(const ValueKey('reader-brightness-value'));
    expect(tester.widget<Text>(percent).data, '100%');
    tester.widget<Slider>(find.byType(Slider)).onChanged!(.55);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(percent).data, '55%');
    expect(saved!.brightness, .55);
    expect(tester.widget<ColoredBox>(dimmer).color.a, closeTo(.45, .001));
    expect(
      tester.widget<AppBar>(find.byType(AppBar)).foregroundColor,
      foreground,
    );

    await tester.tap(find.text('恢复 100%'));
    await tester.pumpAndSettle();
    expect(dimmer, findsNothing);
    expect(saved!.brightness, 1);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    expect(document.readPages.where((page) => page == 0), hasLength(1));
  });

  testWidgets('page tone changes live and is saved without moving the reader', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(3);
    ReaderPreferences? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          initialPage: 1,
          onPreferencesChanged: (value) => saved = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final initialReads = document.readPages.where((page) => page == 1).length;
    await tester.tap(find.byTooltip('画面'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '暖纸'));
    await tester.pumpAndSettle();
    final page = find.ancestor(
      of: find.byType(Image),
      matching: find.byType(ColorFiltered),
    );
    final paper = tester.widgetList<ColorFiltered>(page).first.colorFilter;
    expect(saved!.tone, ReaderTone.paper);
    await tester.tap(find.widgetWithText(ChoiceChip, '仿 Kindle'));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<ColorFiltered>(page).first.colorFilter,
      isNot(paper),
    );
    expect(ReaderPreferences.fromJson(saved!.toJson()).tone, ReaderTone.kindle);
    await tester.tap(find.widgetWithText(ChoiceChip, '原色'));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(saved!.tone, ReaderTone.original);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    expect(
      document.readPages.where((page) => page == 1),
      hasLength(initialReads),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reader controls follow brightness without changing artwork', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(2);
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: ComicReaderScreen(document: document),
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.backgroundColor, Colors.transparent);
      final ink = bar.foregroundColor!.computeLuminance();
      expect(
        ink,
        brightness == Brightness.light ? lessThan(.1) : greaterThan(.8),
      );
      expect(find.byTooltip('阅读'), findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      expect(tester.takeException(), isNull);
    }
    expect(document.readPages.where((page) => page == 0).length, 1);
  });

  testWidgets('double page mode keeps the cover alone and pairs later pages', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4, portrait: true);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();

    await _choose(tester, '双页');
    expect(find.text('1 / 4'), findsOneWidget);

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 4'), findsOneWidget);
    expect(document.readPages, containsAll([0, 1, 2]));
  });

  testWidgets('right-to-left mode reverses visual pages and next control', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4, portrait: true);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();

    await _choose(tester, '双页');
    await _choose(tester, '从右向左');

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 4'), findsOneWidget);
  });

  testWidgets('supports vertical paging and toggling wide page split', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(3);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();
    await _choose(tester, '垂直翻页');

    await tester.drag(find.byType(PageView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    await _choose(tester, '宽页分半阅读');
    expect(find.text('2a / 3'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2b / 3'), findsOneWidget);
  });

  testWidgets(
    'continuous reading locks scroll during return and selection then resumes',
    (tester) async {
      await _setViewport(tester);
      var selections = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(androidTablet: true),
          home: ComicReaderScreen(
            document: _TestDocument(5, portrait: true),
            preferences: const ReaderPreferences(layout: 'continuous'),
            onReturnHome: () => fail('A short pull must not leave the reader'),
            onRegionCreated: (_, _, _) async {
              selections++;
              return null;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final list = find.byType(ListView);
      final controller = tester.widget<ListView>(list).controller!;
      final start = tester.getCenter(list);
      final pull = await tester.startGesture(start);
      await pull.moveBy(const Offset(48, 0));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('reader-return-progress')),
        findsOneWidget,
      );
      await pull.moveBy(const Offset(0, -30));
      await pull.moveBy(const Offset(0, -15));
      await tester.pump();
      expect(controller.offset, 0);
      await pull.up();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择区域添加批注'));
      await tester.pumpAndSettle();
      await tester.dragFrom(start, const Offset(100, -220));
      await tester.pumpAndSettle();
      expect(selections, 1);
      expect(controller.offset, 0);
      expect(find.byTooltip('退出批注模式'), findsNothing);
      await tester.dragFrom(start, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('supports a lazy vertical continuous stream', (tester) async {
    await _setViewport(tester);
    final document = _TestDocument(5);
    var currentPage = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onPageChanged: (page) => currentPage = page,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _choose(tester, '连续滚动');

    expect(find.byType(ListView), findsOneWidget);
    expect(document.readPages, contains(0));
    await tester.drag(find.byType(ListView), const Offset(0, -480));
    await tester.pumpAndSettle();
    expect(currentPage, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(currentPage, 4);
  });

  for (final layout in ['horizontal', 'vertical']) {
    testWidgets(
      'desktop wheel pages with a threshold and debounce in $layout',
      (tester) async {
        await _setViewport(tester);
        final changed = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _TestDocument(5, portrait: true),
              initialPage: 1,
              preferences: ReaderPreferences(
                layout: layout,
                direction: 'rightToLeft',
                turnEffect: 'none',
              ),
              onPageChanged: changed.add,
            ),
          ),
        );
        await _decodeVisibleImages(tester);
        await tester.pumpAndSettle();
        final viewport = find.byKey(const ValueKey('reader-trackpad'));
        final transform = tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!;

        Future<void> wheel(Offset delta, int milliseconds) async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              kind: PointerDeviceKind.mouse,
              position: tester.getCenter(viewport),
              scrollDelta: delta,
              timeStamp: Duration(milliseconds: milliseconds),
            ),
          );
          await tester.pumpAndSettle();
        }

        await wheel(const Offset(0, 10), 100);
        expect(changed, isEmpty);
        await wheel(const Offset(0, 25), 120);
        await wheel(const Offset(0, 80), 145);
        expect(changed, [2]);
        await wheel(const Offset(0, -45), 345);
        expect(changed, [2, 1]);
        expect(transform.value.getMaxScaleOnAxis(), 1);

        await wheel(const Offset(-45, 0), 540);
        expect(changed, layout == 'horizontal' ? [2, 1, 2] : [2, 1]);
        final changesBeforeZoom = changed.length;
        transform.value = Matrix4.diagonal3Values(2, 2, 1);
        await tester.pumpAndSettle();
        // Even when a single event zooms all the way out, it must not turn.
        await wheel(const Offset(0, 500), 800);
        expect(transform.value.getMaxScaleOnAxis(), closeTo(1, .0001));
        expect(changed, hasLength(changesBeforeZoom));
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }

  testWidgets(
    'desktop wheel still scrolls in the continuous layout',
    (tester) async {
      await _setViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(5, portrait: true),
            preferences: const ReaderPreferences(layout: 'continuous'),
          ),
        ),
      );
      await _decodeVisibleImages(tester);
      await tester.pumpAndSettle();
      final list = find.byType(ListView);
      final scroll = tester.widget<ListView>(list).controller!;
      expect(scroll.offset, 0);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(list),
          scrollDelta: const Offset(0, 270),
        ),
      );
      await tester.pumpAndSettle();
      expect(scroll.offset, 270);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('splits a wide page into two reading steps', (tester) async {
    await _setViewport(tester);
    final document = _TestDocument(3);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();
    await _choose(tester, '宽页分半阅读');
    await tester.pumpAndSettle();

    expect(find.text('1a / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('1b / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2a / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(find.text('1b / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(find.text('1a / 3'), findsOneWidget);
  });

  for (final (direction, nextOnLeft) in [
    ('leftToRight', false),
    ('rightToLeft', true),
  ]) {
    testWidgets('tap turn zones follow $direction', (tester) async {
      await _setViewport(tester);
      final changed = <int>[];
      final document = _TestDocument(5);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 2,
            preferences: ReaderPreferences(direction: direction),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final y = bounds.center.dy;
      final next = nextOnLeft ? bounds.left + 30 : bounds.right - 30;
      final previous = nextOnLeft ? bounds.right - 30 : bounds.left + 30;

      await tester.tapAt(Offset(next, y));
      await tester.pumpAndSettle();
      expect(changed.last, 3);
      expect(find.text('4 / 5'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(Offset(previous, y));
      await tester.pumpAndSettle();
      expect(changed.last, 2);
      expect(find.text('3 / 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'iPad side taps turn whole spreads and stay disabled while zoomed',
    (tester) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(8, portrait: true),
            initialPage: 1,
            preferences: const ReaderPreferences(
              doublePage: true,
              direction: 'rightToLeft',
            ),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      expect(find.text('2-3 / 8'), findsOneWidget);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final left = Offset(bounds.left + 30, bounds.center.dy);
      final right = Offset(bounds.right - 30, bounds.center.dy);

      await tester.tapAt(left);
      await tester.pumpAndSettle();
      expect(changed.last, 3);
      expect(find.text('4-5 / 8'), findsOneWidget);
      await tester.tapAt(right);
      await tester.pumpAndSettle();
      expect(changed.last, 1);

      await tester.tapAt(bounds.center);
      await tester.pump(kDoubleTapMinTime);
      await tester.tapAt(bounds.center);
      await tester.pumpAndSettle();
      await tester.tapAt(left);
      await tester.pumpAndSettle();
      expect(changed, [3, 1]);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final (effect, previewKey) in [
    ('curl', 'reader-page-curl'),
    ('slide', 'reader-drag-page-slide'),
  ]) {
    testWidgets('long-press drag previews and commits a $effect turn', (
      tester,
    ) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            preferences: ReaderPreferences(turnEffect: effect),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final drag = await tester.startGesture(
        Offset(bounds.left + 120, bounds.center.dy),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 40));
      await drag.moveBy(const Offset(-300, 0));
      await tester.pump();
      expect(find.byKey(ValueKey(previewKey)), findsOneWidget);
      expect(changed, isEmpty);
      await drag.up();
      await tester.pumpAndSettle();
      expect(changed, [1]);
      expect(find.text('2 / 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'plain drag previews a curl turn without waiting for long press',
    (tester) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            preferences: const ReaderPreferences(turnEffect: 'curl'),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final drag = await tester.startGesture(
        Offset(bounds.left + 120, bounds.center.dy),
      );
      await drag.moveBy(const Offset(-150, 0));
      await drag.moveBy(const Offset(-150, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey('reader-page-curl')), findsOneWidget);
      expect(changed, isEmpty);
      await drag.up();
      await tester.pumpAndSettle();
      expect(changed, [1]);
      expect(find.text('2 / 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'mouse drag from centre continuously updates the frozen outgoing sheet',
    (tester) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TurnColourDocument(),
            preferences: const ReaderPreferences(
              direction: 'leftToRight',
              turnEffect: 'curl',
            ),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.down(bounds.center);
      await tester.pump(const Duration(milliseconds: 10));
      await pointer.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 16));
      final first = tester.widget<ReaderPageCurl>(
        find.byKey(const ValueKey('reader-page-curl')),
      );
      final progress = first.progress.value;
      final outgoing = first.outgoing;
      expect(outgoing.sourcePages, [0]);
      await pointer.moveBy(const Offset(-160, 0));
      await tester.pump(const Duration(milliseconds: 16));
      final next = tester.widget<ReaderPageCurl>(
        find.byKey(const ValueKey('reader-page-curl')),
      );
      expect(next.progress.value, greaterThan(progress));
      expect(next.outgoing, same(outgoing));
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        closeTo(1, .01),
      );
      expect(
        changed,
        isEmpty,
        reason: 'revealing the destination is not a reading-progress commit',
      );
      final pixels = await tester.runAsync(
        () => outgoing.images.single.toByteData(),
      );
      expect(pixels, isNotNull);
      expect(
        pixels!.getUint8(0),
        greaterThan(200),
      ); // original red, NOT next blue
      expect(pixels.getUint8(2), lessThan(50));
      await pointer.up();
      await tester.pumpAndSettle();
      expect(changed, [1]);
      expect(find.text('2 / 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'cancelled direct drag restores the original viewport without progress writes',
    (tester) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TurnColourDocument(),
            preferences: const ReaderPreferences(turnEffect: 'curl'),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final pointer = await tester.startGesture(
        bounds.center,
        kind: PointerDeviceKind.mouse,
      );
      await pointer.moveBy(const Offset(-220, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey('reader-page-curl')), findsOneWidget);
      await pointer.cancel();
      await tester.pumpAndSettle();
      expect(changed, isEmpty);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        closeTo(0, .01),
      );
      expect(find.text('1 / 4'), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-page-curl')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final effect in ['none', 'curl']) {
    testWidgets(
      'direct drag pauses reading until cancellation or commit ($effect)',
      (tester) async {
        await _setViewport(tester);
        final paused = <bool>[];
        final changed = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _TurnColourDocument(),
              preferences: ReaderPreferences(
                direction: 'leftToRight',
                turnEffect: effect,
              ),
              onReadingPausedChanged: paused.add,
              onPageFrameReady: (_) {},
              onPageChanged: changed.add,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _decodeVisibleImages(tester);
        await tester.pumpAndSettle();
        expect(paused.lastOrNull, isFalse);
        paused.clear();
        final start = tester.getCenter(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        Future<TestGesture> beginDrag() async {
          final drag = await tester.startGesture(start);
          await drag.moveBy(const Offset(-260, 0));
          return drag;
        }

        final cancelled = await beginDrag();
        expect(paused, [true], reason: 'pause at input, before the next frame');
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.byKey(const ValueKey('reader-page-curl')),
          effect == 'curl' ? findsOneWidget : findsNothing,
        );
        await cancelled.cancel();
        await tester.pumpAndSettle();
        expect(paused, [true, false]);
        expect(changed, isEmpty);

        final returning = await beginDrag();
        await tester.pump(const Duration(milliseconds: 16));
        await returning.cancel();
        final takeover = await beginDrag();
        expect(paused, [true, false, true]);
        await tester.pump(const Duration(milliseconds: 16));
        expect(paused, [true, false, true]);
        await takeover.up();
        await tester.pumpAndSettle();
        await _decodeVisibleImages(tester);
        await tester.pumpAndSettle();
        expect(changed, [1]);
        expect(paused, [true, false, true, false]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'large excursion then return to origin cancels instead of using stale distance',
    (tester) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TurnColourDocument(),
            preferences: const ReaderPreferences(turnEffect: 'curl'),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      final start = tester.getCenter(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final pointer = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await pointer.moveTo(start + const Offset(-250, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await pointer.moveTo(start + const Offset(-2, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await pointer.up();
      await tester.pumpAndSettle();
      expect(changed, isEmpty);
      expect(find.text('1 / 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (direction, layout, delta) in [
    ('leftToRight', 'horizontal', const Offset(-220, 0)),
    ('rightToLeft', 'horizontal', const Offset(220, 0)),
    ('rightToLeft', 'vertical', const Offset(0, -220)),
  ]) {
    testWidgets('direct touch drag commits once: $direction/$layout', (
      tester,
    ) async {
      await _setViewport(tester);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TurnColourDocument(),
            preferences: ReaderPreferences(
              turnEffect: 'curl',
              direction: direction,
              layout: layout,
            ),
            onPageChanged: changed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _decodeVisibleImages(tester);
      final pointer = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('reader-trackpad'))),
      );
      await pointer.moveBy(delta / 2);
      await tester.pump(const Duration(milliseconds: 16));
      await pointer.moveBy(delta / 2);
      await tester.pump(const Duration(milliseconds: 16));
      expect(changed, isEmpty);
      await pointer.up();
      await tester.pumpAndSettle();
      expect(changed, [1]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('direct drag respects both halves of a wide page', (
    tester,
  ) async {
    await _setViewport(tester);
    final changed = <int>[];
    final positions = <(int, bool, int?)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(3),
          preferences: const ReaderPreferences(
            direction: 'leftToRight',
            turnEffect: 'curl',
            splitWide: true,
          ),
          onPageChanged: changed.add,
          onReadingPositionChanged: (page, completed, half) =>
              positions.add((page, completed, half)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1a / 3'), findsOneWidget);
    expect(positions, [(0, false, 0)]);
    final start = tester.getCenter(
      find.byKey(const ValueKey('reader-trackpad')),
    );
    var pointer = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await pointer.moveBy(const Offset(-250, 0));
    await tester.pump(const Duration(milliseconds: 16));
    expect(positions, [(0, false, 0)]);
    await pointer.cancel();
    await tester.pumpAndSettle();
    expect(find.text('1a / 3'), findsOneWidget);
    expect(positions, [(0, false, 0)]);

    pointer = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    await pointer.moveBy(const Offset(-250, 0));
    await tester.pump(const Duration(milliseconds: 16));
    expect(positions, [(0, false, 0)]);
    await pointer.up();
    await tester.pumpAndSettle();
    expect(find.text('1b / 3'), findsOneWidget);
    expect(changed, isEmpty);
    expect(positions, [(0, false, 0), (0, false, 1)]);
    pointer = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    await pointer.moveBy(const Offset(-250, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await pointer.up();
    await tester.pumpAndSettle();
    expect(changed, [1]);
    expect(positions, [(0, false, 0), (0, false, 1), (1, false, 0)]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'hides annotation action when no annotation callbacks are provided',
    (tester) async {
      await _setViewport(tester);
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: _TestDocument(3))),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('添加笔记'), findsNothing);
      expect(find.byTooltip('选择区域添加批注'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'phone menu omits unsupported annotation actions',
    (tester) async {
      await _setViewport(tester);
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(androidTablet: true),
          home: ComicReaderScreen(
            document: _TestDocument(3),
            onTranslate: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多阅读操作'));
      await tester.pumpAndSettle();
      expect(find.text('日文阅读辅助…'), findsOneWidget);
      expect(find.text('笔记与书签…'), findsNothing);
      expect(find.text('选择区域添加批注'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}

Future<void> _awaitProgressPreview(WidgetTester tester, int page) async {
  final preview = find.byKey(ValueKey('reader-preview-$page'));
  // ui.Codec completes outside the fake clock; wait for the actual decoded
  // thumbnail rather than settling an indeterminate progress indicator.
  for (
    var attempt = 0;
    attempt < 100 && preview.evaluate().isEmpty;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(preview, findsOneWidget);
  await tester.pumpAndSettle();
}

Future<void> _decodeVisibleImages(WidgetTester tester) async {
  // Image decoding runs in the engine, outside the fake test clock. In
  // particular Image.memory -> split-page rendering reuses a resized provider;
  // settling an indeterminate loading spinner does not await its decoded frame.
  // Await the actual visible providers in real async time before changing layout.
  final images = tester.elementList(find.byType(Image)).toList();
  await tester.runAsync(() async {
    for (final element in images) {
      Object? failure;
      await precacheImage(
        (element.widget as Image).image,
        element,
        onError: (error, _) => failure = error,
      ).timeout(const Duration(seconds: 5));
      if (failure != null)
        throw StateError('Fixture image decode failed: $failure');
    }
  });
  await tester.pump();
}

Future<void> _choose(WidgetTester tester, String label) async {
  await _decodeVisibleImages(tester);
  await tester.tap(find.byTooltip('阅读'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label), warnIfMissed: false);
  await tester.pumpAndSettle();
  await tester.tap(find.text('完成'));
  await tester.pumpAndSettle();
}

Future<void> _captureAction(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('添加笔记'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

bool _isReaderCanvasMaterial(Widget widget) => switch (widget) {
  ColoredBox(:final color, :final key) =>
    key == const ValueKey('reader-canvas-glass') && color.a < 1,
  UiKitView(:final creationParams) =>
    creationParams is Map && creationParams['radius'] == 0,
  _ => false,
};

Finder _readerCanvasMaterial() => find.descendant(
  of: find.byKey(const ValueKey('reader-canvas-glass')),
  matching: find.byWidgetPredicate(_isReaderCanvasMaterial),
  matchRoot: true,
);

Future<void> _setViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _TestDocument implements ComicDocument {
  _TestDocument(int count, {this.pageFailure, this.portrait = false})
    : pages = List.generate(
        count,
        (index) => ComicPage(
          id: PageId('page-${index + 1}'),
          index: index,
          name: 'page${index + 1}.png',
          size: 68,
          locator: SourcePageLocator(
            entryName: 'page${index + 1}.png',
            entryOccurrence: 0,
            archiveOrder: index,
            uncompressedSize: 68,
            crc32: 0,
          ),
        ),
      );

  static final _png = Uint8List.fromList(
    img.encodePng(img.Image(width: 4, height: 2)),
  );
  static final _portraitPng = Uint8List.fromList(
    img.encodePng(img.Image(width: 2, height: 4)),
  );
  final bool portrait;
  final List<int> readPages = [];
  final SourceException? pageFailure;

  @override
  DocumentId get id => const DocumentId('memory-document');

  @override
  String get fingerprint => 'memory-fingerprint';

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
  int get pageCount => pages.length;

  @override
  ComicPage pageAt(int index) => pages[index];

  @override
  final List<ComicPage> pages;

  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    if (pageFailure case final error? when index != 0) throw error;
    return portrait ? _portraitPng : _png;
  }

  @override
  void close() {}
}

class _OversizedPreviewDocument extends _TestDocument {
  _OversizedPreviewDocument() : super(40, portrait: true);

  // Valid image plus padding, just beyond the 32 MiB page cache budget.
  final oversized = Uint8List(32 * 1024 * 1024 + 1)
    ..setAll(0, _TestDocument._portraitPng);

  @override
  Future<Uint8List> readPage(int index) async {
    if (index == 20 || index == 21) {
      readPages.add(index);
      return oversized;
    }
    return super.readPage(index);
  }
}

class _SlowPreviewDocument extends _TestDocument {
  _SlowPreviewDocument() : super(100);
  final slow = Completer<Uint8List>();

  @override
  Future<Uint8List> readPage(int index) {
    if (index == 20) {
      readPages.add(index);
      return slow.future;
    }
    return super.readPage(index);
  }
}

class _CountingMetadataDocument extends _TestDocument {
  _CountingMetadataDocument(super.count);

  int pageLookups = 0;

  @override
  ComicPage pageAt(int index) {
    pageLookups++;
    return super.pageAt(index);
  }
}

class _ChapterDocument extends _TestDocument implements ComicInfoDocument {
  _ChapterDocument() : super(4);

  @override
  ComicInfo get embeddedComicInfo => const ComicInfo(
    chapters: [
      ComicChapter(title: '第一话', pageIndex: 0),
      ComicChapter(title: '第二话', pageIndex: 2),
    ],
  );
}

class _DeferredChapterDocument extends _TestDocument
    implements ComicInfoDocument, DeferredComicInfoDocument {
  _DeferredChapterDocument() : super(4);

  final metadata = Completer<ComicInfo?>();
  final retryMetadata = Completer<ComicInfo?>();
  int retries = 0;

  @override
  ComicInfo? embeddedComicInfo;

  @override
  bool get hasDeferredComicInfo => true;

  @override
  Future<ComicInfo?> loadComicInfo() async =>
      (await loadComicInfoResult()).info;

  @override
  Future<ComicInfoLoadResult> loadComicInfoResult({bool retry = false}) async {
    if (retry) retries++;
    try {
      final info = await (retry ? retryMetadata : metadata).future;
      embeddedComicInfo = info ?? embeddedComicInfo;
      return (
        info: embeddedComicInfo,
        status: info == null
            ? ComicInfoLoadStatus.absent
            : ComicInfoLoadStatus.loaded,
      );
    } on SourceException {
      return (info: embeddedComicInfo, status: ComicInfoLoadStatus.failed);
    }
  }
}

const _chapterLookupError = SourceException(
  kind: SourceErrorKind.timeout,
  message: 'Test chapter lookup timed out',
  retryable: true,
);

class _DelayedDocument extends _TestDocument {
  _DelayedDocument({bool portrait = false})
    : bytes = List.generate(
        20,
        (i) => Uint8List.fromList(
          img.encodePng(
            img.Image(width: portrait ? 2 : 4, height: portrait ? 4 : 2)
              ..setPixelRgb(0, 0, i * 10, 0, 0),
          ),
        ),
      ),
      super(20);
  final List<Uint8List> bytes;
  final ready = Completer<void>();
  void complete() => ready.complete();
  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    if (index >= 2) await ready.future;
    return bytes[index];
  }
}

class _PendingReadAheadDocument extends _TestDocument {
  _PendingReadAheadDocument() : super(20);

  final ready = Completer<void>();
  int closeCount = 0;

  @override
  Future<Uint8List> readPage(int index) async {
    final bytes = await super.readPage(index);
    if (index == 1) await ready.future;
    return bytes;
  }

  @override
  void close() => closeCount++;
}

class _FailingCloseDocument extends _TestDocument {
  _FailingCloseDocument({required this.asynchronous}) : super(2);

  final bool asynchronous;
  int closeCount = 0;

  @override
  Future<void> close() {
    closeCount++;
    final error = StateError('Synthetic source close failure');
    if (asynchronous) return Future<void>.error(error);
    throw error;
  }
}

class _TallVolumeDocument extends _TestDocument {
  _TallVolumeDocument() : super(1);

  final _bytes = Uint8List.fromList(
    img.encodePng(img.Image(width: 20, height: 100)),
  );

  @override
  Future<Uint8List> readPage(int index) async => _bytes;
}

/// Visually distinguish departing and destination pages in frame regressions.
class _TurnColourDocument extends _TestDocument {
  _TurnColourDocument() : super(4, portrait: true);
  final _images = List<Uint8List>.generate(4, (page) {
    final image = img.Image(width: 24, height: 40);
    for (var y = 0; y < 40; y++) {
      for (var x = 0; x < 24; x++) {
        image.setPixelRgb(x, y, page == 0 ? 230 : 20, 20, page == 0 ? 20 : 230);
      }
    }
    return Uint8List.fromList(img.encodePng(image));
  });
  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    return _images[index];
  }
}
