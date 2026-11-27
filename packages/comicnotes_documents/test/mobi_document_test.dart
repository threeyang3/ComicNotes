import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

void main() {
  test('PalmDOC literals, paired spaces and overlapping back references', () {
    expect(
      ascii.decode(decodePalmDoc(Uint8List.fromList([97, 98, 99, 128, 27]))),
      'abcabcabc',
    );
    expect(decodePalmDoc(Uint8List.fromList([2, 128, 255, 225, 0])), [
      128,
      255,
      32,
      97,
      0,
    ]);
    for (final broken in [
      [128],
      [128, 0],
      [3, 1],
    ]) {
      expect(
        () => decodePalmDoc(Uint8List.fromList(broken)),
        throwsA(isA<ComicDocumentException>()),
      );
    }
  });
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mobi-test-');
  });
  tearDown(() => directory.delete(recursive: true));
  Future<LocalFileDataSource> source({
    bool encrypted = false,
    bool text = false,
  }) async {
    final file = await File(
      '${directory.path}/book.mobi',
    ).writeAsBytes(_fixture(encrypted: encrypted, text: text));
    return LocalFileDataSource.open(file.path);
  }

  test(
    'HTML image references determine order; EXTH cover is separate',
    () async {
      final book = await MobiComicDocument.openSource(
        await source(),
        id: const DocumentId('mobi'),
      );
      expect(book.pageCount, 2);
      expect((await book.readPage(0)).last, 2);
      expect((await book.readPage(1)).last, 1);
      expect((await book.coverBytes()).last, 3);
      final map = book.documentPages;
      final fingerprint = book.fingerprint;
      await book.close();
      final reopened = await MobiComicDocument.openSource(
        await source(),
        id: const DocumentId('mobi'),
        pageMap: map,
        expectedFingerprint: fingerprint,
      );
      expect(reopened.pages.map((p) => p.id), map.map((p) => p.id));
      await reopened.close();
    },
  );
  test(
    'sparse MOBI opens and seeks to a selected image record by range',
    () async {
      const id = DocumentId('mobi-sparse');
      final gif = base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
      );
      final skippedImage = Uint8List(512 * 1024)
        ..setRange(0, 3, [255, 216, 255]);
      final bytes = _fixture(
        images: [
          skippedImage,
          gif,
          [255, 216, 255, 3],
        ],
      );
      final source = _RangeFixture(bytes);
      final book = await MobiComicDocument.openSparseSource(source, id: id);
      addTearDown(book.close);

      expect(book.pageCount, 2);
      expect(book.fingerprint, matches(r'^mobi-index-v1:[0-9a-f]{64}$'));
      expect(book.contentMd5, isNull);
      final imageOffset = bytes.length - gif.length - 4;
      expect(
        source.ranges.every(
          (range) => range.$1 + range.$2 <= imageOffset - skippedImage.length,
        ),
        isTrue,
      );
      expect(await book.readPage(0), gif);
      expect(source.ranges.last, (imageOffset, gif.length));
      expect(
        source.ranges.fold<int>(0, (sum, range) => sum + range.$2),
        lessThan(1024),
      );

      final verified = await MobiComicDocument.openSource(
        _RangeFixture(bytes),
        id: id,
      );
      addTearDown(verified.close);
      expect(verified.fingerprint, matches(r'^mobi-sha256:[0-9a-f]{64}$'));
      expect(verified.contentMd5, isNull);
      expect(
        book.pages.map((page) => page.id),
        verified.pages.map((page) => page.id),
      );
    },
  );

  test('verified MOBI ranges preserve the registered pages and SHA', () async {
    const id = DocumentId('mobi-verified-ranges');
    const chunkSize = 1024 * 1024;
    final skippedImage = Uint8List(2 * chunkSize)
      ..setRange(0, 3, [255, 216, 255]);
    final selectedImage = [255, 216, 255, 2];
    final cover = [255, 216, 255, 3];
    final bytes = _fixture(images: [skippedImage, selectedImage, cover]);
    final fullSource = _RangeFixture(bytes);
    final full = await MobiComicDocument.openSource(
      fullSource,
      id: id,
      computeContentMd5: true,
    );
    addTearDown(full.close);
    final expectedSha = 'mobi-sha256:${sha256.convert(bytes)}';
    expect(full.fingerprint, expectedSha);
    expect(full.contentMd5, md5.convert(bytes).toString());
    expect(full.contentLength, bytes.length);
    // The PalmDB header, record table, MOBI header and HTML are read first.
    // There is one full read pass for both digests.
    expect(fullSource.ranges.skip(4), [
      (0, chunkSize),
      (chunkSize, chunkSize),
      (2 * chunkSize, bytes.length - 2 * chunkSize),
    ]);

    final savedMap = full.documentPages;
    final rangeSource = _RangeFixture(bytes);
    final ranged = await MobiComicDocument.openVerifiedRanges(
      rangeSource,
      id: id,
      registeredFingerprint: expectedSha,
      pageMap: savedMap.toList(),
    );
    addTearDown(ranged.close);
    expect(ranged.fingerprint, expectedSha);
    expect(ranged.contentLength, bytes.length);
    expect(ranged.contentMd5, isNull);
    expect(ranged.documentPages, savedMap);
    expect(
      ranged.pages.map((page) => page.id),
      savedMap.map((page) => page.id),
    );
    final selectedImageOffset =
        bytes.length - selectedImage.length - cover.length;
    final firstImageOffset = selectedImageOffset - skippedImage.length;
    expect(
      rangeSource.ranges.every(
        (range) => range.$1 + range.$2 <= firstImageOffset,
      ),
      isTrue,
    );
    expect(await ranged.readPage(0), selectedImage);
    expect(rangeSource.ranges.last, (
      selectedImageOffset,
      selectedImage.length,
    ));
    expect(await ranged.readCover(), cover);
    expect(rangeSource.ranges.last, (
      bytes.length - cover.length,
      cover.length,
    ));
    expect(
      rangeSource.ranges.fold(0, (sum, range) => sum + range.$2),
      lessThan(1024),
    );
    await ranged.close();
    await ranged.close();
    expect(rangeSource.closeCount, 1);
  });

  test(
    'verified ranges reject unregistered identity or a malformed page map',
    () async {
      const id = DocumentId('mobi-invalid-registration');
      final bytes = _fixture();
      final full = await MobiComicDocument.openSource(
        _RangeFixture(bytes),
        id: id,
      );
      addTearDown(full.close);
      final map = full.documentPages;
      final wrongId = DocumentPage(
        id: const PageId('another-page'),
        pageIndex: map[1].pageIndex,
        sourceName: map[1].sourceName,
        locator: map[1].locator,
      );
      final cases = <(String, List<DocumentPage>)>[
        ('mobi-index-v1:${sha256.convert(bytes)}', map),
        ('${full.fingerprint}\n', map),
        (full.fingerprint, []),
        (full.fingerprint, [map.first]),
        (full.fingerprint, map.reversed.toList()),
        (full.fingerprint, [map.first, map.first]),
        (full.fingerprint, [map.first, wrongId]),
      ];
      for (final (fingerprint, pageMap) in cases) {
        final source = _RangeFixture(bytes);
        await expectLater(
          MobiComicDocument.openVerifiedRanges(
            source,
            id: id,
            registeredFingerprint: fingerprint,
            pageMap: pageMap,
          ),
          throwsA(isA<ComicDocumentException>()),
        );
        expect(source.closeCount, 1);
      }
    },
  );

  test('cancellation during verified index reads closes the source', () async {
    const id = DocumentId('mobi-cancelled-registration');
    final bytes = _fixture();
    final full = await MobiComicDocument.openSource(
      _RangeFixture(bytes),
      id: id,
    );
    addTearDown(full.close);
    final controller = CancellationController();
    final source = _RangeFixture(bytes, onRead: controller.cancel);
    await expectLater(
      MobiComicDocument.openVerifiedRanges(
        source,
        id: id,
        registeredFingerprint: full.fingerprint,
        pageMap: full.documentPages,
        cancellation: controller.token,
      ),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    );
    expect(source.ranges, [(0, 78)]);
    expect(source.closeCount, 1);
  });

  test('encrypted and text MOBI are rejected with sources closed', () async {
    for (final text in [false, true]) {
      final input = await source(encrypted: !text, text: text);
      await expectLater(
        MobiComicDocument.openSource(input, id: const DocumentId('bad')),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(() => input.lengthSync, throwsStateError);
    }
  });
  test('changed bytes cannot reuse old reading identity', () async {
    final book = await MobiComicDocument.openSource(
      await source(),
      id: const DocumentId('mobi'),
    );
    await book.close();
    await expectLater(
      MobiComicDocument.openSource(
        await source(),
        id: const DocumentId('mobi'),
        expectedFingerprint: 'different',
      ),
      throwsA(isA<ComicDocumentException>()),
    );
  });
}

Uint8List _fixture({
  bool encrypted = false,
  bool text = false,
  List<List<int>> images = const [
    [255, 216, 255, 1],
    [255, 216, 255, 2],
    [255, 216, 255, 3],
  ],
}) {
  final body = ascii.encode(
    '<html><body>${text ? 'text must not disappear' : ''}<img recindex="2"/><img recindex="1"/></body></html>',
  );
  final first = Uint8List(156);
  final view = ByteData.sublistView(first);
  view.setUint16(0, 1);
  view.setUint32(4, body.length);
  view.setUint16(8, 1);
  view.setUint16(12, encrypted ? 1 : 0);
  first.setRange(16, 20, ascii.encode('MOBI'));
  view.setUint32(20, 116);
  view.setUint32(28, 65001);
  view.setUint32(36, 6);
  view.setUint32(108, 2);
  view.setUint32(128, 64);
  first.setRange(132, 136, ascii.encode('EXTH'));
  view.setUint32(136, 24);
  view.setUint32(140, 1);
  view.setUint32(144, 201);
  view.setUint32(148, 12);
  view.setUint32(152, 2);
  final records = <List<int>>[first, body, ...images];
  final header = Uint8List(78 + records.length * 8);
  header.setRange(60, 68, ascii.encode('BOOKMOBI'));
  final h = ByteData.sublistView(header);
  h.setUint16(76, records.length);
  var offset = header.length;
  for (var i = 0; i < records.length; i++) {
    h.setUint32(78 + i * 8, offset);
    offset += records[i].length;
  }
  return Uint8List.fromList([
    ...header,
    for (final record in records) ...record,
  ]);
}

class _RangeFixture implements RandomAccessDataSource {
  _RangeFixture(this.bytes, {this.onRead});

  final Uint8List bytes;
  final void Function()? onRead;
  final ranges = <(int, int)>[];
  int closeCount = 0;

  @override
  String get identifier => 'mobi-range-fixture';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async => bytes.length;

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    ranges.add((offset, maxLength));
    onRead?.call();
    return Uint8List.sublistView(bytes, offset, offset + maxLength);
  }

  @override
  Future<void> close() async => closeCount++;
}
