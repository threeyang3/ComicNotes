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
    expect(source.readSync(63, 2), [63]);
    await source.close();
    expect(() => source.lengthSync, throwsStateError);
  });

  test(
    'a file changed during hashing does not publish a cache record',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'local-fingerprint-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = await File(
        '${root.path}/document',
      ).writeAsString('original');
      final records = Directory('${root.path}/fingerprints');
      final cache = LocalFileFingerprintCache(records);
      final source = await LocalFileDataSource.open(file.path);
      addTearDown(source.close);
      await expectLater(
        cache.sha256For(source, () async {
          final modified = await file.lastModified();
          await file.writeAsString('modified');
          await file.setLastModified(modified.add(const Duration(seconds: 2)));
          return 'a' * 64;
        }),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.integrity,
          ),
        ),
      );
      expect(await records.exists(), isFalse);
    },
  );
}
