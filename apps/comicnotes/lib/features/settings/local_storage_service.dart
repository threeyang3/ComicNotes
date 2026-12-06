import 'dart:async';
import 'dart:io';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:path/path.dart' as p;

enum StorageCacheKind {
  covers('covers'),
  remoteDocuments('remote-pdf-cache'),
  remoteRanges('remote-range-cache'),
  webPages('web-comic-page-cache'),
  linkIcons('series-link-icons');

  const StorageCacheKind(this.directoryName);

  final String directoryName;
}

/// Coordinates cache access and cleanup within the app's isolate.
class DiskCacheActivity {
  int _users = 0;
  int _generation = 0;
  Completer<void>? _cleanup;

  int get generation => _generation;

  Future<void Function()> acquire() async {
    while (_cleanup != null) {
      await _cleanup!.future;
    }
    _users++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _users--;
    };
  }

  void Function()? beginCleanup() {
    if (_users != 0 || _cleanup != null) return null;
    final cleanup = _cleanup = Completer<void>();
    _generation++;
    return () {
      if (!identical(_cleanup, cleanup)) return;
      _cleanup = null;
      cleanup.complete();
    };
  }
}

enum CacheCleanupResult { cleared, busy, incomplete }

class LocalStorageUsage {
  LocalStorageUsage({
    required this.installationBytes,
    required this.libraryBytes,
    required this.importedBytes,
    required this.offlineBytes,
    required this.notesBytes,
    required Map<StorageCacheKind, int> cacheBytes,
    required this.incomplete,
  }) : cacheBytes = Map.unmodifiable(cacheBytes);

  final int? installationBytes;
  final int libraryBytes;
  final int importedBytes;
  final int offlineBytes;
  final int notesBytes;
  final Map<StorageCacheKind, int> cacheBytes;
  final bool incomplete;

  int get totalBytes =>
      (installationBytes ?? 0) +
      libraryBytes +
      importedBytes +
      offlineBytes +
      notesBytes +
      cacheBytes.values.fold(0, (total, bytes) => total + bytes);
}

class LocalStorageService {
  LocalStorageService({
    required Directory supportDirectory,
    Directory? applicationBundle,
    required Map<StorageCacheKind, DiskCacheActivity> activities,
    DiskCacheBudget? cacheBudget,
    int Function()? readCacheLimitMiB,
    void Function(int)? writeCacheLimitMiB,
  }) : _supportDirectory = _normalized(supportDirectory),
       _applicationBundle = applicationBundle == null
           ? null
           : _normalized(applicationBundle),
       _activities = Map.unmodifiable(activities),
       _cacheBudget = cacheBudget,
       _readCacheLimitMiB = readCacheLimitMiB,
       _writeCacheLimitMiB = writeCacheLimitMiB;

  final Directory _supportDirectory;
  final Directory? _applicationBundle;
  final Map<StorageCacheKind, DiskCacheActivity> _activities;
  final DiskCacheBudget? _cacheBudget;
  final int Function()? _readCacheLimitMiB;
  final void Function(int)? _writeCacheLimitMiB;

  late final webComicPages = PersistentRangeCache(
    Directory(
      p.join(_supportDirectory.path, StorageCacheKind.webPages.directoryName),
    ),
    maxBytes: 256 * 1024 * 1024,
    maxPendingBytes: 20 * 1024 * 1024,
    acquire: _activities[StorageCacheKind.webPages]?.acquire,
    generation: () => _activities[StorageCacheKind.webPages]?.generation ?? 0,
    budget: _cacheBudget,
  );

  int? get automaticCacheLimitMiB => _readCacheLimitMiB?.call();

  Future<void> setAutomaticCacheLimitMiB(int value) async {
    final write = _writeCacheLimitMiB;
    if (write == null) throw StateError('No automatic cache setting');
    write(value);
    await _cacheBudget?.setLimit(
      (automaticCacheLimitMiB ?? value) * 1024 * 1024,
    );
  }

  static Directory _normalized(Directory directory) =>
      Directory(p.normalize(p.absolute(directory.path)));

  Future<LocalStorageUsage> measure() async {
    final meter = _DiskMeter();
    final installationBytes = switch (_applicationBundle) {
      final bundle? => await meter.directoryBytes(bundle),
      null => null,
    };

    // Partition only direct children. A similarly named folder nested within
    // a document, cache, or other subtree belongs to that subtree.
    final byDirectory = <String, int>{};
    var rootFileBytes = 0;
    try {
      if (await _entityType(_supportDirectory.path) ==
          FileSystemEntityType.directory) {
        await for (final entry in _supportDirectory.list(followLinks: false)) {
          if (entry is Directory) {
            byDirectory[p.basename(entry.path)] =
                await meter.directoryBytes(entry) ?? 0;
          } else if (entry is File) {
            rootFileBytes += await meter.fileBytes(entry);
          }
        }
      } else {
        meter.incomplete = true;
      }
    } on FileSystemException {
      meter.incomplete = true;
    }

    final importedBytes = byDirectory.remove('documents') ?? 0;
    final offlineBytes = byDirectory.remove('offline') ?? 0;
    final notesBytes = byDirectory.remove('note-attachments') ?? 0;
    final cacheBytes = {
      for (final kind in StorageCacheKind.values)
        kind: byDirectory.remove(kind.directoryName) ?? 0,
    };
    return LocalStorageUsage(
      installationBytes: installationBytes,
      libraryBytes:
          rootFileBytes +
          byDirectory.values.fold(0, (total, bytes) => total + bytes),
      importedBytes: importedBytes,
      offlineBytes: offlineBytes,
      notesBytes: notesBytes,
      cacheBytes: cacheBytes,
      incomplete: meter.incomplete,
    );
  }

  Future<CacheCleanupResult> clearCache(StorageCacheKind kind) async {
    final activity = _activities[kind];
    if (activity == null) return CacheCleanupResult.incomplete;
    final release = activity.beginCleanup();
    if (release == null) return CacheCleanupResult.busy;

    try {
      if (await _entityType(_supportDirectory.path) !=
          FileSystemEntityType.directory) {
        return CacheCleanupResult.incomplete;
      }
      final cache = Directory(
        p.join(_supportDirectory.path, kind.directoryName),
      );
      final type = await _entityType(cache.path);
      if (type == FileSystemEntityType.notFound) {
        // The type API also returns notFound when lookup fails. Only report
        // an empty cache once its name is absent from a readable parent.
        await for (final entry in _supportDirectory.list(followLinks: false)) {
          if (p.basename(entry.path) == kind.directoryName) {
            return CacheCleanupResult.incomplete;
          }
        }
        await _cacheBudget?.didClear(cache);
        return CacheCleanupResult.cleared;
      }
      if (type != FileSystemEntityType.directory) {
        return CacheCleanupResult.incomplete;
      }
      // Dart's recursive delete removes nested links without visiting targets.
      await cache.delete(recursive: true);
      await _cacheBudget?.didClear(cache);
      return CacheCleanupResult.cleared;
    } on FileSystemException {
      return CacheCleanupResult.incomplete;
    } finally {
      release();
    }
  }
}

Future<FileSystemEntityType> _entityType(String path) =>
    FileSystemEntity.type(path, followLinks: false);

class _DiskMeter {
  bool incomplete = false;

  Future<int> fileBytes(File file) async {
    try {
      return await file.length();
    } on FileSystemException {
      incomplete = true;
      return 0;
    }
  }

  Future<int?> directoryBytes(Directory directory) async {
    var bytes = 0;
    var sawEntry = false;
    try {
      if (await _entityType(directory.path) != FileSystemEntityType.directory) {
        incomplete = true;
        return null;
      }
      await for (final entry in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        sawEntry = true;
        if (entry is File) bytes += await fileBytes(entry);
      }
      return bytes;
    } on FileSystemException {
      incomplete = true;
      return sawEntry ? bytes : null;
    }
  }
}
