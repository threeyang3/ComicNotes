import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test('opens local files through the storage source contract', () async {
    final directory = await Directory.systemTemp.createTemp(
      'comicnotes-local-source-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/sample.bin');
    await file.writeAsBytes([1, 2, 3, 4]);

    const source = LocalStorageSource();
    final locator = SourceLocator(file.path);
    final stat = await source.stat(locator);
    expect(stat.kind, SourceEntryKind.file);
    expect(stat.size, 4);

    final data = await source.openRandomAccess(locator);
    addTearDown(data.close);
    expect(await data.read(1, 10), [2, 3, 4]);
    expect(await data.read(4, 10), isEmpty);
  });

  test('maps missing local files to a typed not-found error', () async {
    const source = LocalStorageSource();
    final locator = SourceLocator(
      '${Directory.systemTemp.path}/comicnotes-does-not-exist/file.cbz',
    );

    await expectLater(
      source.openRandomAccess(locator),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.notFound,
        ),
      ),
    );
  });
}
