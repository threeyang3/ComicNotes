import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes/features/reader/epub_reader_screen.dart';
import 'package:comicnotes/features/reader/reader_volume_preparation.dart';
import 'package:comicnotes/features/search/content_search_store.dart';
import 'package:comicnotes/features/search/content_search_target.dart';
import 'package:comicnotes/features/translation/translation_session.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _pageBytes = Uint8List.fromList([1, 2, 3]);
final _whole = NormalizedRect(0, 0, 1, 1);
const _live = {'book': 'version-one'};

ContentSearchStore _index() {
  final store = ContentSearchStore(sqlite3.openInMemory(), ownsDatabase: true)
    ..setEnabled(true);
  addTearDown(store.dispose);
  return store;
}

ContentSearchHit _target({
  String document = 'book',
  String fingerprint = 'version-one',
  String? pageId = 'page-1',
  String? digest,
  ContentSearchKind kind = ContentSearchKind.ocr,
  String? unit,
}) => ContentSearchHit(
  id: 'test-hit',
  documentId: document,
  fingerprint: fingerprint,
  kind: kind,
  pageIndex: 1,
  unitKey: unit ?? pageId!,
  pageId: pageId,
  contentDigest: digest ?? sha256.convert(_pageBytes).toString(),
  title: '原文位置',
  snippet: '原文',
);

void main() {
  test(
    'moved OCR page uses the stable ID and still checks its digest',
    () async {
      for (final stale in [false, true]) {
        final document = _Document();
        final target = _target(
          pageId: 'page-0',
          digest: stale ? 'b' * 64 : null,
        );
        final result = verifyContentSearchTarget(
          document,
          target,
          checkActive: () {},
        );
        if (stale) {
          await expectLater(
            result,
            throwsA(isA<ContentSearchTargetUnavailable>()),
          );
        } else {
          expect(await result, _pageBytes);
        }
        expect(document.imageReads, [0]);
        document.close();
      }
    },
  );

  test(
    'OCR lookup verifies one original page and reuses those bytes in reader',
    () async {
      final document = _Document();
      final target = _target();
      final bytes = await verifyContentSearchTarget(
        document,
        target,
        checkActive: () {},
      );
      expect(document.imageReads, [1]);
      final prepared = PreparedVolumeDocument(document, {1: bytes!});
      expect(await prepared.readPage(1), _pageBytes);
      expect(document.imageReads, [
        1,
      ], reason: 'No second source request for verified page');
      await prepared.close();
      expect(document.closes, 1);
    },
  );

  test(
    'different identities, fingerprints and page IDs cannot use a same-title fallback',
    () async {
      for (final target in [
        _target(document: 'alias'),
        _target(fingerprint: 'version-two'),
        _target(pageId: 'wrong-page'),
        _target(unit: 'another-unit'),
      ]) {
        final document = _Document();
        await expectLater(
          verifyContentSearchTarget(document, target, checkActive: () {}),
          throwsA(isA<ContentSearchTargetUnavailable>()),
        );
        expect(document.imageReads, isEmpty);
      }
      final document = _Document();
      await expectLater(
        verifyContentSearchTarget(
          document,
          _target(digest: 'a' * 64),
          checkActive: () {},
        ),
        throwsA(isA<ContentSearchTargetUnavailable>()),
      );
      expect(document.imageReads, [1]);
    },
  );

  test(
    'EPUB target checks original spine without prefetch or image reads',
    () async {
      final document = _Document(epub: true);
      final target = _target(kind: ContentSearchKind.epub, unit: 'OPS/1.xhtml');
      expect(
        await verifyContentSearchTarget(document, target, checkActive: () {}),
        isNull,
      );
      expect(document.resourceReads, isEmpty);
      expect(document.imageReads, isEmpty);
      await expectLater(
        verifyContentSearchTarget(
          document,
          _target(kind: ContentSearchKind.epub, unit: 'OPS/moved.xhtml'),
          checkActive: () {},
        ),
        throwsA(isA<ContentSearchTargetUnavailable>()),
      );
    },
  );

  test(
    'new OCR, cache reuse and a human source edit feed only recognized source text',
    () async {
      final index = _index();
      final database = sqlite3.openInMemory();
      final translation = SqliteTranslationStore(database);
      final ocr = _Ocr();
      final sessions = <ReaderTranslationSession>[];
      var reads = 0;
      ReaderTranslationSession session() {
        final value = ReaderTranslationSession(
          request: ReaderTranslationRequest(
            documentId: const DocumentId('book'),
            pageId: const PageId('page-0'),
            pageIndex: 0,
            quarterTurns: 0,
            region: _whole,
            wholePage: true,
            readPage: () async {
              reads++;
              return _pageBytes;
            },
            revealRegion: (_) async {},
            isCurrent: () => true,
          ),
          store: translation,
          settings: TranslationSettingsStore(),
          ocr: ocr,
          apple: _Apple(),
          onRecognized: (key, blocks) => index.captureOcr(
            documentId: key.documentId.value,
            fingerprint: 'version-one',
            pageId: key.pageId.value,
            pageIndex: 0,
            pageDigest: key.pageDigest,
            selection: key.region,
            blocks: blocks,
          ),
        );
        sessions.add(value);
        return value;
      }

      try {
        final first = session();
        expect(reads, 0);
        expect(index.coverage(_live).units, 0);
        await first.start();
        expect(first.stage, ReaderTranslationStage.ready);
        expect(index.search('こんにちは', validDocuments: _live).total, 1);
        expect(index.search('机器翻译', validDocuments: _live).total, 0);
        first.editSource(first.entries.single.block.id, 'こんばんは');
        expect(index.search('こんにちは', validDocuments: _live).total, 0);
        expect(index.search('こんばんは', validDocuments: _live).total, 1);
        index.clear();
        final reopened = session();
        await reopened.start();
        expect(reopened.ocrCacheHit, isTrue);
        expect(index.search('こんばんは', validDocuments: _live).total, 1);
        expect(ocr.calls, 1);
        expect(
          reads,
          2,
          reason: 'Only the two explicit recognition sessions read a page',
        );
      } finally {
        for (final session in sessions) {
          session.dispose();
        }
        database.dispose();
      }
    },
  );

  testWidgets(
    'EPUB indexes only chapter bytes the view requested after opt-in',
    (tester) async {
      final index = _index()..setEnabled(false);
      final document = _Document(epub: true);
      late NativeEpubView surface;
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReaderScreen(
            document: document,
            title: '本地测试小说',
            contentSearch: index,
            surfaceBuilder: (view) {
              surface = view;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      expect(document.resourceReads, isEmpty);
      expect(index.coverage(_live).units, 0);
      await tester.runAsync(() => surface.readResource('OPS/0.xhtml'));
      expect(index.coverage(_live).units, 0);
      index.setEnabled(true);
      expect(document.resourceReads, ['OPS/0.xhtml']);
      expect(
        index.coverage(_live).units,
        0,
        reason: 'Enabling does not backfill or fetch',
      );
      await tester.runAsync(() async {
        final recorded = Completer<void>();
        void changed() {
          if (index.coverage(_live).epubChapters == 1 &&
              !recorded.isCompleted) {
            recorded.complete();
          }
        }

        index.addListener(changed);
        try {
          await surface.readResource('OPS/1.xhtml');
          await recorded.future.timeout(const Duration(seconds: 5));
          await surface.readResource('OPS/style.css');
        } finally {
          index.removeListener(changed);
        }
      });
      expect(document.resourceReads, [
        'OPS/0.xhtml',
        'OPS/1.xhtml',
        'OPS/style.css',
      ]);
      expect(document.imageReads, isEmpty);
      expect(index.coverage(_live).epubChapters, 1);
      final hit = index.search('已获取章节', validDocuments: _live).hits.single;
      expect(hit.unitKey, 'OPS/1.xhtml');
      expect(hit.pageIndex, 1);
      expect(index.search('样式', validDocuments: _live).total, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('changed EPUB target bytes fail on the normal resource request', (
    tester,
  ) async {
    final index = _index();
    final document = _Document(epub: true);
    late NativeEpubView surface;
    await tester.runAsync(
      () => index.captureEpub(
        documentId: 'book',
        fingerprint: 'version-one',
        spineIndex: 1,
        href: 'OPS/1.xhtml',
        title: '第二章',
        bytes: Uint8List.fromList(utf8.encode('<p>旧版章节</p>')),
      ),
    );
    final target = index.search('旧版', validDocuments: _live).hits.single;
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReaderScreen(
          document: document,
          title: '本地测试小说',
          contentSearch: index,
          initialContentTarget: target,
          initialSpineIndex: 1,
          resumeSavedLocation: false,
          surfaceBuilder: (view) {
            surface = view;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    expect(document.resourceReads, isEmpty);
    await tester.runAsync(() async {
      await expectLater(
        surface.readResource('OPS/1.xhtml'),
        throwsA(isA<ContentSearchTargetUnavailable>()),
      );
    });
    expect(document.resourceReads, ['OPS/1.xhtml']);
    expect(index.coverage(_live).units, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

class _Document extends ComicDocument implements EpubResourceDocument {
  _Document({this.epub = false});
  final bool epub;
  final imageReads = <int>[];
  final resourceReads = <String>[];
  var closes = 0;
  @override
  DocumentId get id => const DocumentId('book');
  @override
  String get fingerprint => 'version-one';
  @override
  EpubPublication? get epubPublication => epub
      ? EpubPublication(
          packagePath: 'OPS/package.opf',
          title: '本地测试小说',
          rightToLeft: false,
          spine: [
            for (var i = 0; i < 2; i++)
              EpubSpineItem(
                index: i,
                path: 'OPS/$i.xhtml',
                mediaType: 'application/xhtml+xml',
                title: '第 ${i + 1} 章',
              ),
          ],
          navigation: const [],
        )
      : null;
  @override
  List<ComicPage> get pages => [
    for (var i = 0; i < 2; i++)
      ComicPage(
        id: PageId('page-$i'),
        index: i,
        size: 3,
        locator: SourcePageLocator(
          entryName: '$i.png',
          entryOccurrence: 0,
          archiveOrder: i,
          uncompressedSize: 3,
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
        locator: page.locator,
        sourceName: page.name,
        fingerprint: fingerprint,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async {
    imageReads.add(index);
    return _pageBytes;
  }

  @override
  Future<EpubResource> readEpubResource(String path) async {
    resourceReads.add(path);
    return EpubResource(
      bytes: Uint8List.fromList(
        utf8.encode(path.endsWith('.css') ? '/* 样式 */' : '<p>已获取章节 $path</p>'),
      ),
      mediaType: path.endsWith('.css') ? 'text/css' : 'application/xhtml+xml',
    );
  }

  @override
  void close() => closes++;
}

class _Ocr extends NativeEditorial {
  var calls = 0;
  @override
  Future<NativeEditorialCapabilities> capabilities() async =>
      const NativeEditorialCapabilities(
        available: true,
        languages: ['ja-JP'],
        cbzCopy: false,
        revision: 3,
        configurationVersion: 2,
        maximumRegionEdge: 4096,
      );
  @override
  Future<OcrResult> recognize({
    required Uint8List bytes,
    required String language,
    int quarterTurns = 0,
    List<double> region = const [0, 0, 1, 1],
    String? requestId,
  }) async {
    calls++;
    return OcrResult(
      requestId: 'local-test',
      revision: 3,
      configurationVersion: 2,
      quarterTurns: 0,
      pixelWidth: 100,
      pixelHeight: 100,
      languages: ['ja-JP'],
      region: [0, 0, 1, 1],
      lines: [
        OcrLine(text: 'こんにちは', confidence: .9, box: [.2, .1, .3, .2]),
      ],
    );
  }

  @override
  Future<void> cancel([String? requestId]) async {}
}

class _Apple extends NativeTranslation {
  @override
  Future<NativeTranslationAvailability> availability({
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
  }) async => const NativeTranslationAvailability(
    status: NativeTranslationStatus.installed,
    message: '本地测试',
  );
  @override
  Future<Map<String, String>> translate({
    required Map<String, String> items,
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
    String? requestId,
  }) async => {for (final key in items.keys) key: '机器翻译'};
  @override
  Future<void> cancel([String? requestId]) async {}
}
