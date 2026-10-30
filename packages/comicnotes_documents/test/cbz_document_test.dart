import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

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

  test('selects image entries and sorts them by natural page order', () async {
    final document = await CbzDocument.open(sourcePath);
    addTearDown(document.close);

    expect(document.pages.map((page) => page.name), [
      '1.jpg',
      '2.png',
      '10.png',
    ]);
    expect(await document.readPage(1), [2, 2]);
  });

  test('copies a validated CBZ into managed storage', () async {
    final managed = '${temporaryDirectory.path}/managed';
    final document = await CbzDocument.importCopy(sourcePath, managed);
    addTearDown(document.close);

    expect(document.path, isNot(sourcePath));
    expect(await File(document.path).exists(), isTrue);
    expect(document.pages, hasLength(3));
  });

  test('rejects a non-CBZ file before copying', () async {
    final source = '${temporaryDirectory.path}/sample.pdf';
    await File(source).writeAsBytes([1, 2, 3]);

    expect(
      CbzDocument.importCopy(source, '${temporaryDirectory.path}/managed'),
      throwsA(isA<ComicDocumentException>()),
    );
  });
}
