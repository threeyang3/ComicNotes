import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

const _order = [6, 2, 4, 1, 5, 0, 3];

void main() {
  test(
    'remote spine markup overlaps at most three reads in spine order',
    () async {
      final source = _GatedSpineSource(_book());
      EpubComicDocument? document;
      final opening = EpubComicDocument.openSource(
        source,
        id: const DocumentId('parallel-spine'),
      );
      try {
        await source.firstBatchStarted.future.timeout(
          const Duration(seconds: 2),
        );
        expect(source.started, _order.take(3).toList());
        expect(source.pending, 3);
        // Complete the later pages first. Their physical/response order must
        // never determine page IDs, image order, or the archive fingerprint.
        source.release(_order[2]);
        source.release(_order[1]);
        await Future<void>.delayed(Duration.zero);
        expect(source.started, _order.take(3).toList());
        source.releaseAll();
        document = await opening;
        expect(source.maxPending, 3);
        expect(source.pending, 0);
        expect(source.started, _order);
        expect(document.pageCount, _order.length);
        final firstFingerprint = document.fingerprint;
        final savedPages = document.documentPages;
        for (var page = 0; page < _order.length; page++) {
          expect((await document.readPage(page)).first, _order[page]);
        }
        await document.close();
        expect(source.closed, isTrue);

        final again = _GatedSpineSource(_book())..releaseAll();
        final reopened = await EpubComicDocument.openSource(
          again,
          id: const DocumentId('parallel-spine'),
          expectedFingerprint: firstFingerprint,
          pageMap: savedPages,
        );
        addTearDown(reopened.close);
        expect(
          reopened.documentPages.map((p) => p.id),
          savedPages.map((p) => p.id),
        );
        expect(reopened.fingerprint, firstFingerprint);
      } finally {
        source.releaseAll();
        try {
          document ??= await opening;
        } catch (_) {}
        await document?.close();
      }
    },
  );

  for (final kind in ['XML', 'body text', 'cancellation']) {
    test(
      'parallel $kind failure drains sibling reads before closing the source',
      () async {
        final source = _GatedSpineSource(
          _book(
            broken: kind == 'XML' ? _order[1] : null,
            text: kind == 'body text' ? _order[1] : null,
          ),
        );
        if (kind == 'cancellation') source.cancelledIndex = _order[1];
        final opening = EpubComicDocument.openSource(
          source,
          id: const DocumentId('failed-parallel-spine'),
        );
        final failure = expectLater(
          opening,
          kind == 'cancellation'
              ? throwsA(
                  isA<SourceException>().having(
                    (error) => error.kind,
                    'kind',
                    SourceErrorKind.cancelled,
                  ),
                )
              : throwsA(isA<ComicDocumentException>()),
        );
        try {
          await source.firstBatchStarted.future.timeout(
            const Duration(seconds: 2),
          );
          source.release(_order[1]);
          await Future<void>.delayed(Duration.zero);
          expect(source.closed, isFalse);
          expect(source.pending, greaterThan(0));
          source.releaseAll();
          await failure;
          expect(source.closed, isTrue);
          expect(source.pending, 0);
          expect(source.readsAfterClose, 0);
          expect(source.started, _order.take(3).toList());
        } finally {
          source.releaseAll();
          await failure;
        }
      },
    );
  }

  test(
    'parallel markup also respects the existing 8 MiB XML byte limit',
    () async {
      // Three individually valid resources would exceed the aggregate limit.
      final source = _GatedSpineSource(
        _book(markupPadding: 3 * 1024 * 1024),
        firstBatchSize: 2,
      );
      EpubComicDocument? document;
      final opening = EpubComicDocument.openSource(
        source,
        id: const DocumentId('bounded-parallel-spine'),
      );
      try {
        await source.firstBatchStarted.future.timeout(
          const Duration(seconds: 2),
        );
        expect(source.started, _order.take(2).toList());
        expect(source.pending, 2);
        source.releaseAll();
        document = await opening;
        expect(source.maxPending, 2);
        expect(document.pageCount, _order.length);
      } finally {
        source.releaseAll();
        try {
          document ??= await opening;
        } catch (_) {}
        await document?.close();
      }
    },
  );
}

Uint8List _book({int? broken, int? text, int markupPadding = 0}) {
  final archive = Archive();
  void add(String path, List<int> bytes) =>
      archive.addFile(ArchiveFile.noCompress(path, bytes.length, bytes));
  add(
    'META-INF/container.xml',
    utf8.encode(
      '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
    ),
  );
  add(
    'book.opf',
    utf8.encode(
      '''<package><manifest>
    ${[for (final i in _order) '<item id="p$i" href="pages/$i.xhtml" media-type="application/xhtml+xml"/><item id="i$i" href="images/$i.jpg" media-type="image/jpeg"/>'].join()}
    </manifest><spine>${[for (final i in _order) '<itemref idref="p$i"/>'].join()}</spine></package>''',
    ),
  );
  // XML and images are interleaved, so adjacent-markup warming cannot turn
  // the spine into one contiguous read. Physical order differs from the spine.
  for (var i = 0; i < _order.length; i++) {
    add(
      'pages/$i.xhtml',
      utf8.encode(
        i == broken
            ? '<broken'
            : '<html><body><img src="../images/$i.jpg"/>${i == text ? '<p>Preserve this text</p>' : ''}${markupPadding == 0 ? '' : '<!--${'x' * markupPadding}-->'}</body></html>',
      ),
    );
    add('images/$i.jpg', Uint8List(128 * 1024)..[0] = i);
  }
  return ZipEncoder().encodeBytes(archive);
}

class _GatedSpineSource implements RandomAccessDataSource {
  _GatedSpineSource(this.bytes, {this.firstBatchSize = 3}) {
    final data = ByteData.sublistView(bytes);
    var offset = data.getUint32(bytes.length - 6, Endian.little);
    final count = data.getUint16(bytes.length - 12, Endian.little);
    for (var i = 0; i < count; i++) {
      final length = data.getUint16(offset + 28, Endian.little);
      final name = utf8.decode(
        bytes.sublist(offset + 46, offset + 46 + length),
      );
      final match = RegExp(r'^pages/(\d+)\.xhtml$').firstMatch(name);
      if (match != null) {
        final index = int.parse(match.group(1)!);
        _headers[data.getUint32(offset + 42, Endian.little)] = index;
        _gates[index] = Completer<void>();
      }
      offset +=
          46 +
          length +
          data.getUint16(offset + 30, Endian.little) +
          data.getUint16(offset + 32, Endian.little);
    }
  }

  final Uint8List bytes;
  final int firstBatchSize;
  final _headers = <int, int>{};
  final _gates = <int, Completer<void>>{};
  final started = <int>[];
  final firstBatchStarted = Completer<void>();
  int pending = 0;
  int maxPending = 0;
  int readsAfterClose = 0;
  int? cancelledIndex;
  bool closed = false;

  void release(int index) {
    final gate = _gates[index]!;
    if (!gate.isCompleted) gate.complete();
  }

  void releaseAll() {
    for (final index in _gates.keys) {
      release(index);
    }
  }

  @override
  String get identifier => 'gated-spine.epub';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (closed) {
      readsAfterClose++;
      throw StateError('read after close');
    }
    final index = _headers[offset];
    if (index != null) {
      started.add(index);
      pending++;
      maxPending = math.max(maxPending, pending);
      if (started.length == firstBatchSize && !firstBatchStarted.isCompleted) {
        firstBatchStarted.complete();
      }
      await _gates[index]!.future;
      await Future<void>.delayed(Duration.zero);
      pending--;
      if (cancelledIndex == index) {
        throw const SourceException(
          kind: SourceErrorKind.cancelled,
          message: 'Synthetic cancelled markup read',
          retryable: false,
        );
      }
    }
    return Uint8List.sublistView(
      bytes,
      offset,
      math.min(offset + maxLength, bytes.length),
    );
  }

  @override
  Future<void> close() async => closed = true;
}
