import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    throw ArgumentError('Usage: dart run tool/inspect_cbz.dart <file.cbz>');
  }
  final source = _CountingDataSource(
    await LocalFileDataSource.open(arguments.single),
  );
  final document = await CbzDocument.openSource(
    source,
    id: DocumentId(generateUuidV4()),
  );
  final indexBytesRead = source.bytesRead;
  print('Pages: ${document.pages.length}');
  print('First: ${document.pages.first.name}');
  print('Last: ${document.pages.last.name}');
  print('Bytes read to index: $indexBytesRead');
  final bytes = await document.readPage(0);
  print('First page bytes: ${bytes.length}');
  print('Bytes read including first page: ${source.bytesRead}');
  await document.close();
}

class _CountingDataSource implements RandomAccessDataSource {
  _CountingDataSource(this._source);

  final RandomAccessDataSource _source;
  int bytesRead = 0;

  @override
  String get identifier => _source.identifier;

  @override
  bool get supportsRandomAccess => _source.supportsRandomAccess;

  @override
  Future<int> length() => _source.length();

  @override
  Future<Uint8List> read(int offset, int length) async {
    final bytes = await _source.read(offset, length);
    bytesRead += bytes.length;
    return bytes;
  }

  @override
  Future<void> close() => _source.close();
}
