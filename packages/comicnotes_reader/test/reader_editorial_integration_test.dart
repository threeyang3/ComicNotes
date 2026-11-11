import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

void main() {
  testWidgets(
    'editor returns to its selected page and refreshes reviewed chapters',
    (tester) async {
      _viewport(tester);
      final document = _EditorialDocument();
      final result = Completer<int?>();
      var chapters = const [ComicChapter(title: '原目录', pageIndex: 0)];
      final requests = <(int, int)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            chapterProvider: () => chapters,
            onEditDocument: (page, turns) {
              requests.add((page, turns));
              return result.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      _selectEditor(tester);
      _selectEditor(tester);
      await tester.pump();
      expect(requests, [(0, 0)]);
      chapters = const [ComicChapter(title: '已审核章节', pageIndex: 2)];
      result.complete(2);
      await tester.pumpAndSettle();
      expect(find.text('3 / 4'), findsOneWidget);
      await tester.tap(find.byTooltip('章节目录'));
      await tester.pumpAndSettle();
      expect(find.text('已审核章节'), findsOneWidget);
      expect(find.text('原文件目录'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      chapters = const [];
      await tester.tap(find.byTooltip('章节目录'));
      await tester.pumpAndSettle();
      expect(find.text('此卷没有可用的章节目录'), findsOneWidget);
      expect(find.text('原文件目录'), findsNothing);
      expect(document.closes, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('closing the editor preserves an existing annotation pause', (
    tester,
  ) async {
    _viewport(tester);
    final paused = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _EditorialDocument(),
          onReadingPausedChanged: paused.add,
          onEditDocument: (page, turns) async => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选择区域添加批注'));
    await tester.pumpAndSettle();
    expect(paused.last, isTrue);
    _selectEditor(tester);
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出批注模式'), findsOneWidget);
    expect(paused.last, isTrue);
    await tester.tap(find.byTooltip('退出批注模式'));
    await tester.pumpAndSettle();
    expect(paused.last, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'late editor result cannot navigate or refocus a disposed reader',
    (tester) async {
      _viewport(tester);
      final document = _EditorialDocument();
      final result = Completer<int?>();
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onPageChanged: positions.add,
            onEditDocument: (page, turns) => result.future,
          ),
        ),
      );
      await tester.pumpAndSettle();
      _selectEditor(tester);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      result.complete(2);
      await tester.pumpAndSettle();
      expect(positions, isEmpty);
      expect(document.closes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'native navigator uses the current reviewed chapter provider',
    (tester) async {
      _viewport(tester);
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
        MaterialApp(
          home: ComicReaderScreen(
            document: _EditorialDocument(),
            chapterProvider: () => const [
              ComicChapter(title: '人工目录', pageIndex: 2),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('章节目录'));
      await tester.pumpAndSettle();
      final arguments = calls.single.arguments as Map;
      final navigator = (arguments['items'] as List).single as Map;
      expect(navigator['chapters'], [
        {'title': '人工目录', 'page': 2},
      ]);
      expect(find.text('3 / 4'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _selectEditor(WidgetTester tester) {
  final menu = tester.widget<CNPopupMenuButton<Object>>(
    find.byWidgetPredicate(
      (widget) =>
          widget is CNPopupMenuButton<Object> && widget.tooltip == '阅读布局',
    ),
  );
  menu.onSelected!('editorial');
}

class _EditorialDocument implements ComicDocument, ComicInfoDocument {
  int closes = 0;
  static final bytes = Uint8List.fromList(
    image.encodePng(image.Image(width: 4, height: 6)),
  );
  @override
  DocumentId get id => const DocumentId('editorial-reader');
  @override
  String get fingerprint => 'verified-editorial-reader';
  @override
  int get pageCount => 4;
  @override
  ComicInfo get embeddedComicInfo =>
      const ComicInfo(chapters: [ComicChapter(title: '原文件目录', pageIndex: 0)]);
  @override
  List<ComicPage> get pages => [for (var i = 0; i < pageCount; i++) pageAt(i)];
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('editorial-page-$index'),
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
  Future<Uint8List> readPage(int index) async => bytes;
  @override
  void close() => closes++;
}
