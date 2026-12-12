import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

const _pageCount = 512;
const _pageSize = 2 * 1024 * 1024;
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII=',
);

void main() {
  test(
    'large ZIP directory retains order and identity after worker parsing',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'large-cbz-index-',
      );
      addTearDown(() => directory.delete(recursive: true));
      const pages = 10001;
      final fixture = await _writeSparseCbz(
        directory,
        count: pages,
        pageSize: 128,
      );
      final source = _CountingSource(
        await LocalFileDataSource.open(fixture.path),
      );
      final doc = await CbzDocument.openSource(
        source,
        id: const DocumentId('large-directory'),
      );
      addTearDown(doc.close);
      expect(doc.pageCount, pages);
      expect(doc.pageAt(pages - 1).name, _name(pages - 1));
      // The directory crosses the tail search window. Only the missing
      // prefix should hit the source, even when the directory needs a worker.
      var directoryBytes = 0;
      for (var index = 0; index < pages; index++) {
        directoryBytes += 46 + _name(index).length;
      }
      expect(directoryBytes, greaterThan(512 * 1024));
      expect(source.reads, 2);
      expect(source.bytesRead, directoryBytes + 22);
      final bytes = await doc.readPage(pages - 1);
      expect(ByteData.sublistView(bytes).getUint32(124, Endian.little), pages);
      expect(doc.fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
    },
  );

  test(
    'large stored and deflated entries keep the same bytes through the worker',
    () async {
      final original = Uint8List(5 * 1024 * 1024)
        ..[0] = 42
        ..[3 * 1024 * 1024] = 85
        ..last = 217;
      for (final stored in [true, false]) {
        final archive = Archive()
          ..addFile(
            stored
                ? ArchiveFile.noCompress('page.png', original.length, original)
                : ArchiveFile.bytes('page.png', original),
          );
        final bytes = ZipEncoder().encodeBytes(archive);
        final doc = await CbzDocument.openSource(
          _ShortSource(bytes, maxChunk: 1024 * 1024),
          id: DocumentId('worker-$stored'),
        );
        addTearDown(doc.close);
        final page = await doc.readPage(0);
        expect(page.length, original.length);
        expect(page[0], 42);
        expect(page[3 * 1024 * 1024], 85);
        expect(page.last, 217);
        expect(getCrc32(page), getCrc32(original));
        await doc.close();
      }
    },
  );

  test(
    'a sparse 1 GiB CBZ opens and seeks without reading the whole archive',
    () async {
      final directory = await Directory.systemTemp.createTemp('large-cbz-');
      addTearDown(() => directory.delete(recursive: true));
      final fixture = await _writeSparseCbz(directory);
      expect(await fixture.length(), greaterThanOrEqualTo(1024 * 1024 * 1024));
      final source = _CountingSource(
        await LocalFileDataSource.open(fixture.path),
      );
      final document = await CbzDocument.openSource(
        source,
        id: const DocumentId('large-synthetic-cbz'),
      );
      addTearDown(document.close);
      expect(document.pageCount, _pageCount);
      expect(document.fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(source.bytesRead, lessThan(128 * 1024));
      expect(source.reads, 1);
      expect(source.bytesRead, 22 + 65535);

      // The PNG prefix plus padding exercises archive I/O and CRC validation.
      // It is deliberately not a benchmark of high-resolution image decoding.
      for (final index in [0, _pageCount ~/ 2, _pageCount - 1]) {
        final page = await document.readPage(index);
        expect(document.pageAt(index).name, _name(index));
        expect(page.length, _pageSize);
        expect(Uint8List.sublistView(page, 0, _png.length), _png);
        expect(
          ByteData.sublistView(page).getUint32(_pageSize - 4, Endian.little),
          index + 1,
        );
      }
      expect(source.bytesRead, lessThan(3 * _pageSize + 128 * 1024));
      expect(source.largestRead, lessThanOrEqualTo(_pageSize));
      final fingerprint = document.fingerprint;
      final pages = document.documentPages;
      await document.close();
      expect(source.closes, 1);
      await expectLater(
        document.readPage(0),
        throwsA(isA<ComicDocumentException>()),
      );

      final reopenedSource = _CountingSource(
        await LocalFileDataSource.open(fixture.path),
      );
      final reopened = await CbzDocument.openSource(
        reopenedSource,
        id: document.id,
        expectedFingerprint: fingerprint,
        pageMap: pages,
      );
      addTearDown(reopened.close);
      expect(reopened.fingerprint, fingerprint);
      expect(
        reopened.pages.map((page) => page.id),
        pages.map((page) => page.id),
      );
      expect(reopenedSource.bytesRead, lessThan(128 * 1024));
      await reopened.close();
      expect(reopenedSource.closes, 1);
    },
  );

  test(
    'a small ZIP64 archive locates the locator relative to the actual EOCD',
    () async {
      final directory = await Directory.systemTemp.createTemp('small-zip64-');
      addTearDown(() => directory.delete(recursive: true));
      final fixture = await _writeSparseCbz(
        directory,
        count: 1,
        pageSize: 2048,
        zip64: true,
      );
      expect(await fixture.length(), lessThan(22 + 65535));
      final source = _CountingSource(
        await LocalFileDataSource.open(fixture.path),
      );
      final document = await CbzDocument.openSource(
        source,
        id: const DocumentId('small-zip64'),
      );
      addTearDown(document.close);
      expect(document.pageCount, 1);
      // The directory, ZIP64 locator and end record are already in the tail.
      expect(source.reads, 1);
      final page = await document.readPage(0);
      expect(page.length, 2048);
      expect(Uint8List.sublistView(page, 0, _png.length), _png);
      await document.close();
      expect(source.closes, 1);
    },
  );

  test(
    'short reads join ZIP64 records straddling the tail without overlap',
    () async {
      final directory = await Directory.systemTemp.createTemp('split-zip64-');
      addTearDown(() => directory.delete(recursive: true));
      const pageSize = 2048;
      final file = await _writeSparseCbz(
        directory,
        count: 1,
        pageSize: pageSize,
        zip64: true,
      );
      final original = await file.readAsBytes();
      final directoryStart = 30 + _name(0).length + pageSize;
      // Start the tail inside the ZIP64 locator, end record and directory.
      for (final beforeEnd in [10, 40, 90]) {
        final commentLength = 65535 - beforeEnd;
        final bytes = Uint8List(original.length + commentLength)
          ..setAll(0, original);
        ByteData.sublistView(
          bytes,
        ).setUint16(original.length - 2, commentLength, Endian.little);
        final source = _ShortSource(bytes, maxChunk: 1024);
        final archive = await ZipResourceArchive.open(source);
        addTearDown(archive.close);
        expect(source.bytesRead, bytes.length - directoryStart);
        expect(await archive.read(_name(0)), hasLength(pageSize));
        await archive.close();
      }
    },
  );

  test(
    'short reads stay complete and stored/deflated pages still reject CRC and size damage',
    () async {
      final page = Uint8List.fromList(
        List.generate(8192, (index) => index % 251),
      );
      for (final stored in [true, false]) {
        final archive = Archive()
          ..addFile(
            stored
                ? ArchiveFile.noCompress('page.png', page.length, page)
                : ArchiveFile.bytes('page.png', page),
          );
        final encoded = ZipEncoder().encodeBytes(archive);
        final directoryOffset = ByteData.sublistView(
          encoded,
        ).getUint32(encoded.length - 6, Endian.little);
        expect(
          ByteData.sublistView(
            encoded,
          ).getUint16(directoryOffset + 10, Endian.little),
          stored ? 0 : 8,
        );

        final short = _ShortSource(encoded);
        final good = await CbzDocument.openSource(
          short,
          id: DocumentId('short-$stored'),
        );
        addTearDown(good.close);
        expect(await good.readPage(0), page);
        expect(short.reads, greaterThan(10));
        await good.close();
        expect(short.closed, isTrue);

        for (final damage in ['crc', 'size']) {
          final bytes = Uint8List.fromList(encoded);
          final data = ByteData.sublistView(bytes);
          if (damage == 'crc') {
            data.setUint32(
              directoryOffset + 16,
              getCrc32(page) ^ 1,
              Endian.little,
            );
          } else {
            // The inflater must stop at the declared bound, even when the
            // compressed bytes would otherwise decode to a valid larger image.
            data.setUint32(
              directoryOffset + 24,
              page.length - 1,
              Endian.little,
            );
          }
          final broken = _ShortSource(bytes);
          final document = await CbzDocument.openSource(
            broken,
            id: DocumentId('$stored-$damage'),
          );
          addTearDown(document.close);
          await expectLater(
            document.readPage(0),
            throwsA(isA<ComicDocumentException>()),
            reason: 'stored=$stored damage=$damage',
          );
          await document.close();
          expect(broken.closed, isTrue);
        }
      }
    },
  );
}

String _name(int index) => '${(index + 1).toString().padLeft(4, '0')}.png';

/// Writes headers and a tiny PNG, then seeks over zero-filled payload padding.
/// At most one page-sized buffer is allocated to compute reusable CRC values;
/// no 1 GiB byte array or full archive encoder is used for the large fixture.
Future<File> _writeSparseCbz(
  Directory directory, {
  int count = _pageCount,
  int pageSize = _pageSize,
  bool zip64 = false,
}) async {
  final file = File('${directory.path}/sparse.cbz');
  final writer = await file.open(mode: FileMode.write);
  try {
    final sample = Uint8List(pageSize)..setRange(0, _png.length, _png);
    final sampleData = ByteData.sublistView(sample);
    final checksums = <int, int>{};
    final records = <({List<int> name, int offset, int crc})>[];
    var offset = 0;
    for (var index = 0; index < count; index++) {
      final marker = index == 0 || index == count ~/ 2 || index == count - 1
          ? index + 1
          : 0;
      final crc = checksums.putIfAbsent(marker, () {
        sampleData.setUint32(pageSize - 4, marker, Endian.little);
        return getCrc32(sample);
      });
      final name = utf8.encode(_name(index));
      records.add((name: name, offset: offset, crc: crc));
      final header = ByteData(30 + name.length)
        ..setUint32(0, 0x04034b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(6, 0x800, Endian.little)
        ..setUint32(14, crc, Endian.little)
        ..setUint32(18, pageSize, Endian.little)
        ..setUint32(22, pageSize, Endian.little)
        ..setUint16(26, name.length, Endian.little);
      final headerBytes = header.buffer.asUint8List()
        ..setRange(30, 30 + name.length, name);
      await writer.setPosition(offset);
      await writer.writeFrom(headerBytes);
      await writer.writeFrom(_png);
      if (marker != 0) {
        final markerBytes = ByteData(4)..setUint32(0, marker, Endian.little);
        await writer.setPosition(offset + headerBytes.length + pageSize - 4);
        await writer.writeFrom(markerBytes.buffer.asUint8List());
      }
      offset += headerBytes.length + pageSize;
    }

    final directoryOffset = offset;
    await writer.setPosition(directoryOffset);
    for (final record in records) {
      final header = ByteData(46 + record.name.length)
        ..setUint32(0, 0x02014b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(6, 20, Endian.little)
        ..setUint16(8, 0x800, Endian.little)
        ..setUint32(16, record.crc, Endian.little)
        ..setUint32(20, pageSize, Endian.little)
        ..setUint32(24, pageSize, Endian.little)
        ..setUint16(28, record.name.length, Endian.little)
        ..setUint32(42, record.offset, Endian.little);
      final bytes = header.buffer.asUint8List()
        ..setRange(46, 46 + record.name.length, record.name);
      await writer.writeFrom(bytes);
      offset += bytes.length;
    }
    final directorySize = offset - directoryOffset;
    if (zip64) {
      final end64 = ByteData(56)
        ..setUint32(0, 0x06064b50, Endian.little)
        ..setUint64(4, 44, Endian.little)
        ..setUint16(12, 45, Endian.little)
        ..setUint16(14, 45, Endian.little)
        ..setUint64(24, count, Endian.little)
        ..setUint64(32, count, Endian.little)
        ..setUint64(40, directorySize, Endian.little)
        ..setUint64(48, directoryOffset, Endian.little);
      await writer.writeFrom(end64.buffer.asUint8List());
      final locator = ByteData(20)
        ..setUint32(0, 0x07064b50, Endian.little)
        ..setUint64(8, offset, Endian.little)
        ..setUint32(16, 1, Endian.little);
      await writer.writeFrom(locator.buffer.asUint8List());
    }
    final end = ByteData(22)
      ..setUint32(0, 0x06054b50, Endian.little)
      ..setUint16(8, zip64 ? 0xffff : count, Endian.little)
      ..setUint16(10, zip64 ? 0xffff : count, Endian.little)
      ..setUint32(12, zip64 ? 0xffffffff : directorySize, Endian.little)
      ..setUint32(16, zip64 ? 0xffffffff : directoryOffset, Endian.little);
    await writer.writeFrom(end.buffer.asUint8List());
  } finally {
    await writer.close();
  }
  return file;
}

class _CountingSource implements RandomAccessDataSource {
  _CountingSource(this.source);
  final LocalFileDataSource source;
  int bytesRead = 0;
  int largestRead = 0;
  int reads = 0;
  int closes = 0;
  @override
  String get identifier => source.identifier;
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() => source.length();
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    reads++;
    final bytes = await source.read(offset, maxLength);
    bytesRead += bytes.length;
    largestRead = math.max(largestRead, bytes.length);
    return bytes;
  }

  @override
  Future<void> close() async {
    closes++;
    await source.close();
  }
}

class _ShortSource implements RandomAccessDataSource {
  _ShortSource(this.bytes, {this.maxChunk = 19});
  final Uint8List bytes;
  final int maxChunk;
  bool closed = false;
  int reads = 0;
  int bytesRead = 0;
  @override
  String get identifier => 'short-reads.cbz';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (closed) throw StateError('Read after close');
    reads++;
    final chunk = Uint8List.sublistView(
      bytes,
      offset,
      math.min(bytes.length, offset + math.min(maxChunk, maxLength)),
    );
    bytesRead += chunk.length;
    return chunk;
  }

  @override
  Future<void> close() async => closed = true;
}
