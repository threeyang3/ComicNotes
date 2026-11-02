import 'dart:typed_data';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets(
    'source lookup uses stable page and preserves progress until continue',
    (tester) async {
      _viewport(tester);
      final fixture = _Fixture();
      final note = fixture.note;
      await _launcher(tester, fixture, page: note.pageId, note: note);
      await tester.tap(find.text('查阅'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.textContaining('暂不更新阅读进度'), findsOneWidget);
      expect(fixture.catalog.entries.single.progress, same(fixture.progress));
      expect(
        fixture.catalog.entries.single.progress!.pageId,
        isNull,
        reason:
            'Lookup must not migrate legacy normal progress to the source page',
      );
      expect(
        find.byKey(const ValueKey('source-region-highlight')),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(fixture.catalog.entries.single.progress, same(fixture.progress));
      await tester.tap(find.text('继续阅读'));
      await tester.pumpAndSettle();
      expect(find.textContaining('暂不更新阅读进度'), findsNothing);
      expect(
        fixture.catalog.entries.single.progress!.pageId,
        const PageId('stable-2'),
      );
      expect(fixture.catalog.entries.single.progress!.pageIndex, 2);
      expect(
        fixture.catalog.entries.single.progress!.updatedAt.isAfter(
          fixture.progress.updatedAt,
        ),
        isTrue,
      );
      await tester.tap(find.byTooltip('上一页'));
      await tester.pumpAndSettle();
      expect(fixture.catalog.entries.single.progress!.pageId, note.pageId);
      expect(fixture.catalog.entries.single.progress!.pageIndex, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'spread source highlights a wide image when split preference is retained',
    (tester) async {
      _viewport(tester);
      final document = _Document(wide: true);
      final note = Annotation(
        id: 'spread-source',
        documentId: document.id,
        pageId: 'stable-1',
        pageIndex: 1,
        kind: AnnotationKind.region,
        body: 'source',
        region: NormalizedRect(.6, .2, .9, .8),
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 1,
            sourceAnnotation: note,
            annotations: [note],
            lookupOnly: true,
            preferences: const ReaderPreferences(
              doublePage: true,
              splitWide: true,
              direction: 'leftToRight',
            ),
          ),
        ),
      );
      final highlight = find.byKey(const ValueKey('source-region-highlight'));
      for (var frame = 0; frame < 10; frame++) {
        await tester.runAsync(() async {
          for (final element
              in tester.elementList(find.byType(Image)).toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await tester.pump(const Duration(milliseconds: 50));
        if (highlight.evaluate().isNotEmpty &&
            tester.getRect(highlight).width > 1 &&
            tester.getRect(highlight).height > 1) {
          break;
        }
      }
      expect(find.text('2-3 / 3'), findsOneWidget);
      expect(highlight, findsOneWidget);
      expect(tester.getRect(highlight).width, greaterThan(100));
      expect(tester.getRect(highlight).height, greaterThan(100));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('missing stable page does not fall back to stored index', (
    tester,
  ) async {
    _viewport(tester);
    final fixture = _Fixture();
    await _launcher(tester, fixture, page: const PageId('missing'));
    await tester.tap(find.text('查阅'));
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(find.textContaining('稳定页面已不可用'), findsOneWidget);
    expect(fixture.document.closed, isTrue);
    expect(fixture.catalog.entries.single.progress, same(fixture.progress));
  });

  testWidgets('annotation from another document is rejected before opening', (
    tester,
  ) async {
    _viewport(tester);
    final fixture = _Fixture();
    final invalid = Annotation.fromJson({
      ...fixture.note.toJson(),
      'documentId': 'other-document',
    });
    await _launcher(tester, fixture, page: invalid.pageId, note: invalid);
    await tester.tap(find.text('查阅'));
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(fixture.opens, 0);
    expect(find.textContaining('文档或页面标识不匹配'), findsOneWidget);
    expect(fixture.catalog.entries.single.progress, same(fixture.progress));
  });

  testWidgets(
    'continuous lookup scrolls to a deep region of a tall source page',
    (tester) async {
      _viewport(tester);
      final document = _Document(count: 10, tall: true);
      final note = Annotation(
        id: 'deep',
        documentId: document.id,
        pageId: 'stable-7',
        pageIndex: 0,
        kind: AnnotationKind.region,
        body: 'source',
        region: NormalizedRect(.1, .72, .6, .76),
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final reported = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 7,
            sourceAnnotation: note,
            lookupOnly: true,
            annotations: [note],
            onPageChanged: reported.add,
            preferences: const ReaderPreferences(
              layout: 'continuous',
              fit: 'width',
            ),
          ),
        ),
      );
      for (var frame = 0; frame < 30; frame++) {
        await tester.runAsync(() async {
          for (final element
              in tester.elementList(find.byType(Image)).toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await tester.pump(const Duration(milliseconds: 100));
        final match = find.byKey(const ValueKey('source-region-highlight'));
        if (match.evaluate().isNotEmpty &&
            tester.getRect(match).top > 50 &&
            tester.getRect(match).top < 700 &&
            tester.getRect(match).width > 1 &&
            tester.getRect(match).height > 1) {
          break;
        }
      }
      await tester.pumpAndSettle();
      final highlight = find.byKey(const ValueKey('source-region-highlight'));
      expect(highlight, findsOneWidget);
      final rect = tester.getRect(highlight);
      expect(rect.width, greaterThan(200));
      expect(rect.height, greaterThan(100));
      expect(rect.top, greaterThan(50));
      expect(rect.bottom, lessThan(850));
      expect(find.text('8 / 10'), findsOneWidget);
      expect(reported, isEmpty);
      expect(document.readPages, contains(7));
      expect(
        document.readPages,
        isNot(contains(0)),
        reason:
            'Source lookup starts at its anchor without loading the start of the book',
      );
      await tester.pump(const Duration(seconds: 5));
      expect(
        find.byKey(const ValueKey('source-region-highlight')),
        findsNothing,
      );
      await tester.tap(find.byTooltip('上一页'));
      await tester.pumpAndSettle();
      expect(find.text('7 / 10'), findsOneWidget);
      expect(reported, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _launcher(
  WidgetTester tester,
  _Fixture fixture, {
  required PageId page,
  Annotation? note,
}) async {
  final launcher = ReaderLauncher(
    catalog: fixture.catalog,
    annotationStore: MemoryAnnotationStore([fixture.note]),
    openDocument: (_) async {
      fixture.opens++;
      return fixture.document;
    },
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => launcher.open(
              context,
              fixture.document.id,
              targetPageId: page,
              targetAnnotation: note,
              lookupOnly: true,
            ),
            child: const Text('查阅'),
          ),
        ),
      ),
    ),
  );
}

class _Fixture {
  _Fixture() {
    final series = Series(id: const SeriesId('series'), title: 'Source Series');
    catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: series,
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: series.id,
          title: 'Volume',
        ),
        document: Document(
          id: document.id,
          format: DocumentFormat.cbz,
          pageCount: 3,
        ),
        progress: progress,
      ),
    ]);
  }
  final document = _Document();
  final progress = DocumentProgress(
    documentId: const DocumentId('source-document'),
    pageIndex: 2,
    updatedAt: DateTime.utc(2025),
  );
  late final MemoryLibraryCatalog catalog;
  int opens = 0;
  Annotation get note => Annotation(
    id: 'source-note',
    documentId: document.id,
    pageId: 'stable-1',
    pageIndex: 0,
    kind: AnnotationKind.region,
    body: 'source',
    region: NormalizedRect(.1, .2, .7, .8),
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
}

class _Document extends ComicDocument {
  _Document({int count = 3, this.tall = false, this.wide = false})
    : pages = [
        for (var index = 0; index < count; index++)
          ComicPage(
            id: PageId('stable-$index'),
            index: index,
            size: 10,
            name: '$index.png',
            locator: SourcePageLocator(
              entryName: '$index.png',
              entryOccurrence: 0,
              archiveOrder: index,
              uncompressedSize: 10,
              crc32: 0,
            ),
          ),
      ];
  final bool tall;
  final bool wide;
  bool closed = false;
  final readPages = <int>[];
  static final _normal = Uint8List.fromList(
    img.encodePng(img.Image(width: 400, height: 600)),
  );
  static final _tall = Uint8List.fromList(
    img.encodePng(img.Image(width: 200, height: 1600)),
  );
  static final _wide = Uint8List.fromList(
    img.encodePng(img.Image(width: 800, height: 400)),
  );
  @override
  DocumentId get id => const DocumentId('source-document');
  @override
  String get fingerprint => 'source-fingerprint';
  @override
  final List<ComicPage> pages;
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
    readPages.add(index);
    return wide
        ? _wide
        : tall
        ? _tall
        : _normal;
  }

  @override
  void close() {
    closed = true;
  }
}
