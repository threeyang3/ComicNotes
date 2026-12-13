import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kindle-metadata-');
  });
  tearDown(() => temp.delete(recursive: true));

  for (final version in [6, 8]) {
    test(
      'MOBI $version edits title and EXTH, preserving record bytes and identities',
      () async {
        final extension = version == 6 ? 'mobi' : 'azw3';
        final bytes = _fixture(version: version);
        final source = await File(
          '${temp.path}/source.$extension',
        ).writeAsBytes(bytes);
        final old = await readKindleMetadata(source.path);
        expect(old, {
          'title': 'Old title',
          'author': 'First & Second',
          'publisher': 'Press',
          'sha256': sha256.convert(bytes).toString(),
        });
        final output = File('${temp.path}/new.$extension');
        const changes = {
          'title': '测试书名',
          'author': '编者',
          'publisher': '出版方',
          'description': 'Summary\nwith newlines',
        };
        await writeKindleMetadataCopy(
          source.path,
          output.path,
          changes,
          expectedDigest: old['sha256']!,
        );
        final after = await readKindleMetadata(output.path);
        expect(after, containsPair('title', '测试书名'));
        for (final entry in changes.entries) {
          expect(after[entry.key], entry.value);
        }
        final result = await output.readAsBytes();
        expect(after['sha256'], sha256.convert(result).toString());
        expect(result.length, greaterThan(bytes.length));
        expect(
          sha256.convert(await source.readAsBytes()),
          sha256.convert(bytes),
        );
        final before = ByteData.sublistView(bytes);
        final copy = ByteData.sublistView(result);
        final delta = result.length - bytes.length;
        expect(result.sublist(0, 78), bytes.sublist(0, 78));
        for (var i = 0; i < before.getUint16(76); i++) {
          final offset = 78 + 8 * i;
          expect(
            copy.getUint32(offset),
            before.getUint32(offset) + (i == 0 ? 0 : delta),
          );
          expect(copy.getUint32(offset + 4), before.getUint32(offset + 4));
        }
        expect(
          sha256.convert(Uint8List.sublistView(result, copy.getUint32(86))),
          sha256.convert(Uint8List.sublistView(bytes, before.getUint32(86))),
        );
        final first = copy.getUint32(78);
        final title = first + copy.getUint32(first + 84);
        expect(
          utf8.decode(
            result.sublist(title, title + copy.getUint32(first + 88)),
          ),
          '测试书名',
        );
        final header = latin1.decode(result.sublist(first, copy.getUint32(86)));
        expect(header, contains('opaque-tag'));
        expect(header, isNot(contains('Old title')));
        if (version == 6) {
          final comic = await MobiComicDocument.openSource(
            await LocalFileDataSource.open(output.path),
            id: const DocumentId('book'),
          );
          addTearDown(comic.close);
          expect(comic.embeddedComicInfo?.title, '测试书名');
          expect(comic.embeddedComicInfo?.writer, '编者');
          expect(comic.embeddedComicInfo?.summary, changes['description']);
          expect((await comic.readPage(0)).take(3), [255, 216, 255]);
        }
      },
    );
  }

  test(
    'Windows-1252 preserves other fields and rejects unencodable edits',
    () async {
      final bytes = _fixture(encoding: 1252);
      final source = await File('${temp.path}/source.mobi').writeAsBytes(bytes);
      final old = await readKindleMetadata(source.path);
      final destination = File('${temp.path}/copy.mobi');
      await expectLater(
        writeKindleMetadataCopy(source.path, destination.path, {
          'title': '书名',
        }, expectedDigest: old['sha256']!),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(await destination.exists(), isFalse);
      await writeKindleMetadataCopy(source.path, destination.path, {
        'title': 'Café – “€”.',
      }, expectedDigest: old['sha256']!);
      final result = await readKindleMetadata(destination.path);
      expect(result['title'], 'Café – “€”.');
      expect(result['author'], old['author']);
      expect(result['publisher'], old['publisher']);
    },
  );

  test(
    'stale digest, empty field, and collisions never replace any file',
    () async {
      final bytes = _fixture();
      final file = await File('${temp.path}/book.mobi').writeAsBytes(bytes);
      final output = File('${temp.path}/new.mobi');
      final metadata = await readKindleMetadata(file.path);
      Future<void> write(String target, Map<String, String> patch) =>
          writeKindleMetadataCopy(
            file.path,
            target,
            patch,
            expectedDigest: metadata['sha256']!,
          );
      for (final invalid in <Map<String, String>>[
        {},
        {'author': '  '},
        {'isbn': '123'},
      ]) {
        await expectLater(
          write(output.path, invalid),
          throwsA(isA<ComicDocumentException>()),
        );
      }
      const patch = {'author': 'changed'};
      await expectLater(
        write(file.path, patch),
        throwsA(isA<ComicDocumentException>()),
      );
      await output.writeAsString('preserve');
      await expectLater(
        write(output.path, patch),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(await output.readAsString(), 'preserve');
      await output.delete();
      expect(sha256.convert(await file.readAsBytes()), sha256.convert(bytes));
      bytes.last = 0x99;
      await file.writeAsBytes(bytes);
      await expectLater(
        write(output.path, patch),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(await output.exists(), isFalse);
      expect(await temp.list().length, 1);
    },
  );

  test('invalid headers, protected and hybrid books are not edited', () async {
    final file = File('${temp.path}/invalid.azw3');
    final original = _fixture(version: 8);
    final first = ByteData.sublistView(original).getUint32(78);
    for (final bytes in [
      _fixture(hybrid: true),
      _fixture(boundary: true),
      original.sublist(0, 91),
      original.sublist(0)..[first + 13] = 2,
      original.sublist(0)..[first + 1] = 0,
      original.sublist(0)..[first + 171] = 1,
      original.sublist(0)..[first + 175] = 1,
      original.sublist(0)..[first + 131] = 0,
      original.sublist(0)..[first + 84] = 255,
      original.sublist(0)..[first + 16 + 232 + 12 + 4] = 255,
      original.sublist(0)..[52] = 1,
      original.sublist(0)..[78] = 255,
    ]) {
      await file.writeAsBytes(bytes);
      await expectLater(
        readKindleMetadata(file.path),
        throwsA(isA<ComicDocumentException>()),
      );
      await expectLater(
        writeKindleMetadataCopy(
          file.path,
          '${temp.path}/output.azw3',
          {'title': 'x'},
          expectedDigest: sha256.convert(bytes).toString(),
        ),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(await temp.list().length, 1);
    }
  });
}

Uint8List _uint32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

Uint8List _fixture({
  int version = 6,
  int encoding = 65001,
  bool hybrid = false,
  bool boundary = false,
}) {
  final entries = <(int, List<int>)>[
    (100, ascii.encode('First')),
    (100, ascii.encode('Second')),
    (101, ascii.encode('Press')),
    (998, ascii.encode('opaque-tag')),
    if (hybrid) (121, _uint32(4)),
  ];
  final exth = <int>[
    for (final (tag, data) in entries) ...[
      ..._uint32(tag),
      ..._uint32(data.length + 8),
      ...data,
    ],
  ];
  final title = ascii.encode('Old title');
  final body = ascii.encode('<html><body><img recindex="1"/></body></html>');
  final header = Uint8List(16 + 232);
  final first = ByteData.sublistView(header);
  first.setUint16(0, 1);
  first.setUint32(4, body.length);
  first.setUint16(8, 1);
  header.setRange(16, 20, ascii.encode('MOBI'));
  first.setUint32(20, 232);
  first.setUint32(28, encoding);
  first.setUint32(36, version);
  first.setUint32(84, header.length + 12 + exth.length);
  first.setUint32(88, title.length);
  first.setUint32(104, version);
  first.setUint32(108, 2);
  first.setUint32(128, 0x40);
  first.setUint32(168, 0xffffffff);
  final record = [
    ...header,
    ...ascii.encode('EXTH'),
    ..._uint32(exth.length + 12),
    ..._uint32(entries.length),
    ...exth,
    ...title,
  ];
  final image = Uint8List(1024 * 1024 - body.length - 11)
    ..setRange(0, 3, [255, 216, 255]);
  final records = [
    record,
    body,
    image,
    ascii.encode('unmodify'),
    if (boundary) ascii.encode('BOUNDARY') else ascii.encode('unmodify'),
    [0xe9, 0x8e, 0x0d, 0x0a],
  ];
  final database = Uint8List(78 + records.length * 8 + 2);
  database.setRange(60, 68, ascii.encode('BOOKMOBI'));
  final info = ByteData.sublistView(database);
  info.setUint16(76, records.length);
  var position = database.length;
  final bytes = BytesBuilder(copy: false);
  for (final (i, data) in records.indexed) {
    info.setUint32(78 + 8 * i, position);
    info.setUint32(82 + 8 * i, i * 2);
    position += data.length;
    bytes.add(data);
  }
  return (BytesBuilder(copy: false)
        ..add(database)
        ..add(bytes.takeBytes()))
      .takeBytes();
}
