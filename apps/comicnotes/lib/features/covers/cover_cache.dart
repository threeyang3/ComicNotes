import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../settings/local_storage_service.dart';

enum CoverPriority { normal, foreground }

/// A view's interest in a cover. Releasing one view leaves other consumers and
/// explicit [CoverCache.load] requests intact.
class CoverRequest {
  CoverRequest._(this.future, this._release);

  final Future<File?> future;
  void Function()? _release;

  void dispose() {
    _release?.call();
    _release = null;
  }
}

/// Derived thumbnails only: never changes document/page identity or progress.
/// Uses the normal source opener, so remote reads retain its bounded cache and
/// offline replicas retain the same usage lease as reading.
class CoverCache {
  CoverCache({
    required this.directory,
    required this.openDocument,
    this.prepareDocument,
    this.cacheActivity,
    this.cacheBudget,
  });
  final String directory;
  final Future<ComicDocument> Function(DocumentId) openDocument;

  /// Optional official catalog thumbnail loader. It never reads comic files.
  Future<Uint8List?> Function(DocumentId)? loadCatalogCover;

  bool _catalog(Document document) =>
      document.id.value.startsWith('opds-') ||
      document.format == DocumentFormat.remotePages;

  /// Only explicit foreground covers may prepare a newly registered book.
  /// Grid thumbnails must not turn a batch import into parallel inspections.
  final Future<Document?> Function(DocumentId)? prepareDocument;
  final DiskCacheActivity? cacheActivity;
  final DiskCacheBudget? cacheBudget;
  final _pending = <String, _CoverTask>{};
  // Warm views can display a known thumbnail immediately. Retain only a small
  // number of file results, never completed tasks, Documents or image bytes.
  final _ready = <String, Future<File?>>{};
  static const _maxReady = 128;
  // Only observations of disposable thumbnails, never original-book identity.
  // Cache-only views still stat the path so replacement/removal is detected,
  // but unchanged files need not reread every byte and rebuild a descriptor.
  final _validated = <String, ({int generation, FileStat stat})>{};
  final _queue = <_CoverTask>[];
  final _cachedReads = <String, Future<File?>>{};
  Future<void>? _cacheReads;
  final _preparedWrites = <String, ({int generation, Future<File?> done})>{};
  final _work = <Future<void>>{};
  static const _thumbnailWidth = 440;
  static const _thumbnailHeight = 660;
  int _generation = 0;
  bool _running = false;
  Completer<void>? _visibleAgain;
  Completer<void>? _sourceWorkResumed;
  bool _disposed = false;

  int get generation => cacheActivity?.generation ?? 0;

  void setWindowHidden(bool hidden) {
    if (_disposed) return;
    if (hidden) {
      _visibleAgain ??= Completer<void>();
    } else {
      final waiting = _visibleAgain;
      _visibleAgain = null;
      waiting?.complete();
    }
  }

  Future<void> _waitForWindow() async {
    while (_visibleAgain != null) {
      await _visibleAgain!.future;
    }
  }

  /// A reader owns the foreground I/O budget even when the library route is
  /// still mounted behind it. Cached thumbnails remain available; only new
  /// archive opens/cover extraction wait. One extraction already in flight may
  /// finish, and prepared import bytes never wait for this lane.
  void setSourceWorkPaused(bool paused) {
    if (_disposed) return;
    if (paused) {
      _sourceWorkResumed ??= Completer<void>();
    } else {
      final waiting = _sourceWorkResumed;
      _sourceWorkResumed = null;
      waiting?.complete();
    }
  }

  Future<File?> load(
    Document document, {
    bool cachedOnly = false,
    CoverPriority priority = CoverPriority.normal,
  }) {
    if (!_canLoad(document, cachedOnly, priority)) {
      return Future.value(null);
    }
    _updateGeneration();
    if (cachedOnly) return _track(_loadCached(_target(document)));
    final ready = _readyResult(_target(document).path);
    if (ready != null) return ready;
    return _request(document, priority, persistent: true).done.future;
  }

  /// Used by mounted cover views. Once all views release their request, queued
  /// source extraction is withdrawn; active source work checks demand between
  /// stages. Disk-cache probes and repairs finish on their separate bounded lane.
  CoverRequest request(
    Document document, {
    bool cachedOnly = false,
    CoverPriority priority = CoverPriority.normal,
  }) {
    if (!_canLoad(document, cachedOnly, priority)) {
      return CoverRequest._(Future.value(null), null);
    }
    _updateGeneration();
    if (cachedOnly) {
      return _protectRequest(_track(_loadCached(_target(document))));
    }
    final ready = _readyResult(_target(document).path);
    if (ready != null) return _protectRequest(ready);
    final consumer = Object();
    final task = _request(document, priority, consumer: consumer);
    return _protectRequest(task.done.future, () {
      task.consumers.remove(consumer);
      if (!task.hasDemand && !task.done.isCompleted) {
        _queue.remove(task);
        _complete(task, null);
      }
    });
  }

  CoverRequest _protectRequest(
    Future<File?> future, [
    void Function()? cancel,
  ]) {
    final budget = cacheBudget;
    if (budget == null) return CoverRequest._(future, cancel);
    var disposed = false;
    void Function()? release;
    return CoverRequest._(
      future.then((file) async {
        if (file == null || disposed) return null;
        final pinned = await budget.protect(file);
        if (disposed) {
          pinned?.call();
          return null;
        }
        release = pinned;
        return pinned == null ? null : file;
      }),
      () {
        disposed = true;
        cancel?.call();
        release?.call();
      },
    );
  }

  Future<Uint8List?> readCachedBytes(Document document) async {
    final request = this.request(document, cachedOnly: true);
    try {
      return await (await request.future)?.readAsBytes();
    } finally {
      request.dispose();
    }
  }

  bool _canLoad(Document document, bool cachedOnly, CoverPriority priority) =>
      !_disposed &&
      (_catalog(document) ||
          !document.needsPreparation ||
          (!cachedOnly &&
              priority == CoverPriority.foreground &&
              prepareDocument != null &&
              document.preparationError == null));

  void _updateGeneration() {
    final currentGeneration = generation;
    if (_generation != currentGeneration) {
      _generation = currentGeneration;
      for (final task in _pending.values.toList()) {
        _complete(task, null);
      }
      _queue.clear();
      _ready.clear();
      _validated.clear();
    }
  }

  Future<File?>? _readyResult(String path) {
    final ready = _ready.remove(path);
    if (cacheBudget?.retains(File(path)) == false) return null;
    if (ready != null) _ready[path] = ready;
    return ready;
  }

  void _remember(File file) {
    _ready.remove(file.path);
    _ready[file.path] = Future.value(file);
    while (_ready.length > _maxReady) {
      _ready.remove(_ready.keys.first);
    }
  }

  _CoverTask _request(
    Document document,
    CoverPriority priority, {
    bool persistent = false,
    Object? consumer,
  }) {
    final target = _target(document);
    final pending = _pending[target.path];
    final task = pending ?? _CoverTask(document, target, generation);
    if (persistent &&
        (task.persistentPriority == null ||
            priority == CoverPriority.foreground)) {
      task.persistentPriority = priority;
    }
    if (consumer != null) task.consumers[consumer] = priority;
    if (pending == null) {
      _pending[target.path] = task;
      unawaited(_track(_checkCacheAndQueue(task)));
    }
    return task;
  }

  Future<T> _track<T>(Future<T> future) {
    late final Future<void> completion;
    completion = future.then<void>(
      (_) {
        _work.remove(completion);
      },
      onError: (Object error, StackTrace stack) {
        _work.remove(completion);
      },
    );
    _work.add(completion);
    return future;
  }

  File _target(Document document) {
    final identity = base64Url.encode(utf8.encode(document.id.value));
    // Fingerprints are part of the cache key, so a new edition cannot silently
    // reuse the previous cover. Encoding also keeps opaque IDs out of paths.
    // A catalog file gains its fingerprint on first read. Its document ID
    // already identifies one concrete version; keep the downloaded thumbnail
    // usable offline across that transition. New versions receive new IDs.
    final catalogFile =
        document.id.value.startsWith('opds-') &&
        document.format != DocumentFormat.remotePages;
    final revision = base64Url.encode(
      utf8.encode(catalogFile ? 'v1' : (document.fingerprint ?? 'v1')),
    );
    final oldKey = 'cover-v2-$identity-$revision';
    // Keep short existing keys. Long fingerprints can exceed the filesystem
    // name limit when '.png.part' is added for the atomic write. Remote PDF
    // thumbnails also need regeneration after the native viewport fit fix.
    final remotePdf =
        !catalogFile &&
        document.fingerprint?.startsWith('pdf-range-v1:') == true;
    final key = remotePdf || oldKey.length + '.png.part'.length > 255
        ? 'cover-v3-${sha256.convert(utf8.encode(oldKey))}'
        : oldKey;
    return File(p.join(directory, '$key.png'));
  }

  bool _current(_CoverTask task) =>
      !_disposed &&
      !task.done.isCompleted &&
      task.hasDemand &&
      task.generation == generation;

  Future<void> _checkCacheAndQueue(_CoverTask task) async {
    try {
      if (_visibleAgain != null) await _waitForWindow();
      if (!_current(task)) {
        _complete(task, null);
        return;
      }
      // A cached cover must not wait for another book's network/decompression.
      // Preparation has no trustworthy fingerprint yet, so it skips this probe.
      final cached = task.document.needsPreparation && !_catalog(task.document)
          ? null
          : await _trace(
              'Cover cache lookup',
              () =>
                  _loadCached(task.target, expectedGeneration: task.generation),
            );
      if (!_current(task) || cached != null) {
        _complete(task, _current(task) ? cached : null);
        return;
      }
      // Catalog artwork is fetched through its own bounded thumbnail path.
      // A library cover miss must never open or prepare the comic body. Keep
      // this guard here so load/request also stay safe before startup hooks
      // attach, while an existing local thumbnail remains usable above.
      if (_catalog(task.document) && loadCatalogCover == null) {
        _complete(task, null);
        return;
      }
      task.waiting = TimelineTask()..start('Cover source queue');
      _queue.add(task);
      unawaited(_track(_drain()));
    } catch (_) {
      _complete(task, null);
    }
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (!_disposed && _queue.isNotEmpty) {
        if (_visibleAgain != null) await _waitForWindow();
        if (_sourceWorkResumed != null) await _sourceWorkResumed!.future;
        if (_disposed || _queue.isEmpty) break;
        // Either condition can change while waiting for the other one.
        if (_visibleAgain != null || _sourceWorkResumed != null) continue;
        final urgent = _queue.indexWhere(
          (task) => task.priority == CoverPriority.foreground,
        );
        final task = _queue.removeAt(urgent < 0 ? 0 : urgent);
        task.finishWaiting();
        File? file;
        try {
          if (_current(task)) file = await _load(task);
        } catch (_) {
          // A failed source/cache must not poison the remaining queue.
        }
        _complete(task, _current(task) ? file : null);
      }
    } finally {
      _running = false;
    }
  }

  void _complete(_CoverTask task, File? file) {
    task.finishWaiting();
    if (identical(_pending[task.target.path], task)) {
      _pending.remove(task.target.path);
    }
    if (!task.done.isCompleted) {
      if (file != null && _current(task)) _remember(file);
      task.done.complete(file);
    }
    task.consumers.clear();
  }

  /// Reuses bytes from an already open, validated import. This deliberately
  /// bypasses the extraction queue: a foreground task may be awaiting that very
  /// import. Version checks and catalog commit must precede this call.
  Future<File?> storePrepared(
    Document document,
    Uint8List bytes, {
    required int expectedGeneration,
  }) {
    if (_disposed ||
        document.needsPreparation ||
        generation != expectedGeneration) {
      return Future.value(null);
    }
    final target = _target(document);
    final pending = _preparedWrites[target.path];
    if (pending != null && pending.generation == expectedGeneration) {
      return pending.done;
    }
    final result = _track(
      _storePrepared(
        target,
        bytes,
        expectedGeneration,
        _cachedReads[target.path],
      ),
    );
    _preparedWrites[target.path] = (
      generation: expectedGeneration,
      done: result,
    );
    unawaited(
      result.then((_) {
        if (identical(_preparedWrites[target.path]?.done, result)) {
          _preparedWrites.remove(target.path);
        }
      }),
    );
    return result;
  }

  Future<File?> _storePrepared(
    File target,
    Uint8List bytes,
    int expectedGeneration,
    Future<File?>? previousRead,
  ) async {
    final activity = cacheActivity;
    final release = activity == null ? null : await activity.acquire();
    try {
      if (_disposed ||
          _visibleAgain != null ||
          generation != expectedGeneration) {
        return null;
      }
      // A legacy thumbnail repair may already be writing this target's .part.
      // Let that read finish before publishing newly prepared bytes.
      if (previousRead != null) {
        final existing = await previousRead;
        if (existing != null) return existing;
      }
      return await _writeThumbnail(
        bytes,
        target,
        stillNeeded: () => !_disposed && generation == expectedGeneration,
      );
    } catch (_) {
      return null;
    } finally {
      release?.call();
    }
  }

  Future<File?> _readCached(File target) async {
    final write = _preparedWrites[target.path];
    if (write != null && write.generation == generation) {
      final file = await write.done;
      if (file != null) return file;
    }
    return _cachedReads.putIfAbsent(target.path, () {
      // Disk probes/legacy thumbnail repair have their own bounded lane. They
      // can pass a slow source open without decoding an entire grid at once.
      final previous = _cacheReads;
      final result = previous == null
          ? _readCachedFile(target)
          : previous.then((_) => _disposed ? null : _readCachedFile(target));
      _cacheReads = result.then<void>((_) {});
      unawaited(
        result.then((_) {
          if (identical(_cachedReads[target.path], result)) {
            _cachedReads.remove(target.path);
          }
        }),
      );
      return result;
    });
  }

  Future<File?> _readCachedFile(File target) async {
    final readingGeneration = generation;
    void Function()? release;
    try {
      release = await cacheBudget?.protect(target);
      final previous = _validated.remove(target.path);
      if (cacheBudget == null || release != null) {
        final before = await target.stat();
        if (before.type != FileSystemEntityType.file ||
            _disposed ||
            generation != readingGeneration) {
          return null;
        }
        if (previous != null &&
            previous.generation == readingGeneration &&
            _sameThumbnail(before, previous.stat)) {
          _validated[target.path] = previous;
          return target;
        }
        if (before.size <= 0 || before.size > 32 * 1024 * 1024) {
          return null;
        }
        // Validate cached bytes rather than leaving a permanently broken image.
        // Older caches only bounded width. Resize tall strips from these local
        // bytes, including cache-only requests, without reopening the source.
        final validated = await _writeThumbnail(
          await target.readAsBytes(),
          target,
          reuseIfSized: true,
          stillNeeded: () => generation == readingGeneration,
        );
        if (validated == null) return null;
        final after = await target.stat();
        if (_disposed || generation != readingGeneration) return null;
        // A repaired or concurrently replaced file gets a fresh validation on
        // its next probe. Never attach an earlier read's proof to new bytes.
        if (_sameThumbnail(before, after)) {
          _validated[target.path] = (
            generation: readingGeneration,
            stat: after,
          );
          while (_validated.length > _maxReady) {
            _validated.remove(_validated.keys.first);
          }
        }
        return validated;
      }
    } catch (_) {
      // A damaged cache is replaceable; source data is never modified.
    } finally {
      release?.call();
    }
    return null;
  }

  static int _writeSeq = 0;

  static bool _sameThumbnail(FileStat a, FileStat b) =>
      a.type == FileSystemEntityType.file &&
      b.type == FileSystemEntityType.file &&
      a.size == b.size &&
      a.modified == b.modified &&
      a.changed == b.changed;

  Future<File?> _loadCached(File target, {int? expectedGeneration}) async {
    final activity = cacheActivity;
    final release = activity == null ? null : await activity.acquire();
    try {
      final file =
          _disposed ||
              (expectedGeneration != null && generation != expectedGeneration)
          ? null
          : await _readCached(target);
      if (file == null) _ready.remove(target.path);
      return file;
    } finally {
      release?.call();
    }
  }

  Future<File?> _load(_CoverTask task) async {
    final activity = cacheActivity;
    bool stillNeeded() => _current(task);
    var document = task.document;
    if (document.needsPreparation && !_catalog(document)) {
      // Covers can be requested during sliver layout. Preparation may notify
      // the library synchronously, so start it after that frame's layout.
      await Future<void>.value();
      if (!stillNeeded()) return null;
      final prepared = await _trace(
        'Cover document preparation',
        () => prepareDocument!(document.id),
      );
      if (prepared == null || prepared.needsPreparation || !stillNeeded()) {
        return null;
      }
      document = prepared;
    }
    final target = _target(document);
    while (stillNeeded()) {
      if (_visibleAgain != null) await _waitForWindow();
      if (!stillNeeded()) break;
      final release = activity == null ? null : await activity.acquire();
      try {
        if (!stillNeeded()) break;
        if (_visibleAgain != null) continue;
        final cached = await _readCached(target);
        if (!stillNeeded()) return null;
        if (cached != null) return cached;
        if (_visibleAgain != null) continue;
        if (_catalog(document)) {
          final bytes = await loadCatalogCover?.call(document.id);
          if (bytes == null || !stillNeeded()) return null;
          return await _writeThumbnail(bytes, target, stillNeeded: stillNeeded);
        }
        return await _createCover(document, target, stillNeeded);
      } finally {
        release?.call();
      }
    }
    return null;
  }

  Future<File?> _createCover(
    Document document,
    File target,
    bool Function() stillNeeded,
  ) async {
    ComicDocument? opened;
    try {
      final active = await _trace(
        'Cover source open',
        () => openDocument(document.id),
      );
      opened = active;
      if (!stillNeeded() || active.pageCount == 0) return null;
      final bytes = await _trace('Cover source read', active.coverBytes);
      if (!stillNeeded()) return null;
      return await _writeThumbnail(bytes, target, stillNeeded: stillNeeded);
    } catch (_) {
      // Cover failure must not block the library or change source availability.
      return null;
    } finally {
      try {
        await opened?.close();
      } catch (_) {}
    }
  }

  Future<File?> _writeThumbnail(
    Uint8List bytes,
    File target, {
    bool reuseIfSized = false,
    bool Function()? stillNeeded,
  }) async {
    bool current() => !_disposed && (stillNeeded?.call() ?? true);
    if (!current()) return null;
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      // Bound both dimensions before decoding. A narrow, long comic page must
      // not turn into a huge thumbnail just to reach the usual cover width.
      final scale = math.min(
        1.0,
        math.min(
          _thumbnailWidth / descriptor.width,
          _thumbnailHeight / descriptor.height,
        ),
      );
      final width = math.max(1, (descriptor.width * scale).round());
      final height = math.max(1, (descriptor.height * scale).round());
      if (reuseIfSized &&
          width == descriptor.width &&
          height == descriptor.height) {
        return current() ? target : null;
      }
      if (!current()) return null;
      image = await _trace('Cover thumbnail decode', () async {
        codec = await descriptor!.instantiateCodec(
          targetWidth: width,
          targetHeight: height,
        );
        return (await codec!.getNextFrame()).image;
      });
      if (!current()) return null;
      final png = await _trace(
        'Cover thumbnail encode',
        () => image!.toByteData(format: ui.ImageByteFormat.png),
      );
      if (png == null || !current()) return null;
      final temporary = File('${target.path}.${_writeSeq++}.part');
      final reservation = await cacheBudget?.reserve(
        target.parent,
        png.lengthInBytes,
      );
      if (cacheBudget != null && reservation == null) return null;
      File? published;
      try {
        await target.parent.create(recursive: true);
        await _trace('Cover thumbnail write', () async {
          await temporary.writeAsBytes(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            flush: true,
          );
          if (current()) published = await temporary.rename(target.path);
        });
      } finally {
        try {
          if (await temporary.exists()) await temporary.delete();
        } on FileSystemException {
          // Best-effort temporary cleanup.
        } finally {
          await reservation?.finish(published: published, staging: temporary);
        }
      }
      return current() ? target : null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  /// Source-extraction requests settle immediately. Existing source I/O and
  /// cache reads cannot be interrupted; await disposal before deleting storage.
  Future<void> dispose() async {
    if (!_disposed) {
      setWindowHidden(false);
      setSourceWorkPaused(false);
      _disposed = true;
      for (final task in _pending.values.toList()) {
        _complete(task, null);
      }
      _queue.clear();
      _ready.clear();
      _validated.clear();
    }
    await Future.wait(_work.toList());
  }
}

class _CoverTask {
  _CoverTask(this.document, this.target, this.generation);

  final Document document;
  final File target;
  final int generation;
  CoverPriority? persistentPriority;
  final consumers = <Object, CoverPriority>{};
  bool get hasDemand => persistentPriority != null || consumers.isNotEmpty;
  CoverPriority get priority =>
      persistentPriority == CoverPriority.foreground ||
          consumers.values.contains(CoverPriority.foreground)
      ? CoverPriority.foreground
      : CoverPriority.normal;
  TimelineTask? waiting;
  final done = Completer<File?>();

  void finishWaiting() {
    waiting?.finish();
    waiting = null;
  }
}

// Async spans appear only when profiling is enabled. No paths, credentials,
// image bytes, or unbounded per-book diagnostic history are retained.
Future<T> _trace<T>(String name, Future<T> Function() operation) async {
  final task = TimelineTask()..start(name);
  try {
    return await operation();
  } finally {
    task.finish();
  }
}
