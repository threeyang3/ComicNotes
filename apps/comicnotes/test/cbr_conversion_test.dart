import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/editorial/cbr_conversion.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<int> _number(int value) => [
  if (value >= 128) ...[128 | (value & 127), ..._number(value >> 7)] else value,
];

List<int> _crc(List<int> bytes) => (ByteData(
  4,
)..setUint32(0, getCrc32(bytes), Endian.little)).buffer.asUint8List();

/// Synthetic RAR5, stored members only. No compressor or external fixture.
Uint8List _rar(Map<String, List<int>> entries, {int mode = 0x81a4}) {
  final output = BytesBuilder();
  void header(List<int> fields) {
    final body = [..._number(fields.length), ...fields];
    output.add(_crc(body));
    output.add(body);
  }

  output.add([0x52, 0x61, 0x72, 0x21, 0x1a, 7, 1, 0]);
  header([1, 0, 0]);
  for (final entry in entries.entries) {
    final name = utf8.encode(entry.key);
    final data = entry.value;
    header([
      2,
      2,
      ..._number(data.length),
      4,
      ..._number(data.length),
      ..._number(mode),
      ..._crc(data),
      0,
      1,
      ..._number(name.length),
      ...name,
    ]);
    output.add(data);
  }
  header([5, 4, 0]);
  return output.takeBytes();
}

Uint8List _rar4({bool encrypted = false}) {
  final output = BytesBuilder();
  void header(int type, int flags, List<int> fields) {
    final data = [
      type,
      flags & 255,
      flags >> 8,
      fields.length + 7,
      0,
      ...fields,
    ];
    output.add(_crc(data).sublist(0, 2));
    output.add(data);
  }

  output.add([0x52, 0x61, 0x72, 0x21, 0x1a, 7, 0]);
  header(0x73, 0, List.filled(6, 0));
  final name = utf8.encode('cover.jpg');
  final data = [4, 5, 6];
  header(0x74, encrypted ? 0x8004 : 0x8000, [
    data.length,
    0,
    0,
    0,
    data.length,
    0,
    0,
    0,
    3,
    ..._crc(data),
    0,
    0,
    0,
    0,
    20,
    0x30,
    name.length,
    0,
    0xa4,
    0x81,
    0,
    0,
    ...name,
  ]);
  output.add(data);
  header(0x7b, 0, []);
  return output.takeBytes();
}

void main() {
  group('macOS system RAR reader', () {
    late Directory temp;
    late File source, target;
    setUp(() async {
      temp = await Directory.systemTemp.createTemp('manjian-cbr-tests-');
      addTearDown(() => temp.delete(recursive: true));
      source = File(p.join(temp.path, '漫画.cbr'));
      target = File(p.join(temp.path, '新副本.cbz'));
    });

    test('multi-block and unicode resources survive byte-for-byte', () async {
      final image = List<int>.generate(600003, (i) => i % 251);
      final entries = {
        '漫画/002.jpg': image,
        '漫画/001.png': [0, 1, 2],
        'ComicInfo.xml': utf8.encode(
          '<ComicInfo><Title>标题</Title></ComicInfo>',
        ),
        'notes/readme.txt': utf8.encode('辅助资料'),
      };
      final original = _rar(entries);
      await source.writeAsBytes(original);
      await convertCbrToCbz(source.path, target.path);
      expect(await source.readAsBytes(), original);
      final archive = ZipDecoder().decodeBytes(await target.readAsBytes());
      expect(archive.files.map((file) => file.name), entries.keys);
      for (final resource in archive.files) {
        expect(resource.content, entries[resource.name]);
      }
      final document = await CbzDocument.open(
        target.path,
        id: const DocumentId('cbr'),
      );
      try {
        expect(document.pageCount, 2);
        expect(document.embeddedComicInfo?.title, '标题');
        expect(await document.readPage(1), image);
      } finally {
        await document.close();
      }
      expect(await temp.list().length, 2);
    });

    test(
      'legacy RAR4 supports plain members and rejects encrypted flags',
      () async {
        await source.writeAsBytes(_rar4(encrypted: true));
        await expectLater(
          convertCbrToCbz(source.path, target.path),
          throwsFormatException,
        );
        expect(await temp.list().length, 1);
        await source.writeAsBytes(_rar4());
        await convertCbrToCbz(source.path, target.path);
        final book = ZipDecoder().decodeBytes(await target.readAsBytes());
        expect(book.files.single.content, [4, 5, 6]);
      },
    );

    test('rejects unsafe, broken, oversized and non-RAR input', () async {
      final files = <List<int>>[
        _rar({
          '../out.jpg': [1],
        }),
        _rar({
          '/absolute.jpg': [2],
        }),
        _rar({
          'c:/image.jpg': [3],
        }),
        _rar({
          'a.jpg': [1],
          'A.jpg': [2],
        }),
        _rar({
          'name': [1],
          'name/conflict.jpg': [2],
        }),
        _rar({
          'conflict/file.jpg': [1],
          'conflict': [2],
        }),
        _rar({
          '${'x' * 4096}.jpg': [1],
        }),
        _rar({'s.jpg': utf8.encode('../target')}, mode: 0xa1ff),
        _rar({
          'README': [1],
        }),
        _rar({
          'image.jpg': [1, 2, 3],
        }).sublist(0, 24),
        [0x50, 0x4b, 0x03, 0x04],
      ];
      for (final data in files) {
        await source.writeAsBytes(data);
        await expectLater(
          convertCbrToCbz(source.path, target.path),
          throwsA(anyOf(isA<FormatException>(), isA<ComicDocumentException>())),
        );
        expect(await temp.list().map((e) => e.path).toList(), [source.path]);
      }
    });

    test('refuses a source symlink or existing destination', () async {
      await source.writeAsBytes(
        _rar({
          'valid.jpg': [1],
        }),
      );
      final symlink = await Link(
        p.join(temp.path, 'linked.cbr'),
      ).create(source.path);
      await expectLater(
        convertCbrToCbz(symlink.path, target.path),
        throwsFormatException,
      );
      await target.writeAsString('keep');
      await expectLater(
        convertCbrToCbz(source.path, target.path),
        throwsA(isA<FileSystemException>()),
      );
      expect(await target.readAsString(), 'keep');
    });
  }, skip: !Platform.isMacOS);
}
