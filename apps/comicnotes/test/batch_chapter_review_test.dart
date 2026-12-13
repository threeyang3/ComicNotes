import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/editorial/batch_chapter_review.dart';
import 'package:comicnotes/features/editorial/chapter_candidates.dart';
import 'package:comicnotes/features/editorial/editorial_ocr_panel.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/editorial/editorial_volume_picker.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

import 'editorial_fixture.dart';

void main() {
  test(
    'filename candidates recognize chapter naming and avoid image counters',
    () {
      final document = _ScanDocument(1, [
        'c01/001.png',
        'c01/002.png',
        'ch02_001.png',
        'ch02_002.png',
        '話３/001.png',
        '第4幕/001.png',
        '節5/001.png',
        'Extra/001.png',
        'Prologue/001.png',
        'その1/001.png',
        '＃1/001.png',
        'music01.png',
      ]);
      final candidates = filenameChapterCandidates(document);
      expect(candidates.map((c) => (c.chapter.title, c.chapter.pageIndex)), [
        ('c01', 0),
        ('ch02', 2),
        ('話３', 4),
        ('第4幕', 5),
        ('節5', 6),
        ('Extra', 7),
        ('Prologue', 8),
        ('その1', 9),
        ('＃1', 10),
      ]);
      expect(document.reads, isEmpty);
      expect(
        filenameChapterCandidates(
          _ScanDocument(2, ['c001.png', 'c002.png', 'c003.png', 'c004.png']),
        ),
        isEmpty,
      );
    },
  );

  testWidgets('batch uses PDF bookmarks, then CBZ names, then OCR', (
    tester,
  ) async {
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-batch-toc-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    _viewport(tester);
    final fixture = _ChapterLibrary();
    addTearDown(fixture.close);
    final pdf = _ScanDocument(
      1,
      ['page1', 'page2'],
      const [ComicChapter(title: '原生 PDF 书签', pageIndex: 1)],
    );
    final cbz = _ScanDocument(2, ['ch01/first.png', 'ch01/second.png']);
    final ocr = _ScanDocument(3, _plainNames());
    for (final (document, format) in [
      (pdf, DocumentFormat.pdf),
      (cbz, DocumentFormat.cbz),
      (ocr, DocumentFormat.cbz),
    ]) {
      final file = File('${root.path}/${document.id.value}.${format.name}');
      file.writeAsStringSync('原件内容');
      fixture.add(document, format, path: file.path);
    }
    final native = _TocNative(partial: true);
    final documents = {
      for (final d in [pdf, cbz, ocr]) d.id: d,
    };
    var saves = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BatchChapterReviewDialog(
          catalog: fixture.catalog,
          ids: documents.keys.toList(),
          openDocument: (id) async => documents[id]!,
          native: native,
          onSaved: () => saves++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描未审核卷'));
    await _waitFor(tester, find.textContaining('识别目录：完成 3 卷'));
    expect(pdf.reads, isEmpty);
    expect(cbz.reads, isEmpty);
    expect(ocr.reads, isNotEmpty);
    expect(find.text('PDF 原生书签'), findsOneWidget);
    expect(find.text('原生 PDF 书签'), findsOneWidget);

    await tester.tap(find.text('确认全部已对齐卷'));
    await tester.pumpAndSettle();
    expect(find.text('已确认 2 卷的全部对齐项'), findsOneWidget);
    await tester.tap(find.text('保存已核对的 2 卷'));
    await _waitFor(tester, find.textContaining('保存到书库：完成 2 卷'));
    expect(saves, 2);
    expect(
      fixture.catalog.editorialContent(pdf.id)?.chapters.single.pageIndex,
      1,
    );
    expect(
      fixture.catalog.editorialContent(cbz.id)?.chapters.single.source,
      'filename',
    );
    expect(fixture.catalog.editorialContent(ocr.id), isNull);
    for (final file in root.listSync().whereType<File>()) {
      expect(file.readAsStringSync(), '原件内容');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('review keeps nested chapter identity, numbers and anchors', (
    tester,
  ) async {
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-batch-nested-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    _viewport(tester);
    final fixture = _ChapterLibrary();
    addTearDown(fixture.close);
    final doc = _ScanEpub(
      4,
      ['a', 'b'],
      const [
        ComicChapter(id: 'part', title: '上篇', pageIndex: 0),
        ComicChapter(
          id: 'start',
          parentId: 'part',
          number: '1',
          title: '开始',
          pageIndex: 0,
          fragment: 'ch1',
        ),
        ComicChapter(
          id: 'next',
          parentId: 'part',
          title: '续',
          pageIndex: 1,
          fragment: 'ch2',
        ),
      ],
    );
    final source = File('${root.path}/nested.epub')
      ..writeAsStringSync('example');
    fixture.add(doc, DocumentFormat.epub, path: source.path);
    await tester.pumpWidget(
      MaterialApp(
        home: BatchChapterReviewDialog(
          catalog: fixture.catalog,
          ids: [doc.id],
          openDocument: (_) async => doc,
          native: _TocNative(),
          onSaved: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描未审核卷'));
    await _waitFor(tester, find.text('EPUB 原生目录'));
    expect(find.text('1 · 开始'), findsOneWidget);
    await tester.tap(find.text('确认全部已对齐卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存已核对的 1 卷'));
    await _waitFor(tester, find.textContaining('保存到书库：完成 1 卷'));
    final saved = fixture.catalog.editorialContent(doc.id)!.chapters;
    expect(saved.map((c) => c.id), ['part', 'start', 'next']);
    expect(saved[1].number, '1');
    expect(saved[1].parentId, 'part');
    expect(saved[1].fragment, 'ch1');
    await tester.tap(find.byTooltip('排除这项候选').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存已核对的 1 卷'));
    await tester.pump();
    await _waitFor(tester, find.textContaining('保存到书库：完成 1 卷'));
    final promoted = fixture.catalog.editorialContent(doc.id)!.chapters;
    expect(promoted.map((c) => c.id), ['start', 'next']);
    expect(promoted.every((c) => c.parentId == null), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'volume picker selects the full page or only missing directories',
    (tester) async {
      _viewport(tester);
      final fixture = _ChapterLibrary();
      addTearDown(fixture.close);
      final known = _ScanDocument(1, ['a', 'b']);
      final missing = _ScanDocument(2, ['a', 'b']);
      fixture.add(known, DocumentFormat.pdf);
      fixture.add(missing, DocumentFormat.cbz);
      fixture.catalog.saveChapterCache(
        known.id,
        DocumentChapterCacheEntry(
          sourceVersion: 'fixture',
          fingerprint: known.fingerprint,
          pageCount: known.pageCount,
          chapters: [(title: '已收录', pageIndex: 0)],
        ),
      );
      fixture.catalog.saveChapterCache(
        missing.id,
        DocumentChapterCacheEntry(
          sourceVersion: 'fixture',
          fingerprint: missing.fingerprint,
          pageCount: missing.pageCount,
          chapters: const [],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: EditorialVolumePicker(
            catalog: fixture.catalog,
            seriesId: _ChapterLibrary.seriesId,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已有目录 1'), findsOneWidget);
      expect(find.text('缺目录'), findsOneWidget);
      await tester.tap(find.text('批量审核目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选当前页'));
      await tester.pumpAndSettle();
      expect(find.text('审核所选 2 卷'), findsOneWidget);
      await tester.tap(find.text('仅选缺目录卷'));
      await tester.pumpAndSettle();
      expect(find.text('审核所选 1 卷'), findsOneWidget);
      CheckboxListTile row(_ScanDocument book) =>
          tester.widget(find.byKey(ValueKey('batch-volume-${book.id.value}')));
      expect(row(known).value, isFalse);
      expect(row(missing).value, isTrue);
      expect(known.reads, isEmpty);
      expect(missing.reads, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'single-volume OCR reviews printed pages at their aligned file anchors',
    (tester) async {
      _viewport(tester);
      final fixture = _ChapterLibrary();
      addTearDown(fixture.close);
      final document = _ScanDocument(1, _plainNames());
      fixture.add(document, DocumentFormat.cbz);
      final session = EditorialSession(
        catalog: fixture.catalog,
        document: document,
        native: _TocNative(),
        localPath: null,
      );
      List<ChapterCandidate>? candidates;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EditorialOcrPanel(
              session: session,
              pageIndex: 0,
              quarterTurns: 0,
              onCandidates: (value) => candidates = value,
              onUseText: (_, _) {},
            ),
          ),
        ),
      );
      await _waitFor(tester, find.byType(RawImage));
      await tester.tap(find.text('识别选区'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('审核章节候选'));
      await tester.pumpAndSettle();
      expect(candidates?.map((row) => row.printedPage), [5, 25]);
      expect(candidates?.map((row) => row.chapter.pageIndex), [17, 37]);
      expect(candidates?.every((row) => row.pageReviewed), isTrue);
      expect(session.dirty, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1160, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100 && finder.evaluate().isEmpty; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(finder, findsOneWidget);
  await tester.pumpAndSettle();
}

List<String> _plainNames() => [for (var i = 0; i < 48; i++) 'image$i.png'];

class _ChapterLibrary {
  _ChapterLibrary() {
    catalog = SqliteLibraryCatalog(database);
  }
  static const seriesId = SeriesId('batch-toc-series');
  final database = sqlite3.openInMemory();
  late final SqliteLibraryCatalog catalog;

  void add(_ScanDocument document, DocumentFormat format, {String? path}) {
    catalog.add(
      LibraryEntry(
        series: Series(id: seriesId, title: '目录系列'),
        publication: Publication(
          id: PublicationId('toc-publication-${document.number}'),
          seriesId: seriesId,
          title: '第 ${document.number} 卷',
          number: document.number,
        ),
        document: Document(
          id: document.id,
          format: format,
          fingerprint: document.fingerprint,
          pageCount: document.pageCount,
          pages: document.documentPages,
        ),
        replica: path == null
            ? null
            : DocumentReplica(
                id: DocumentReplicaId('toc-replica-${document.number}'),
                documentId: document.id,
                sourceId: const SourceId('local'),
                location: path,
                fingerprint: document.fingerprint,
              ),
      ),
    );
  }

  void close() {
    catalog.close();
    database.dispose();
  }
}

class _ScanEpub extends _ScanDocument {
  _ScanEpub(super.number, super.names, super.chapters);
  @override
  String get fingerprint => 'epub-v1:${super.fingerprint}';
}

class _ScanDocument extends ComicDocument implements ComicInfoDocument {
  _ScanDocument(
    this.number,
    this.names, [
    List<ComicChapter> chapters = const [],
  ]) : embeddedComicInfo = ComicInfo(chapters: chapters);

  final int number;
  final List<String> names;
  @override
  final ComicInfo embeddedComicInfo;
  @override
  DocumentId get id => DocumentId('toc-document-$number');
  @override
  String get fingerprint => number.toRadixString(16).padLeft(64, '0');
  final reads = <int>[];
  @override
  late final List<ComicPage> pages = [
    for (final (index, name) in names.indexed)
      ComicPage(
        id: PageId('${id.value}-$index'),
        index: index,
        sourceName: name,
        size: 100,
        locator: SourcePageLocator(
          entryName: name,
          entryOccurrence: 0,
          archiveOrder: index,
          uncompressedSize: 100,
          crc32: index + 1,
        ),
      ),
  ];
  @override
  late final List<DocumentPage> documentPages = [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.sourceName,
        locator: page.locator,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    reads.add(index);
    return Uint8List.fromList(
      image.encodePng(image.Image(width: 10 + index, height: 20)),
    );
  }

  @override
  void close() {}
}

class _TocNative extends EditorialTestNative {
  _TocNative({this.partial = false});
  final bool partial;

  @override
  Future<NativeEditorialCapabilities> capabilities() async =>
      const NativeEditorialCapabilities(
        available: true,
        languages: ['ja'],
        cbzCopy: false,
        revision: 1,
      );

  @override
  Future<OcrResult> recognize({
    required Uint8List bytes,
    required String language,
    int quarterTurns = 0,
    List<double> region = const [0, 0, 1, 1],
    String? requestId,
  }) async {
    final page = image.decodePng(bytes)!.width - 10;
    OcrLine line(String text, double top) =>
        OcrLine(text: text, confidence: .95, box: [.2, top, .3, .04]);
    return OcrResult(
      requestId: requestId ?? 'fixture',
      revision: 1,
      quarterTurns: quarterTurns,
      pixelWidth: 10 + page,
      pixelHeight: 20,
      languages: [language],
      region: region,
      lines: switch (page) {
        0 => [line('第1話 はじめ … 5', .25), line('第2話 続き … 25', .65)],
        7 when partial => [line('5', .92)],
        17 when !partial => [line('第1話 はじめ', .25)],
        37 when !partial => [line('第2話 続き', .25)],
        _ => [],
      },
    );
  }
}
