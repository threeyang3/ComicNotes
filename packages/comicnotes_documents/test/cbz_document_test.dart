import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

class PausedSource implements RandomAccessDataSource {
  PausedSource(this.bytes);
  final Uint8List bytes;
  bool pauseNext = false, closed = false;
  final started = Completer<void>(), release = Completer<void>();
  @override
  String get identifier => 'synthetic-network';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (pauseNext) {
      pauseNext = false;
      started.complete();
      await release.future;
    }
    return Uint8List.sublistView(
      bytes,
      offset,
      min(bytes.length, offset + maxLength),
    );
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  late Directory temporaryDirectory;
  late String sourcePath;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'comicnotes-cbz-',
    );
    sourcePath = '${temporaryDirectory.path}/sample.cbz';
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('10.png', [10, 10]))
      ..addFile(ArchiveFile.bytes('2.png', [2, 2]))
      ..addFile(ArchiveFile.bytes('cover.txt', [1]))
      ..addFile(ArchiveFile.bytes('1.jpg', [1, 1]));
    await File(sourcePath).writeAsBytes(ZipEncoder().encode(archive));
  });

  tearDown(() async => temporaryDirectory.delete(recursive: true));

  test(
    'foreground CBZ page bypasses stalled page and close drains reads',
    () async {
      final source = PausedSource(await File(sourcePath).readAsBytes());
      final document = await CbzDocument.openSource(
        source,
        id: const DocumentId('parallel'),
      );
      source.pauseNext = true;
      final first = document.readPage(0);
      await source.started.future;
      final same = document.readPage(0);
      try {
        expect(await document.readPage(1).timeout(const Duration(seconds: 1)), [
          2,
          2,
        ]);
        final closing = document.close();
        await Future<void>.delayed(Duration.zero);
        expect(source.closed, isFalse);
        source.release.complete();
        expect(await first, [1, 1]);
        expect(await same, [1, 1]);
        await closing;
        expect(source.closed, isTrue);
      } finally {
        if (!source.release.isCompleted) source.release.complete();
        await document.close();
      }
    },
  );

  test(
    'EPUB resource access bypasses stalled resources and drains on close',
    () async {
      final source = PausedSource(await File(sourcePath).readAsBytes());
      final archive = await ZipResourceArchive.open(source);
      source.pauseNext = true;
      final first = archive.read('1.jpg');
      await source.started.future;
      try {
        expect(
          await archive.read('2.png').timeout(const Duration(seconds: 1)),
          [2, 2],
        );
        final closing = archive.close();
        await Future<void>.delayed(Duration.zero);
        expect(source.closed, isFalse);
        source.release.complete();
        await first;
        await closing;
        expect(source.closed, isTrue);
      } finally {
        if (!source.release.isCompleted) source.release.complete();
        await archive.close();
      }
    },
  );

  test('selects image entries and sorts them by natural page order', () async {
    final document = await CbzDocument.open(
      sourcePath,
      id: const DocumentId('document-test'),
    );
    addTearDown(document.close);

    expect(document.pages.map((page) => page.name), [
      '1.jpg',
      '2.png',
      '10.png',
    ]);
    expect(await document.readPage(1), [2, 2]);
  });

  test(
    'ComicInfo selects front cover and RTL without changing page identity',
    () async {
      final original = await CbzDocument.open(
        sourcePath,
        id: const DocumentId('metadata'),
      );
      final fingerprint = original.fingerprint;
      final pages = original.documentPages;
      await original.close();
      final archive = ZipDecoder().decodeBytes(
        await File(sourcePath).readAsBytes(),
      );
      archive.addFile(
        ArchiveFile.bytes(
          'ComicInfo.xml',
          utf8.encode(
            '<ComicInfo><Manga>YesAndRightToLeft</Manga><Pages><Page Image="1" Type="FrontCover"/></Pages></ComicInfo>',
          ),
        ),
      );
      await File(sourcePath).writeAsBytes(ZipEncoder().encode(archive));
      final reopened = await CbzDocument.open(
        sourcePath,
        id: const DocumentId('metadata'),
        expectedFingerprint: fingerprint,
        pageMap: pages,
      );
      addTearDown(reopened.close);
      expect(await reopened.coverBytes(), [2, 2]);
      expect(reopened.embeddedComicInfo?.isManga, isTrue);
      expect(reopened.prefersRightToLeft, isTrue);
      expect(reopened.documentPages.map((p) => p.id), pages.map((p) => p.id));
      expect(await reopened.readPage(0), [1, 1]);
    },
  );

  test(
    'reads partial ComicInfo fields and valid bookmarks in page order',
    () async {
      final archive = ZipDecoder().decodeBytes(
        await File(sourcePath).readAsBytes(),
      );
      archive.addFile(
        ArchiveFile.bytes(
          'COMICINFO.XML',
          utf8.encode(r'''
<?xml version="1.0" encoding="utf-8"?>
<ComicInfo>
  <Title>  測試卷  </Title>
  <Series>アーカイブ</Series>
  <Number>17.5</Number>
  <Writer>原作者</Writer>
  <Penciller>漫画家</Penciller>
  <Translator> </Translator>
  <Publisher>出版社</Publisher>
  <Summary>短い &amp; 中文</Summary>
  <Year>2024</Year><Month>2</Month><Day>29</Day>
  <LanguageISO>zh-TW</LanguageISO>
  <Manga>Yes</Manga>
  <GTIN>9781234567897</GTIN>
  <Pages>
    <Page Image="2" Bookmark=" 最終話 "/>
    <Page Image="x" Bookmark="Invalid"/>
    <Page Image="99" Bookmark="Out of range"/>
    <Page Image="-1" Bookmark="Negative"/>
    <Page Image="1" Bookmark="   "/>
    <Page Image="0" Bookmark="第一話"/>
  </Pages>
</ComicInfo>'''),
        ),
      );
      await File(sourcePath).writeAsBytes(ZipEncoder().encode(archive));

      final ComicDocument document = await CbzDocument.open(
        sourcePath,
        id: const DocumentId('metadata-fields'),
      );
      addTearDown(document.close);
      final info = document.embeddedComicInfo!;
      expect(info.title, '測試卷');
      expect(info.series, 'アーカイブ');
      expect(info.number, '17.5');
      expect(info.writer, '原作者');
      expect(info.penciller, '漫画家');
      expect(info.translator, isNull);
      expect(info.publisher, '出版社');
      expect(info.summary, '短い & 中文');
      expect(info.gtin, '9781234567897');
      expect(info.languageIso, 'zh-TW');
      expect(info.isManga, isTrue);
      expect(document.prefersRightToLeft, isFalse);
      expect(info.releaseDate, DateTime.utc(2024, 2, 29));
      expect(
        info.chapters.map((chapter) => (chapter.title, chapter.pageIndex)),
        [('第一話', 0), ('最終話', 2)],
      );
      expect(document.pageAt(info.chapters.last.pageIndex).name, '10.png');
      expect(await document.readPage(info.chapters.last.pageIndex), [10, 10]);
    },
  );

  test(
    'an incomplete or invalid release date leaves other ComicInfo usable',
    () async {
      for (final date in [
        '<Year>2024</Year>',
        '<Year>2025</Year><Month>2</Month><Day>29</Day>',
      ]) {
        final archive = Archive()
          ..addFile(ArchiveFile.bytes('1.jpg', [1, 1]))
          ..addFile(
            ArchiveFile.bytes(
              'ComicInfo.xml',
              utf8.encode(
                '<ComicInfo><Series>Series</Series>$date</ComicInfo>',
              ),
            ),
          );
        await File(sourcePath).writeAsBytes(ZipEncoder().encode(archive));
        final document = await CbzDocument.open(
          sourcePath,
          id: const DocumentId('partial-date'),
        );
        try {
          expect(document.embeddedComicInfo?.series, 'Series');
          expect(document.embeddedComicInfo?.isManga, isFalse);
          expect(document.embeddedComicInfo?.releaseDate, isNull);
        } finally {
          await document.close();
        }
      }
    },
  );

  test('broken or out-of-range ComicInfo falls back to the first page', () async {
    for (final metadata in [
      '<broken',
      '<ComicInfo><Pages><Page Image="99" Type="FrontCover"/></Pages></ComicInfo>',
    ]) {
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('1.jpg', [1, 1]))
        ..addFile(ArchiveFile.bytes('ComicInfo.xml', utf8.encode(metadata)));
      await File(sourcePath).writeAsBytes(ZipEncoder().encode(archive));
      final document = await CbzDocument.open(
        sourcePath,
        id: const DocumentId('fallback'),
      );
      expect(await document.coverBytes(), [1, 1]);
      if (metadata == '<broken') {
        expect(document.embeddedComicInfo, isNull);
      } else {
        expect(document.embeddedComicInfo?.chapters, isEmpty);
      }
      await document.close();
    }
  });

  test('copies a validated CBZ into managed storage', () async {
    final managed = '${temporaryDirectory.path}/managed';
    final imported = await CbzDocument.importCopy(
      sourcePath,
      managed,
      id: const DocumentId('document-imported'),
    );
    final document = imported.document;
    addTearDown(document.close);

    expect(imported.replicaLocation, isNot(sourcePath));
    expect(await File(imported.replicaLocation).exists(), isTrue);
    expect(document.pages, hasLength(3));
  });

  test('opens an archive through random access data source only', () async {
    final bytes = Uint8List.fromList(
      ZipEncoder().encode(
        Archive()..addFile(ArchiveFile.bytes('page.png', [4, 5, 6])),
      ),
    );
    final source = _MemoryDataSource(bytes);
    final document = await CbzDocument.openSource(
      source,
      id: const DocumentId('document-memory'),
    );

    expect(await document.readPage(0), [4, 5, 6]);
    await document.close();
    expect(source.closed, isTrue);
  });

  test('reuses persisted page IDs and separates duplicate entries', () async {
    final random = Random(42);
    final pageBytes = List<int>.generate(
      128 * 1024,
      (_) => random.nextInt(256),
    );
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('page.png', pageBytes))
      ..addFile(ArchiveFile.bytes('page-copy.png', pageBytes));
    archive.modifyAtIndex(1, ArchiveFile.bytes('page.png', pageBytes));
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    final firstSource = _MemoryDataSource(bytes);
    final first = await CbzDocument.openSource(
      firstSource,
      id: const DocumentId('document-stable'),
    );
    final pageMap = first.documentPages;
    final firstIds = pageMap.map((page) => page.id).toSet();
    expect(firstIds, hasLength(2));
    expect(pageMap.map((page) => page.locator.entryOccurrence), [0, 1]);
    expect(firstSource.bytesRead, lessThan(bytes.length));
    await first.close();

    final reopened = await CbzDocument.openSource(
      _MemoryDataSource(bytes),
      id: const DocumentId('document-stable'),
      pageMap: pageMap,
      expectedFingerprint: first.fingerprint,
    );
    expect(
      reopened.pages.map((page) => page.id),
      pageMap.map((page) => page.id),
    );
    await reopened.close();
  });

  test('preserves page IDs when the ZIP entry order changes', () async {
    Uint8List archiveInOrder(List<String> names) {
      const contents = {
        '1.png': [1, 2, 3],
        '2.png': [4, 5, 6, 7],
        '3.png': [8, 9],
      };
      final archive = Archive();
      for (final name in names) {
        archive.addFile(ArchiveFile.bytes(name, contents[name]!));
      }
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    final firstBytes = archiveInOrder(['1.png', '2.png', '3.png']);
    final secondBytes = archiveInOrder(['3.png', '1.png', '2.png']);
    final first = await CbzDocument.openSource(
      _MemoryDataSource(firstBytes),
      id: const DocumentId('document-repacked'),
    );
    final pageMap = first.documentPages;
    final expectedIds = pageMap.map((page) => page.id).toList();
    final fingerprint = first.fingerprint;
    await first.close();

    final reopened = await CbzDocument.openSource(
      _MemoryDataSource(secondBytes),
      id: const DocumentId('document-repacked'),
      pageMap: pageMap,
      expectedFingerprint: fingerprint,
    );

    expect(reopened.fingerprint, fingerprint);
    expect(reopened.pages.map((page) => page.name), [
      '1.png',
      '2.png',
      '3.png',
    ]);
    expect(reopened.pages.map((page) => page.id), expectedIds);
    expect(reopened.pages.map((page) => page.locator.archiveOrder), [1, 2, 0]);
    await reopened.close();
  });

  test(
    'rejects a replaced archive when its expected fingerprint changed',
    () async {
      Uint8List archiveWithPage(List<int> contents) => Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes('page.png', contents)),
        ),
      );

      final original = await CbzDocument.openSource(
        _MemoryDataSource(archiveWithPage([1, 2, 3])),
        id: const DocumentId('document-changed'),
      );
      final expectedFingerprint = original.fingerprint;
      await original.close();

      final changedSource = _MemoryDataSource(archiveWithPage([3, 2, 1, 0]));
      await expectLater(
        CbzDocument.openSource(
          changedSource,
          id: const DocumentId('document-changed'),
          expectedFingerprint: expectedFingerprint,
        ),
        throwsA(isA<ComicDocumentFingerprintMismatch>()),
      );
      expect(changedSource.closed, isTrue);
    },
  );

  test('rejects a non-CBZ file before copying', () async {
    final source = '${temporaryDirectory.path}/sample.pdf';
    await File(source).writeAsBytes([1, 2, 3]);

    expect(
      CbzDocument.importCopy(
        source,
        '${temporaryDirectory.path}/managed',
        id: const DocumentId('document-invalid'),
      ),
      throwsA(isA<ComicDocumentException>()),
    );
  });
}

class _MemoryDataSource implements RandomAccessDataSource {
  _MemoryDataSource(this._bytes);
  final Uint8List _bytes;
  bool closed = false;

  @override
  String get identifier => 'memory.cbz';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => _bytes.length;
  int bytesRead = 0;
  @override
  Future<Uint8List> read(int offset, int length) async {
    if (closed) throw StateError('Source closed');
    if (offset < 0 || length < 0 || offset + length > _bytes.length) {
      throw RangeError('Invalid source range');
    }
    await Future<void>.delayed(Duration.zero);
    bytesRead += length;
    return Uint8List.sublistView(_bytes, offset, offset + length);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
