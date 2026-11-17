import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

void main() {
  testWidgets('translation stays absent when the host has not enabled it', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await _settle(tester);
    expect(find.byTooltip('翻译'), findsNothing);
    expect(document.reads, [0]);
    await tester.tap(find.byTooltip('阅读'));
    await tester.pumpAndSettle();
    expect(find.text('日文阅读辅助…'), findsNothing);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'reading aid does not add primary controls or start work on open',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      final requests = <ReaderTranslationRequest>[];
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: document)),
      );
      await _settle(tester);
      List<String?> toolbarLabels() => tester
          .widgetList<Tooltip>(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(Tooltip),
            ),
          )
          .map((tooltip) => tooltip.message)
          .toList();
      final originalToolbar = toolbarLabels();
      expect(originalToolbar, contains('阅读'));
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onTranslate: (request) async => requests.add(request),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(toolbarLabels(), originalToolbar);
      expect(find.byTooltip('翻译'), findsNothing);
      expect(find.text('日文阅读辅助…'), findsNothing);
      await _openTools(tester);
      expect(find.text('框选翻译'), findsOneWidget);
      expect(find.text('翻译当前页（原始整页）'), findsOneWidget);
      expect(requests, isEmpty);
      expect(document.reads, [0]);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      expect(toolbarLabels(), originalToolbar);
      expect(document.reads, [0]);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explicit page request reuses bytes and reveals a transient box',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      final done = Completer<void>();
      ReaderTranslationRequest? request;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onTranslate: (value) {
              request = value;
              return done.future;
            },
          ),
        ),
      );
      await _settle(tester);
      expect(request, isNull);
      expect(find.byTooltip('翻译'), findsNothing);
      expect(find.byIcon(Icons.translate), findsNothing);
      expect(find.text('日文阅读辅助…'), findsNothing);
      await _select(tester, '翻译当前页（原始整页）');
      final captured = request!;
      expect(captured.documentId, document.id);
      expect(captured.pageId, const PageId('translation-page-0'));
      expect(captured.pageIndex, 0);
      expect(captured.wholePage, isTrue);
      expect(captured.region, NormalizedRect(0, 0, 1, 1));
      expect(captured.isCurrent(), isTrue);
      expect(await captured.readPage(), same(document.bytes));
      expect(await captured.readPage(), same(document.bytes));
      expect(document.reads, [0]);
      await captured.revealRegion(NormalizedRect(.2, .1, .6, .4));
      await tester.pump();
      final marker = find.byKey(const ValueKey('source-region-highlight'));
      expect(marker, findsOneWidget);
      expect(tester.widget<Semantics>(marker).properties.label, '翻译来源选区');
      done.complete();
      await tester.pump();
      expect(captured.isCurrent(), isFalse);
      await tester.pump(const Duration(seconds: 5));
      expect(marker, findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  for (final rtl in [false, true]) {
    testWidgets('spread page is explicitly picked (${rtl ? 'RTL' : 'LTR'})', (
      tester,
    ) async {
      _viewport(tester);
      final document = _TranslationDocument(2);
      final requests = <ReaderTranslationRequest>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            preferences: ReaderPreferences(
              doublePage: true,
              coverAlone: false,
              direction: rtl ? 'rightToLeft' : 'leftToRight',
            ),
            onTranslate: (value) async => requests.add(value),
          ),
        ),
      );
      await _settle(tester);
      await _select(tester, '翻译当前页（原始整页）');
      expect(requests, isEmpty);
      expect(find.text('点按要翻译的那一页 · 识别原始整页'), findsOneWidget);
      final canvas = find.byType(AnnotationCanvas).at(1);
      tester.widget<AnnotationCanvas>(canvas).onPointTapped!(
        tester.getCenter(canvas),
      );
      await tester.pump();
      final expected = rtl ? 0 : 1;
      expect(requests.single.pageIndex, expected);
      expect(requests.single.pageId, PageId('translation-page-$expected'));
      expect(requests.single.wholePage, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('rotated half-page selection maps back to the full source page', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    final requests = <ReaderTranslationRequest>[];
    final currentAtOpen = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(
            splitWide: true,
            direction: 'leftToRight',
          ),
          pageRotations: {
            const PageId('translation-page-0'): const ReaderPageRotation(
              quarterTurns: 1,
              sourceAspectRatio: .5,
            ),
          },
          onTranslate: (value) async {
            requests.add(value);
            currentAtOpen.add(value.isCurrent());
          },
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '框选翻译');
    tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
        .onRegionCreated!(NormalizedRect(.2, .1, .6, .4));
    await tester.pump();
    final request = requests.single;
    expect(request.wholePage, isFalse);
    expect(request.quarterTurns, 1);
    expect(request.region.left, closeTo(.1, 1e-6));
    expect(request.region.right, closeTo(.4, 1e-6));
    expect(request.region.top, closeTo(.7, 1e-6));
    expect(request.region.bottom, closeTo(.9, 1e-6));
    expect(request.isCurrent(), isFalse);
    await _select(tester, '重新打开上次翻译');
    expect(requests, hasLength(2));
    expect(requests.last, isNot(same(request)));
    expect(requests.last.region, request.region);
    expect(requests.last.pageId, request.pageId);
    expect(requests.last.quarterTurns, 1);
    expect(requests.last.wholePage, isFalse);
    expect(currentAtOpen, [true, true]);
    await _select(tester, '翻译当前页（原始整页）');
    expect(requests.last.wholePage, isTrue);
    expect(requests.last.region, NormalizedRect(0, 0, 1, 1));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('cross-page translation drag is bounded to its starting page', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(2);
    final requests = <ReaderTranslationRequest>[];
    var notes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(
            doublePage: true,
            coverAlone: false,
            direction: 'leftToRight',
          ),
          onRegionCreated: (_, _, _) async {
            notes++;
            return null;
          },
          onTranslate: (value) async => requests.add(value),
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '框选翻译');
    final left = tester.getRect(find.byType(AnnotationCanvas).first);
    final right = tester.getRect(find.byType(AnnotationCanvas).last);
    expect(find.byType(AnnotationCanvas), findsNWidgets(2));
    expect(
      tester
          .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
          .enabled,
      isTrue,
    );
    expect(left.width, greaterThan(0));
    expect(left.height, greaterThan(0));
    final start = left.topLeft + Offset(left.width * .3, left.height * .2);
    final end = right.topLeft + Offset(right.width * .6, right.height * .6);
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(30, 30));
    await tester.pump();
    await gesture.moveTo(end);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(requests.single.pageId, const PageId('translation-page-0'));
    expect(requests.single.region.left, closeTo(.3, 1e-6));
    expect(requests.single.region.top, closeTo(.2, 1e-6));
    expect(requests.single.region.right, 1);
    expect(notes, 0);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel and disposal prevent stale operations', (tester) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    final done = Completer<void>();
    ReaderTranslationRequest? request;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onTranslate: (value) {
            request = value;
            return done.future;
          },
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '框选翻译');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(request, isNull);
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isFalse,
    );
    await _select(tester, '框选翻译');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(request, isNull);
    await _select(tester, '翻译当前页（原始整页）');
    final captured = request!;
    await tester.pumpWidget(const SizedBox());
    expect(captured.isCurrent(), isFalse);
    await expectLater(captured.readPage(), throwsStateError);
    await captured.revealRegion(NormalizedRect(.1, .1, .4, .4));
    done.complete();
    await tester.pumpAndSettle();
    expect(document.closes, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page change invalidates a pending translation request', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(2);
    final done = Completer<void>();
    ReaderTranslationRequest? request;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(
            direction: 'leftToRight',
            turnEffect: 'none',
          ),
          onTranslate: (value) {
            request = value;
            return done.future;
          },
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '翻译当前页（原始整页）');
    final captured = request!;
    expect(captured.isCurrent(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(captured.isCurrent(), isFalse);
    await captured.revealRegion(NormalizedRect(.1, .1, .5, .5));
    done.complete();
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('source-region-highlight')), findsNothing);
    await _openTools(tester);
    expect(find.text('重新打开上次翻译'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  final screen = find.byType(ComicReaderScreen);
  final document =
      tester.widget<ComicReaderScreen>(screen).document as _TranslationDocument;
  final context = tester.element(screen);
  await tester.runAsync(() async {
    for (final width in [
      readerPageDecodeWidth(1280),
      readerPageDecodeWidth(1280) ~/ 2,
    ]) {
      await precacheImage(
        readerImageProvider(document.bytes, width: width),
        context,
      );
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, String label) async {
  await _openTools(tester);
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _openTools(WidgetTester tester) async {
  await tester.tap(find.byTooltip('阅读'));
  await tester.pumpAndSettle();
  final entry = find.text('日文阅读辅助…');
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

class _TranslationDocument implements ComicDocument {
  _TranslationDocument(this.pageCount);
  final reads = <int>[];
  int closes = 0;
  final bytes = Uint8List.fromList(
    image.encodePng(image.Image(width: 4, height: 8)),
  );
  @override
  DocumentId get id => const DocumentId('translation-reader');
  @override
  String get fingerprint => 'translation-reader-content';
  @override
  final int pageCount;
  @override
  List<ComicPage> get pages => [for (var i = 0; i < pageCount; i++) pageAt(i)];
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('translation-page-$index'),
    index: index,
    name: '$index.png',
    size: bytes.length,
    locator: SourcePageLocator(
      entryName: '$index.png',
      entryOccurrence: 0,
      archiveOrder: index,
      uncompressedSize: bytes.length,
      crc32: 0,
    ),
  );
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
  Future<Uint8List> readPage(int index) async {
    reads.add(index);
    return bytes;
  }

  @override
  void close() => closes++;
}
