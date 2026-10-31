import 'dart:io';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test('reads bounded ranges and rejects invalid access after close', () async {
    final directory = await Directory.systemTemp.createTemp(
      'comicnotes-source-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/data.bin')
      ..writeAsBytesSync(List.generate(64, (i) => i));
    final source = await LocalFileDataSource.open(file.path);
    expect(source.lengthSync, 64);
    expect(source.readSync(10, 4), [10, 11, 12, 13]);
    expect(source.read(60, 4), completion([60, 61, 62, 63]));
    expect(() => source.readSync(63, 2), throwsRangeError);
    await source.close();
    expect(() => source.lengthSync, throwsStateError);
  });
}
