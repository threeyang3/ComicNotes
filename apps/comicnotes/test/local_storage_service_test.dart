import 'dart:io';

import 'package:comicnotes/features/settings/local_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary, support, application;
  late Map<StorageCacheKind, DiskCacheActivity> activities;
  late LocalStorageService service;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('manjian-storage-test-');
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

  tearDown(() => temporary.deleteSync(recursive: true));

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
      StorageCacheKind.linkIcons: 31,
    });
    expect(usage.totalBytes, 152);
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
