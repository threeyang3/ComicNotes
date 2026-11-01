import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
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

Uint8List _fixture({bool encrypted = false, bool text = false}) {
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
  final records = <List<int>>[
    first,
    body,
    [255, 216, 255, 1],
    [255, 216, 255, 2],
    [255, 216, 255, 3],
  ];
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
