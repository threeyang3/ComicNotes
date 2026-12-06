import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/settings/local_storage_service.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary, support, application;
  late Map<StorageCacheKind, DiskCacheActivity> activities;
  late LocalStorageService service;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('manjian-storage-test-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    support = Directory(p.join(temporary.path, 'support'))..createSync();
    application = Directory(p.join(temporary.path, 'Manjian.app'))
      ..createSync();
    activities = {
      for (final kind in StorageCacheKind.values) kind: DiskCacheActivity(),
    };
    service = LocalStorageService(
      supportDirectory: support,
      applicationBundle: application,
      activities: activities,
    );
  });

  File writeFile(Directory base, String relative, int bytes) {
    final file = File(p.join(base.path, relative));
    file.parent.createSync(recursive: true);
    return file..writeAsBytesSync(List.filled(bytes, 42));
  }

  test('partitions logical bytes by the immediate support directory', () async {
    writeFile(application, 'Contents/MacOS/Manjian', 7);
    writeFile(support, 'comicnotes.sqlite', 2);
    writeFile(support, 'comicnotes.sqlite-wal', 3);
    writeFile(support, 'metadata-covers/cover.jpg', 4);
    writeFile(support, 'app-preferences.json', 4);
    writeFile(support, 'documents/volume.cbz', 11);
    writeFile(support, 'documents/covers/example.jpg', 2);
    writeFile(support, 'offline/objects/download.cbz', 17);
    writeFile(support, 'note-attachments/note/image.png', 19);
    writeFile(support, 'covers/cover.jpg', 23);
    writeFile(support, 'remote-pdf-cache/mobi/page.png', 29);
    writeFile(support, 'remote-range-cache/resource/range.bin', 37);
    writeFile(support, 'series-link-icons/website.png', 31);

    final usage = await service.measure();
    expect(usage.installationBytes, 7);
    expect(usage.libraryBytes, 13);
    expect(usage.importedBytes, 13);
    expect(usage.offlineBytes, 17);
    expect(usage.notesBytes, 19);
    expect(usage.cacheBytes, {
      StorageCacheKind.covers: 23,
      StorageCacheKind.remoteDocuments: 29,
      StorageCacheKind.remoteRanges: 37,
      StorageCacheKind.linkIcons: 31,
      StorageCacheKind.webPages: 0,
    });
    expect(usage.totalBytes, 189);
    expect(usage.incomplete, isFalse);
  });

  test(
    'distinguishes absent caches from an unreadable requested root',
    () async {
      final bytes = await LocalStorageService(
        supportDirectory: support,
        activities: activities,
      ).measure();
      expect(bytes.installationBytes, isNull);
      expect(bytes.totalBytes, 0);
      expect(bytes.cacheBytes.values, everyElement(0));
      expect(bytes.incomplete, isFalse);
      expect(
        await service.clearCache(StorageCacheKind.covers),
        CacheCleanupResult.cleared,
      );

      writeFile(support, 'comicnotes.sqlite', 12);
      application.deleteSync();
      final partial = await service.measure();
      expect(partial.installationBytes, isNull);
      expect(partial.libraryBytes, 12);
      expect(partial.totalBytes, 12);
      expect(partial.incomplete, isTrue);
    },
  );

  test(
    'holds new cache users during cleanup and refuses to clear a used cache',
    () async {
      const kind = StorageCacheKind.remoteDocuments;
      final activity = activities[kind]!;
      final original = writeFile(
        support,
        '${kind.directoryName}/source.pdf',
        13,
      );
      final active = await activity.acquire();
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      expect(activity.generation, 0);
      expect(original.existsSync(), isTrue);
      active();
      active();

      final endCleanup = activity.beginCleanup()!;
      var acquired = false;
      final waiting = activity.acquire().then((release) {
        acquired = true;
        return release;
      });
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      expect(acquired, isFalse);
      expect(activity.generation, 1);
      endCleanup();
      endCleanup();
      final endWaiting = await waiting;
      expect(acquired, isTrue);
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      endWaiting();
      expect(await service.clearCache(kind), CacheCleanupResult.cleared);
      expect(original.existsSync(), isFalse);
      expect(activity.generation, 2);
    },
  );

  test(
    'clears remote reading ranges independently after all cache users close',
    () async {
      const kind = StorageCacheKind.remoteRanges;
      final activity = activities[kind]!;
      final cachedRange = writeFile(
        support,
        '${kind.directoryName}/resource/range.bin',
        23,
      );
      final retained = [
        writeFile(support, 'remote-pdf-cache/book.pdf', 17),
        writeFile(support, 'documents/book.cbz', 11),
        writeFile(support, 'offline/objects/book.cbz', 13),
        writeFile(support, 'note-attachments/note/image.png', 19),
        writeFile(support, 'comicnotes.sqlite', 7),
      ];
      final firstReader = await activity.acquire();
      addTearDown(firstReader);
      final secondReader = await activity.acquire();
      addTearDown(secondReader);
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      firstReader();
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      expect(activity.generation, 0);
      expect(cachedRange.existsSync(), isTrue);

      secondReader();
      expect(await service.clearCache(kind), CacheCleanupResult.cleared);
      expect(activity.generation, 1);
      expect(cachedRange.existsSync(), isFalse);
      for (final file in retained) {
        expect(file.existsSync(), isTrue, reason: file.path);
      }
      final usage = await service.measure();
      expect(usage.cacheBytes[kind], 0);
      expect(usage.cacheBytes[StorageCacheKind.remoteDocuments], 17);
      expect(usage.libraryBytes, 7);
      expect(usage.importedBytes, 11);
      expect(usage.offlineBytes, 13);
      expect(usage.notesBytes, 19);
    },
  );

  test(
    'range cache sessions protect pending writes and refresh after cleanup',
    () async {
      const kind = StorageCacheKind.remoteRanges;
      final activity = activities[kind]!;
      final cache = PersistentRangeCache(
        Directory(p.join(support.path, kind.directoryName)),
        maxBytes: 1024,
        acquire: activity.acquire,
        generation: () => activity.generation,
      );
      Future<PersistentRangeCacheSession> open() async {
        final session = await cache.open(
          identity: 'source/account/book.cbz',
          revision: 'strong-revision-1',
          length: 16,
          blockSize: 8,
        );
        addTearDown(session.close);
        return session;
      }

      final first = await open();
      final bytes = Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7]);
      first.write(0, bytes);
      final closing = first.close();
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      await closing;

      final reopened = await open();
      expect(await reopened.read(0, bytes.length), bytes);
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      await reopened.close();
      expect((await service.measure()).cacheBytes[kind], greaterThan(0));
      expect(await service.clearCache(kind), CacheCleanupResult.cleared);

      final afterCleanup = await open();
      expect(await afterCleanup.read(0, bytes.length), isNull);
      afterCleanup.write(1, bytes);
      await afterCleanup.close();

      final regenerated = await open();
      expect(await regenerated.read(0, bytes.length), isNull);
      expect(await regenerated.read(1, bytes.length), bytes);
      await regenerated.close();
      expect(await service.clearCache(kind), CacheCleanupResult.cleared);
    },
  );

  test(
    'clearing remote ranges makes the next reader fetch its bytes again',
    () async {
      const kind = StorageCacheKind.remoteRanges;
      final activity = activities[kind]!;
      final cache = PersistentRangeCache(
        Directory(p.join(support.path, kind.directoryName)),
        maxBytes: 1024,
        acquire: activity.acquire,
        generation: () => activity.generation,
      );
      CachedRandomAccessDataSource open(_VersionedRangeSource source) {
        final reader = CachedRandomAccessDataSource(
          source,
          blockSize: 4,
          maxCachedBytes: 8,
          persistentCache: cache,
          persistentIdentity: 'account:file',
        );
        addTearDown(reader.close);
        return reader;
      }

      final coldSource = _VersionedRangeSource();
      final cold = open(coldSource);
      expect(await cold.read(0, 4), [0, 1, 2, 3]);
      expect(coldSource.reads, 1);
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      await cold.close();

      final warmSource = _VersionedRangeSource();
      final warm = open(warmSource);
      expect(await warm.read(0, 4), [0, 1, 2, 3]);
      expect(warmSource.revisionChecks, 1);
      expect(warmSource.reads, 0);
      expect(await service.clearCache(kind), CacheCleanupResult.busy);
      await warm.close();
      expect(await service.clearCache(kind), CacheCleanupResult.cleared);

      final refreshedSource = _VersionedRangeSource();
      final refreshed = open(refreshedSource);
      expect(await refreshed.read(0, 4), [0, 1, 2, 3]);
      expect(refreshedSource.revisionChecks, 1);
      expect(refreshedSource.reads, 1);
      await refreshed.close();
    },
  );

  test(
    'rejects cache-root links and never follows nested links',
    () async {
      final protected = [
        writeFile(support, 'documents/book.cbz', 11),
        writeFile(support, 'offline/objects/book.cbz', 13),
        writeFile(support, 'note-attachments/image.png', 17),
        writeFile(support, 'comicnotes.sqlite', 19),
        writeFile(support, 'metadata-covers/cover.jpg', 23),
        writeFile(support, 'organization-covers/cover.jpg', 29),
        writeFile(support, 'series-link-icons/favicon.png', 31),
        writeFile(temporary, 'outside/user-file', 37),
      ];
      final cacheFile = writeFile(support, 'covers/volume.jpg', 5);
      final rootLink = Link(p.join(support.path, 'remote-pdf-cache'));
      rootLink.createSync(p.join(support.path, 'documents'));
      Link(
        p.join(support.path, 'covers', 'another-directory'),
      ).createSync(p.join(temporary.path, 'outside'));
      Link(
        p.join(support.path, 'covers', 'another-file'),
      ).createSync(protected[2].path);
      Link(
        p.join(application.path, 'linked-file'),
      ).createSync(protected[3].path);

      final before = await service.measure();
      expect(before.cacheBytes[StorageCacheKind.covers], 5);
      expect(before.cacheBytes[StorageCacheKind.remoteDocuments], 0);
      expect(before.installationBytes, 0);
      expect(
        await service.clearCache(StorageCacheKind.remoteDocuments),
        CacheCleanupResult.incomplete,
      );
      expect(rootLink.existsSync(), isTrue);
      expect(
        await service.clearCache(StorageCacheKind.covers),
        CacheCleanupResult.cleared,
      );
      expect(cacheFile.existsSync(), isFalse);
      for (final file in protected) {
        expect(file.existsSync(), isTrue, reason: file.path);
      }
      final after = await service.measure();
      expect(after.totalBytes, before.totalBytes - 5);
    },
    skip: Platform.isWindows,
  );

  test('does not operate through a support-directory link', () async {
    final cache = writeFile(support, 'covers/cover.png', 7);
    final alias = Link(p.join(temporary.path, 'alias'))
      ..createSync(support.path);
    final aliased = LocalStorageService(
      supportDirectory: Directory('${alias.path}${p.separator}'),
      activities: activities,
    );
    final usage = await aliased.measure();
    expect(usage.incomplete, isTrue);
    expect(usage.totalBytes, 0);
    expect(
      await aliased.clearCache(StorageCacheKind.covers),
      CacheCleanupResult.incomplete,
    );
    expect(cache.existsSync(), isTrue);
  }, skip: Platform.isWindows);
}

class _VersionedRangeSource implements InitialSourceRevision {
  final _bytes = Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7]);
  int reads = 0, revisionChecks = 0;
  bool _closed = false;

  @override
  String get identifier => 'remote:book.cbz';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<String?> initialContentRevision() async {
    if (_closed) throw StateError('Source is closed');
    revisionChecks++;
    return 'strong-revision-1';
  }

  @override
  Future<int> length() async {
    if (_closed) throw StateError('Source is closed');
    return _bytes.length;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (_closed) throw StateError('Source is closed');
    reads++;
    final end = offset + maxLength;
    return _bytes.sublist(offset, end < _bytes.length ? end : _bytes.length);
  }

  @override
  Future<void> close() async => _closed = true;
}
