import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:test/test.dart';

void main() {
  test('archive locator serialization and match keys remain unchanged', () {
    const archive = SourcePageLocator(
      entryName: 'page-01.jpg',
      entryOccurrence: 2,
      archiveOrder: 4,
      uncompressedSize: 100,
      crc32: 42,
    );
    final original = <String, Object>{
      'entryName': 'page-01.jpg',
      'entryOccurrence': 2,
      'archiveOrder': 4,
      'uncompressedSize': 100,
      'crc32': 42,
    };
    expect(archive.toJson(), original);
    expect(archive.isArchive, isTrue);
    expect(archive.kind, SourcePageLocatorKind.archive);
    expect(archive.matchBaseKey, 'page-01.jpg\u0000100\u000042');
    expect(SourcePageLocator.fromJson(original).toJson(), original);
  });

  test(
    'remote locator persists typed identity without invented archive fields',
    () {
      const remote = SourcePageLocator.remote(
        resourceId: 'resource-a',
        contentVersion: 'observation-1',
        pageIndex: 0,
        renditionMaxWidth: 2048,
      );
      expect(remote.isArchive, isFalse);
      expect(remote.toJson(), {
        'type': 'remote-image',
        'version': 1,
        'resourceId': 'resource-a',
        'contentVersion': 'observation-1',
        'pageIndex': 0,
        'renditionMaxWidth': 2048,
      });
      final restored = SourcePageLocator.fromJson(remote.toJson());
      expect(restored.matchBaseKey, remote.matchBaseKey);
      expect(restored.renditionMaxWidth, 2048);
      expect(() => restored.crc32, throwsStateError);
      expect(() => restored.archiveOrder, throwsStateError);
      expect(() => restored.entryName, throwsStateError);
      expect(() => restored.uncompressedSize, throwsStateError);
    },
  );

  test('rendition width does not change remote page identity', () {
    const a = SourcePageLocator.remote(
      resourceId: 'resource-a',
      contentVersion: 'v1',
      pageIndex: 8,
      renditionMaxWidth: 1024,
    );
    const b = SourcePageLocator.remote(
      resourceId: 'resource-a',
      contentVersion: 'v1',
      pageIndex: 8,
      renditionMaxWidth: 2048,
    );
    const replaced = SourcePageLocator.remote(
      resourceId: 'resource-a',
      contentVersion: 'v2',
      pageIndex: 8,
    );
    expect(a.matchBaseKey, b.matchBaseKey);
    expect(a.matchBaseKey, isNot(replaced.matchBaseKey));
  });

  test('unsupported or malformed typed locators fail closed', () {
    final valid = const SourcePageLocator.remote(
      resourceId: 'resource-a',
      contentVersion: 'v1',
      pageIndex: 0,
    ).toJson();
    for (final change in <Map<String, Object?>>[
      {'type': 'future-type'},
      {'version': 2},
      {'pageIndex': -1},
      {'pageIndex': 1.5},
      {'resourceId': ''},
      {'contentVersion': ''},
      {'renditionMaxWidth': 0},
      {'renditionMaxWidth': 1.5},
      {'crc32': 0},
      {'entryName': 'fake.jpg'},
    ]) {
      expect(
        () => SourcePageLocator.fromJson({...valid, ...change}),
        throwsFormatException,
      );
    }
  });
}
