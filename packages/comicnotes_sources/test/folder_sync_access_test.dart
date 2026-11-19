import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  for (final incremental in [false, true]) {
    test('exchanges file-backed snapshots (incremental=$incremental)', () async {
      final folder = await Directory.systemTemp.createTemp(
        'manjian-sync-folder.',
      );
      addTearDown(() => folder.delete(recursive: true));
      await HttpOverrides.runZoned(() async {
        final first = _source(folder, 'first');
        final second = _source(folder, 'second');
        addTearDown(first.dispose);
        addTearDown(second.dispose);
        final publisher = first.syncStorage(
          WebDavStorageSource.root,
          incremental: incremental,
        );
        final receiver = second.syncStorage(
          WebDavStorageSource.root,
          incremental: incremental,
        );
        await publisher.ensureDirectories();
        await receiver.ensureDirectories();

        const manifest =
            'manjian-progress-10000000-0101-4040-8080-111111111111.json';
        expect(await receiver.readManifest(manifest), isNull);
        final firstVersion = Uint8List.fromList(
          utf8.encode('{"note":"first"}'),
        );
        final secondVersion = Uint8List.fromList(
          utf8.encode('{"note":"second"}'),
        );
        await publisher.writeManifest(manifest, firstVersion);
        expect(await receiver.listManifests(), [manifest]);
        expect(await receiver.readManifest(manifest), firstVersion);
        await publisher.writeManifest(
          manifest,
          secondVersion,
          replaceExisting: true,
        );
        expect(await receiver.readManifest(manifest), secondVersion);

        const readingData =
            'manjian-reading-data-10000000-0101-4040-8080-111111111111.json';
        await publisher.writeReadingDataManifest(readingData, firstVersion);
        final listed = await receiver.listSyncManifests();
        expect(listed.library, [manifest]);
        expect(listed.readingData, [readingData]);
        expect(
          await receiver.readReadingDataManifest(readingData),
          firstVersion,
        );
        await publisher.writeReadingDataManifest(
          readingData,
          secondVersion,
          replaceExisting: true,
        );
        expect(
          await receiver.readReadingDataManifest(readingData),
          secondVersion,
        );
        expect(() => receiver.readManifest(readingData), throwsArgumentError);
        expect(
          () => receiver.readReadingDataManifest(manifest),
          throwsArgumentError,
        );

        const personalData =
            'manjian-personal-data-10000000-0101-4040-8080-111111111111.json';
        await publisher.writePersonalDataManifest(personalData, firstVersion);
        expect((await receiver.listSyncManifests()).personalData, [
          personalData,
        ]);
        expect(
          await receiver.readPersonalDataManifest(personalData),
          firstVersion,
        );
        await publisher.writePersonalDataManifest(
          personalData,
          secondVersion,
          replaceExisting: true,
        );
        expect(
          await receiver.readPersonalDataManifest(personalData),
          secondVersion,
        );
        expect(() => receiver.readManifest(personalData), throwsArgumentError);
        expect(
          () => receiver.readPersonalDataManifest(readingData),
          throwsArgumentError,
        );
        expect(
          () => receiver.writePersonalDataManifest(
            '../$personalData',
            firstVersion,
          ),
          throwsArgumentError,
        );

        final screenshot = Uint8List.fromList([1, 2, 3, 4, 5]);
        final digest = sha256.convert(screenshot).toString();
        await receiver.writeImage(digest, screenshot);
        expect(await publisher.readImage(digest), screenshot);
        final directory = p.join(
          folder.path,
          incremental
              ? WebDavSyncStorage.incrementalDirectoryName
              : WebDavSyncStorage.compatibleDirectoryName,
        );
        final asset = File(p.join(directory, 'images', '$digest.png'));
        expect(await asset.readAsBytes(), screenshot);
        await asset.writeAsBytes([9]);
        await expectLater(
          publisher.readImage(digest),
          throwsA(
            isA<SourceException>().having(
              (error) => error.kind,
              'kind',
              SourceErrorKind.integrity,
            ),
          ),
        );
        expect(
          await Directory(directory)
              .list(recursive: true)
              .where(
                (entity) =>
                    p.basename(entity.path).startsWith('manjian-pending-'),
              )
              .isEmpty,
          isTrue,
        );
      }, createHttpClient: (_) => fail('Folder sync created an HTTP client.'));
    });
  }

  test('keeps access failures distinct from a missing manifest', () async {
    final folder = await Directory.systemTemp.createTemp(
      'manjian-sync-folder.',
    );
    addTearDown(() => folder.delete(recursive: true));
    final source = WebDavStorageSource.forFolderSync(
      id: const SourceId('failure'),
      folder: _LocalFolder(folder, failRead: true),
    );
    addTearDown(source.dispose);
    final sync = source.syncStorage(WebDavStorageSource.root);
    const manifest =
        'manjian-progress-10000000-0101-4040-8080-111111111111.json';
    await expectLater(
      sync.readManifest(manifest),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.unavailable,
        ),
      ),
    );
    final cancellation = CancellationController()..cancel();
    await expectLater(
      sync.readManifest(manifest, cancellation: cancellation.token),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    );
  });
}

WebDavStorageSource _source(Directory folder, String id) =>
    WebDavStorageSource.forFolderSync(
      id: SourceId(id),
      folder: _LocalFolder(folder),
    );

final class _LocalFolder implements SyncFolderAccess {
  const _LocalFolder(this.root, {this.failRead = false});

  final Directory root;
  final bool failRead;

  String _path(List<String> segments) => p.joinAll([root.path, ...segments]);

  @override
  Future<List<SyncFolderEntry>?> list(List<String> path) async {
    final directory = Directory(_path(path));
    if (!await directory.exists()) return null;
    return [
      await for (final entry in directory.list())
        SyncFolderEntry(
          p.basename(entry.path),
          directory: entry is Directory,
          size: entry is File ? await entry.length() : null,
        ),
    ];
  }

  @override
  Future<Uint8List?> read(List<String> path, {required int maxBytes}) async {
    if (failRead) throw const FileSystemException('Folder access revoked');
    final file = File(_path(path));
    if (!await file.exists()) return null;
    final handle = await file.open();
    try {
      final bytes = await handle.read(maxBytes + 1);
      if (bytes.length > maxBytes)
        throw const FileSystemException('File limit exceeded');
      return bytes;
    } finally {
      await handle.close();
    }
  }

  @override
  Future<bool> createDirectory(List<String> path) async {
    final directory = Directory(_path(path));
    if (await directory.exists()) return false;
    await directory.create();
    return true;
  }

  @override
  Future<bool> write(
    List<String> path,
    Uint8List bytes, {
    required bool createOnly,
  }) async {
    final file = File(_path(path));
    if (createOnly && await file.exists()) return false;
    await file.writeAsBytes(bytes);
    return true;
  }

  @override
  Future<bool> move(
    List<String> from,
    List<String> to, {
    required bool overwrite,
  }) async {
    final file = File(_path(to));
    if (!overwrite && await file.exists()) return false;
    await File(_path(from)).rename(file.path);
    return true;
  }

  @override
  Future<bool> delete(List<String> path) async {
    final file = File(_path(path));
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }
}
