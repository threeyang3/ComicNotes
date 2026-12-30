import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_documents/src/zip_page_name.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class PausedSource implements RandomAccessDataSource {
  PausedSource(this.bytes);
  final Uint8List bytes;
  bool pauseNext = false, closed = false;
  int reads = 0;
  final started = Completer<void>(), release = Completer<void>();
  @override
  String get identifier => 'synthetic-network';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    reads++;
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

  test('CBZ and EPUB share temporary ZIP byte reservations', () async {
    final encoded = ZipEncoder().encodeBytes(
      Archive()..addFile(ArchiveFile.bytes('huge.jpg', Uint8List(4096))),
    );
    final bytes = ByteData.sublistView(encoded);
    final directory = bytes.getUint32(encoded.length - 6, Endian.little);
    expect(bytes.getUint16(directory + 10, Endian.little), 8);
    // Sparse fixture: force the reservation of a large expected output
    // without needing a large compressed source or accepting its short data.
    bytes.setUint32(directory + 24, 48 * 1024 * 1024, Endian.little);
    final cbzSource = PausedSource(encoded);
    final epubSource = PausedSource(encoded);
    final cbz = await CbzDocument.openSource(
      cbzSource,
      id: const DocumentId('large-reservation'),
    );
    addTearDown(cbz.close);
    final epub = await ZipResourceArchive.open(epubSource);
    addTearDown(epub.close);
    cbzSource.pauseNext = true;
    addTearDown(() {
      if (!cbzSource.release.isCompleted) cbzSource.release.complete();
    });
    final first = expectLater(
      cbz.readPage(0),
      throwsA(isA<ComicDocumentException>()),
    );
    await cbzSource.started.future;

    final previousReads = epubSource.reads;
    final queued = expectLater(
      epub.read('huge.jpg'),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(epubSource.reads, previousReads);
    await epub.close().timeout(const Duration(seconds: 2));
    await queued;
    expect(epubSource.reads, previousReads);
    expect(epubSource.closed, isTrue);
    cbzSource.release.complete();
    await first;

    // Both the queued cancellation and a worker error leave capacity reusable.
    final reopened = await ZipResourceArchive.open(PausedSource(encoded));
    addTearDown(reopened.close);
    await expectLater(
      reopened.read('huge.jpg').timeout(const Duration(seconds: 2)),
      throwsA(isA<ComicDocumentException>()),
    );
  });

  test(
    'a cancelled page stops after a read the source could not cancel',
    () async {
      final source = PausedSource(await File(sourcePath).readAsBytes());
      final doc = await CbzDocument.openSource(
        source,
        id: const DocumentId('abandoned-page'),
      );
      addTearDown(doc.close);
      source.pauseNext = true;
      addTearDown(() {
        if (!source.release.isCompleted) source.release.complete();
      });
      final cancellation = CancellationController();
      final read = expectLater(
        doc.cancellablePageRead(0, cancellation.token),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      await source.started.future;
      final readsAtHeader = source.reads;
      cancellation.cancel();
      source.release.complete();
      await read;
      expect(source.reads, readsAtHeader);
      expect(await doc.readPage(0), [1, 1]);
    },
  );

  test(
    'full-width page order changes neither old fingerprint nor page IDs',
    () async {
      final archive = Archive();
      final names = ['第１頁.jpg', '第１０頁.jpg', '第２頁.jpg'];
      final original = BytesBuilder();
      for (final (i, name) in names.indexed) {
        final bytes = [i];
        archive.addFile(ArchiveFile.bytes(name, bytes));
        final metadata = ByteData(8)
          ..setUint32(0, bytes.length, Endian.little)
          ..setUint32(4, getCrc32(bytes), Endian.little);
        original
          ..add(utf8.encode(name))
          ..addByte(0)
          ..add(metadata.buffer.asUint8List());
      }
      final encoded = Uint8List.fromList(ZipEncoder().encode(archive));
      final expected = sha256.convert(original.takeBytes()).toString();
      final doc = await CbzDocument.openSource(
        PausedSource(encoded),
        id: const DocumentId('wide'),
        expectedFingerprint: expected,
      );
      addTearDown(doc.close);
      expect(doc.pages.map((p) => p.name), [names[0], names[2], names[1]]);
      expect(await doc.readPage(1), [2]);
      final previous = [
        for (final (index, name) in names.indexed)
          DocumentPage(
            id: PageId('stable-$index'),
            pageIndex: index,
            sourceName: name,
            locator: doc.pages.singleWhere((p) => p.name == name).locator,
          ),
      ];
      final old = await CbzDocument.openSource(
        PausedSource(encoded),
        id: doc.id,
        expectedFingerprint: expected,
        pageMap: previous.reversed.toList(),
      );
      addTearDown(old.close);
      expect(old.pages.map((p) => p.name), names);
      expect(old.pageAt(1).id, const PageId('stable-1'));
      expect(await old.readPage(1), [1]);
      expect(old.documentPages.map((p) => p.sourceName), names);
      final reopened = await CbzDocument.openSource(
        PausedSource(encoded),
        id: doc.id,
        expectedFingerprint: expected,
        pageMap: doc.documentPages,
      );
      addTearDown(reopened.close);
      expect(reopened.pages.map((p) => p.id), doc.pages.map((p) => p.id));
    },
  );

  test(
    'legacy CP932 page names render while locators remain compatible',
    () async {
      final bytes = Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes('12345.jpg', [8])),
        ),
      );
      final data = ByteData.sublistView(bytes);
      final name = [145, 230, 49, 149, 197, ...ascii.encode('.jpg')];
      for (var i = 0; i + 46 <= bytes.length; i++) {
        final signature = data.getUint32(i, Endian.little);
        if (signature != 0x04034b50 && signature != 0x02014b50) continue;
        final local = signature == 0x04034b50;
        final flags = i + (local ? 6 : 8);
        data.setUint16(
          flags,
          data.getUint16(flags, Endian.little) & ~0x800,
          Endian.little,
        );
        bytes.setAll(i + (local ? 30 : 46), name);
      }
      final doc = await CbzDocument.openSource(
        PausedSource(bytes),
        id: const DocumentId('cp932'),
      );
      addTearDown(doc.close);
      expect(doc.pages.single.name, '第1頁.jpg');
      expect(doc.documentPages.single.sourceName, latin1.decode(name));
      expect(doc.pages.single.locator.entryName, latin1.decode(name));
      expect(await doc.readPage(0), [8]);
    },
  );

  test('ambiguous Latin-1, GBK and Big5 names do not trigger CP932', () {
    for (final bytes in [
      latin1.encode('crème-brûlée.jpg'),
      [0xb5, 0xda, 49, 0xd2, 0xb3, ...ascii.encode('.jpg')],
      [0xab, 0xca, 0xad, 0xb1, ...ascii.encode('.jpg')],
    ]) {
      expect(zipPageName(Uint8List.fromList(bytes), Uint8List(0)), isNull);
    }
  });

  test('ZIP Unicode Path is CRC-bound, UTF-8 is preferred over guesses', () {
    final raw = Uint8List.fromList([
      131,
      121,
      131,
      147,
      ...ascii.encode('.jpg'),
    ]);
    final label = utf8.encode('特別編.jpg');
    final extra = Uint8List(9 + label.length)..setAll(9, label);
    ByteData.sublistView(extra)
      ..setUint16(0, 0x7075, Endian.little)
      ..setUint16(2, 5 + label.length, Endian.little)
      ..setUint8(4, 1)
      ..setUint32(5, getCrc32(raw), Endian.little);
    expect(zipPageName(raw, extra), '特別編.jpg');
    extra[5] ^= 1;
    expect(zipPageName(raw, extra), 'ペン.jpg');
    expect(zipPageName(utf8.encode('日本語.jpg'), extra), '日本語.jpg');
    expect(
      zipPageName(Uint8List.fromList(latin1.encode('café.jpg')), extra),
      isNull,
    );
    expect(zipPageName(raw, Uint8List.sublistView(extra, 0, 6)), 'ペン.jpg');
  });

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
    final managed = p.join(temporaryDirectory.path, 'managed');
    final imported = await CbzDocument.importCopy(
      sourcePath,
      managed,
      id: const DocumentId('document-imported'),
    );
    final document = imported.document;
    addTearDown(document.close);

    expect(imported.replicaLocation, isNot(sourcePath));
    final owned = File(imported.replicaLocation).parent;
    expect(owned.parent.path, managed);
    expect(p.basename(owned.path), startsWith('cbz-'));
    expect(await File(imported.replicaLocation).exists(), isTrue);
    expect(document.pages, hasLength(3));
  });

  test(
    'a coordinated CBZ copy can materialize a missing provider placeholder',
    () async {
      final placeholder = '${temporaryDirectory.path}/provider/book.cbz';
      final managed = '${temporaryDirectory.path}/managed';
      expect(await File(placeholder).exists(), isFalse);
      await expectLater(
        CbzDocument.importCopy(
          placeholder,
          managed,
          id: const DocumentId('missing-local'),
        ),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(await Directory(managed).exists(), isFalse);

      final bytes = await File(sourcePath).readAsBytes();
      var copies = 0;
      final imported = await CbzDocument.importCopy(
        placeholder,
        managed,
        id: const DocumentId('materialized'),
        copyFile: (source, target) async {
          expect(source, placeholder);
          copies++;
          await File(target).writeAsBytes(bytes);
        },
      );
      addTearDown(imported.document.close);
      expect(copies, 1);
      expect(await File(imported.replicaLocation).readAsBytes(), bytes);
      expect(await imported.document.readPage(1), [2, 2]);
      expect(await File(placeholder).exists(), isFalse);
    },
  );

  test(
    'concurrent CBZ copies own separate directories and clean only failed imports',
    () async {
      final managed = '${temporaryDirectory.path}/managed';
      final original = await File(sourcePath).readAsBytes();
      final copies = await Future.wait([
        for (final name in ['first', 'second'])
          CbzDocument.importCopy(
            sourcePath,
            managed,
            id: DocumentId(name),
            copyFile: (source, target) async => File(source).copy(target),
          ),
      ]);
      for (final copy in copies) {
        addTearDown(copy.document.close);
      }
      final owned = copies
          .map((copy) => File(copy.replicaLocation).parent.path)
          .toSet();
      expect(owned, hasLength(2));
      String? failedDirectory;
      await expectLater(
        CbzDocument.importCopy(
          sourcePath,
          managed,
          id: const DocumentId('failed'),
          copyFile: (_, target) async {
            failedDirectory = File(target).parent.path;
            await File(target).writeAsBytes([1, 2, 3]);
            throw const FileSystemException('simulated interrupted copy');
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(owned, isNot(contains(failedDirectory)));
      expect(await Directory(failedDirectory!).exists(), isFalse);
      expect(
        (await Directory(
          managed,
        ).list().toList()).map((item) => item.path).toSet(),
        owned,
      );
      for (final copy in copies) {
        expect(await File(copy.replicaLocation).readAsBytes(), original);
        expect(await copy.document.readPage(1), [2, 2]);
      }
      expect(await File(sourcePath).readAsBytes(), original);
    },
  );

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

  test('remote CBZ opens with one range for ComicInfo across blocks', () async {
    const blockSize = 256 * 1024;
    const pageName = '1.png';
    // Place the ComicInfo local header in the first block and its XML across
    // the boundary. Padding keeps both metadata blocks out of the ZIP tail.
    final page = Uint8List(blockSize - 56 - 30 - pageName.length);
    final metadata = utf8.encode('''
<ComicInfo>
  <Title>Cross block metadata</Title>
  <Manga>YesAndRightToLeft</Manga>
</ComicInfo>''');
    final archive = Archive()
      ..addFile(ArchiveFile.noCompress(pageName, page.length, page))
      ..addFile(
        ArchiveFile.noCompress('ComicInfo.xml', metadata.length, metadata),
      )
      ..addFile(
        ArchiveFile.noCompress(
          'padding.bin',
          4 * blockSize,
          Uint8List(4 * blockSize),
        ),
      );
    final bytes = ZipEncoder().encodeBytes(archive);
    final upstream = _MemoryDataSource(bytes);
    final document = await CbzDocument.openSource(
      CachedRandomAccessDataSource(upstream),
      id: const DocumentId('remote-comic-info'),
    );
    addTearDown(document.close);
    expect(document.pageCount, 1);
    expect(document.embeddedComicInfo?.title, 'Cross block metadata');
    expect(document.rightToLeft, isTrue);
    expect(upstream.ranges, [
      (5 * blockSize, bytes.length - 5 * blockSize),
      (0, 2 * blockSize),
    ]);
  });

  test(
    'a long ZIP comment fills the missing tail prefix without rereading the final block',
    () async {
      const blockSize = 256 * 1024;
      const lastBlockStart = 4 * blockSize;
      const commentLength = 32 * 1024;
      final page = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII=',
      );
      final padding = Uint8List(lastBlockStart - 16 * 1024);
      final archive = Archive()
        ..addFile(ArchiveFile.noCompress('1.png', page.length, page))
        ..addFile(
          ArchiveFile.noCompress('padding.bin', padding.length, padding),
        );
      final bytes = ZipEncoder().encodeBytes(archive);
      final withComment = Uint8List(bytes.length + commentLength)
        ..setAll(0, bytes)
        ..fillRange(bytes.length, bytes.length + commentLength, 0x61);
      final data = ByteData.sublistView(withComment);
      data.setUint16(bytes.length - 2, commentLength, Endian.little);
      // This apparent end record is inside the comment. Its claimed comment
      // length exceeds EOF, so the scan must keep looking for the real record.
      final fakeEnd = withComment.length - 22;
      data.setUint32(fakeEnd, 0x06054b50, Endian.little);
      data.setUint16(fakeEnd + 20, 0xffff, Endian.little);

      expect(bytes.length, lessThan(lastBlockStart));
      expect(withComment.length - lastBlockStart, inInclusiveRange(22, 65556));

      const id = DocumentId('remote-zip-comment');
      final original = await CbzDocument.openSource(
        _MemoryDataSource(bytes),
        id: id,
      );
      addTearDown(original.close);
      final upstream = _MemoryDataSource(withComment);
      final document = await CbzDocument.openSource(
        CachedRandomAccessDataSource(upstream),
        id: id,
        expectedFingerprint: original.fingerprint,
        pageMap: original.documentPages,
      );
      addTearDown(document.close);
      expect(upstream.ranges, [
        (lastBlockStart, withComment.length - lastBlockStart),
        (lastBlockStart - blockSize, blockSize),
      ]);
      expect(document.fingerprint, original.fingerprint);
      expect(document.pages.single.id, original.pages.single.id);
      expect(await document.readPage(0), page);
    },
  );

  for (final withExtra in [false, true]) {
    test(
      withExtra
          ? 'remote page uses the actual local extra length and reads its missing suffix'
          : 'remote page reads the ZIP header and multiple payload blocks together',
      () async {
        const blockSize = 256 * 1024;
        const name = '1.png';
        // With no local extra, the payload ends two bytes before a block edge.
        final page = Uint8List(2 * blockSize - 30 - name.length - 2);
        for (var i = 0; i < page.length; i++) {
          page[i] = i % 251;
        }
        final archive = Archive()
          ..addFile(ArchiveFile.noCompress(name, page.length, page))
          ..addFile(
            ArchiveFile.noCompress(
              'padding.bin',
              4 * blockSize,
              Uint8List(4 * blockSize),
            ),
          );
        final bytes = ZipEncoder().encodeBytes(archive);
        final upstream = _MemoryDataSource(
          withExtra ? _withLocalExtra(bytes) : bytes,
        );
        final document = await CbzDocument.openSource(
          CachedRandomAccessDataSource(upstream),
          id: const DocumentId('remote-page'),
        );
        addTearDown(document.close);
        upstream.ranges.clear();

        expect(await document.readPage(0), page);
        expect(upstream.ranges, [
          (0, 2 * blockSize),
          if (withExtra) (2 * blockSize, blockSize),
        ]);
      },
    );
  }

  for (final (blocks, offset) in [(8, 0), (8, 123), (12, 123)]) {
    test(
      'remote page of $blocks blocks at $offset coalesces up to 2 MiB',
      () async {
        const blockSize = 256 * 1024;
        const name = '1.png';
        // End at a cache boundary to isolate the avoidable header round trip.
        final page = Uint8List(blocks * blockSize - offset - 30 - name.length);
        for (var i = 0; i < page.length; i++) {
          page[i] = i % 251;
        }
        final archive = Archive();
        if (offset > 0) {
          const prefixName = 'prefix.bin';
          final prefix = Uint8List(offset - 30 - prefixName.length);
          archive.addFile(
            ArchiveFile.noCompress(prefixName, prefix.length, prefix),
          );
        }
        archive
          ..addFile(ArchiveFile.noCompress(name, page.length, page))
          ..addFile(
            ArchiveFile.noCompress(
              'padding.bin',
              4 * blockSize,
              Uint8List(4 * blockSize),
            ),
          );
        final upstream = _MemoryDataSource(ZipEncoder().encodeBytes(archive));
        final document = await CbzDocument.openSource(
          CachedRandomAccessDataSource(upstream),
          id: const DocumentId('large-remote-page'),
        );
        addTearDown(document.close);
        upstream.ranges.clear();

        expect(await document.readPage(0), page);
        expect(upstream.ranges, [
          (0, 8 * blockSize),
          if (blocks > 8) (8 * blockSize, (blocks - 8) * blockSize),
        ]);
      },
    );
  }

  test('entry prefixes respect a cache smaller than one ZIP header', () async {
    final page = Uint8List.fromList(List.generate(200, (i) => i));
    final archive = Archive()
      ..addFile(ArchiveFile.noCompress('1.png', page.length, page))
      ..addFile(ArchiveFile.noCompress('padding.bin', 512, Uint8List(512)));
    final upstream = _MemoryDataSource(ZipEncoder().encodeBytes(archive));
    final document = await CbzDocument.openSource(
      CachedRandomAccessDataSource(upstream, blockSize: 8, maxCachedBytes: 16),
      id: const DocumentId('tiny-cache'),
    );
    addTearDown(document.close);
    upstream.ranges.clear();
    expect(await document.readPage(0), page);
    expect(upstream.ranges.every((range) => range.$2 <= 16), isTrue);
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

Uint8List _withLocalExtra(Uint8List bytes) {
  // Two ordinary ZIP entries. Add an extra field only to the first local
  // header and move the second entry and central directory offsets with it.
  const extra = [0xfe, 0xca, 4, 0, 1, 2, 3, 4];
  final original = ByteData.sublistView(bytes);
  final payloadOffset = 30 + original.getUint16(26, Endian.little);
  final result = Uint8List.fromList([
    ...bytes.sublist(0, payloadOffset),
    ...extra,
    ...bytes.sublist(payloadOffset),
  ]);
  final data = ByteData.sublistView(result);
  data.setUint16(28, extra.length, Endian.little);
  final directoryPointer = result.length - 22 + 16;
  final directory =
      data.getUint32(directoryPointer, Endian.little) + extra.length;
  data.setUint32(directoryPointer, directory, Endian.little);
  final secondEntry =
      directory +
      46 +
      data.getUint16(directory + 28, Endian.little) +
      data.getUint16(directory + 30, Endian.little) +
      data.getUint16(directory + 32, Endian.little);
  final headerPointer = secondEntry + 42;
  data.setUint32(
    headerPointer,
    data.getUint32(headerPointer, Endian.little) + extra.length,
    Endian.little,
  );
  return result;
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
  final ranges = <(int, int)>[];
  @override
  Future<Uint8List> read(int offset, int length) async {
    if (closed) throw StateError('Source closed');
    if (offset < 0 || length < 0 || offset + length > _bytes.length) {
      throw RangeError('Invalid source range');
    }
    await Future<void>.delayed(Duration.zero);
    bytesRead += length;
    ranges.add((offset, length));
    return Uint8List.sublistView(_bytes, offset, offset + length);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
