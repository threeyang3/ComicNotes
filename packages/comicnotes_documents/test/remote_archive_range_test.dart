import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

const _block = 32 * 1024;
const _mib = 1024 * 1024;

void main() {
  for (final epub in [false, true]) {
    final format = epub ? 'EPUB' : 'CBZ';
    test('$format keeps large page ranges contiguous with 32 KiB blocks', () async {
      // Leave the image at the start, away from the tail read at open.
      final image = Uint8List(3 * _mib + 7)..last = 123;
      final archive = Archive();
      void add(String name, List<int> bytes) =>
          archive.addFile(ArchiveFile.noCompress(name, bytes.length, bytes));
      add('1.jpg', image);
      if (epub) {
        // Two adjacent XHTML pages together span more than four blocks.
        // Their warming read should still fit in a single request.
        for (final i in [1, 2]) {
          add(
            'p$i.xhtml',
            utf8.encode(
              '<html><body><img src="$i.jpg"/><!--${'x' * (3 * _block)}--></body></html>',
            ),
          );
        }
        add('2.jpg', [2]);
      }
      add('padding.bin', Uint8List(8 * _block));
      if (epub) {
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
          <item id="p1" href="p1.xhtml" media-type="application/xhtml+xml"/>
          <item id="p2" href="p2.xhtml" media-type="application/xhtml+xml"/>
          <item id="i1" href="1.jpg" media-type="image/jpeg"/>
          <item id="i2" href="2.jpg" media-type="image/jpeg"/>
          </manifest><spine><itemref idref="p1"/><itemref idref="p2"/></spine></package>''',
          ),
        );
      }
      final raw = _HintedArchive(ZipEncoder().encodeBytes(archive));
      final cache = CachedRandomAccessDataSource(raw, blockSize: _block);
      final id = DocumentId('large-$format');
      final ComicDocument document = epub
          ? await EpubComicDocument.openSource(cache, id: id)
          : await CbzDocument.openSource(cache, id: id);
      addTearDown(document.close);
      if (epub) {
        expect(raw.ranges, contains((3 * _mib, 7 * _block)));
      }
      raw.ranges.clear();
      final page = document is CbzDocument
          ? await document.cancellablePageRead(
              0,
              CancellationController().token,
            )
          : await document.readPage(0);
      expect(page, image);
      expect(raw.ranges, [
        (0, 2 * _mib),
        (2 * _mib, _mib),
        // The EPUB's neighboring XHTML already warmed the final block.
        if (!epub) (3 * _mib, _block),
      ]);
    });
  }
}

final class _HintedArchive
    implements RandomAccessDataSource, RangeCacheBlockHint {
  _HintedArchive(this.bytes);
  final Uint8List bytes;
  final ranges = <(int, int)>[];

  @override
  int get preferredBlockSize => _block;
  @override
  bool get supportsRandomAccess => true;
  @override
  String get identifier => 'remote-archive';
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    ranges.add((offset, maxLength));
    return Uint8List.sublistView(bytes, offset, offset + maxLength);
  }

  @override
  Future<void> close() async {}
}
