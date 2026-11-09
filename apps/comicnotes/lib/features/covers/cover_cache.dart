import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:path/path.dart' as p;

import '../settings/local_storage_service.dart';

enum CoverPriority { normal, foreground }

/// Derived thumbnails only: never changes document/page identity or progress.
/// Uses the normal source opener, so remote reads retain its bounded cache and
/// offline replicas retain the same usage lease as reading.
class CoverCache {
  CoverCache({
    required this.directory,
    required this.openDocument,
    this.prepareDocument,
    this.cacheActivity,
  });
  final String directory;
  final Future<ComicDocument> Function(DocumentId) openDocument;

  /// Only explicit foreground covers may prepare a newly registered book.
  /// Grid thumbnails must not turn a batch import into parallel inspections.
  final Future<Document?> Function(DocumentId)? prepareDocument;
  final DiskCacheActivity? cacheActivity;
  final _pending = <String, _CoverTask>{};
  final _queue = <_CoverTask>[];
  final _cachedReads = <String, Future<File?>>{};
  Future<void>? _cacheReads;
  final _preparedWrites = <String, ({int generation, Future<File?> done})>{};
  static const _thumbnailWidth = 440;
  static const _thumbnailHeight = 660;
  int _generation = 0;
  bool _running = false;
  Completer<void>? _visibleAgain;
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

  Future<File?> load(
    Document document, {
    bool cachedOnly = false,
    CoverPriority priority = CoverPriority.normal,
  }) {
    if (_disposed ||
        (document.needsPreparation &&
            (cachedOnly ||
                priority != CoverPriority.foreground ||
                prepareDocument == null ||
                document.preparationError != null))) {
      return Future.value(null);
    }
    final currentGeneration = generation;
    if (_generation != currentGeneration) {
      _generation = currentGeneration;
      _pending.clear();
    }
    final target = _target(document);
    if (cachedOnly) return _loadCached(target);
    final pending = _pending[target.path];
    if (pending != null) {
      if (priority == CoverPriority.foreground) pending.priority = priority;
      return pending.done.future;
    }
    final task = _CoverTask(document, target, currentGeneration, priority);
    _pending[target.path] = task;
    unawaited(_checkCacheAndQueue(task));
    return task.done.future;
  }

  File _target(Document document) {
    final identity = base64Url.encode(utf8.encode(document.id.value));
    // Fingerprints are part of the cache key, so a new edition cannot silently
    // reuse the previous cover. Encoding also keeps opaque IDs out of paths.
    final revision = base64Url.encode(
      utf8.encode(document.fingerprint ?? 'v1'),
    );
    final key = 'cover-v2-$identity-$revision';
    return File(p.join(directory, '$key.png'));
  }

  bool _current(_CoverTask task) => !_disposed && task.generation == generation;

  Future<void> _checkCacheAndQueue(_CoverTask task) async {
    try {
      if (_visibleAgain != null) await _waitForWindow();
      if (!_current(task)) {
        _complete(task, null);
        return;
      }
      // A cached cover must not wait for another book's network/decompression.
      // Preparation has no trustworthy fingerprint yet, so it skips this probe.
      final cached = task.document.needsPreparation
          ? null
          : await _loadCached(task.target, expectedGeneration: task.generation);
      if (!_current(task) || cached != null) {
        _complete(task, _current(task) ? cached : null);
        return;
      }
      _queue.add(task);
      unawaited(_drain());
    } catch (_) {
      _complete(task, null);
    }
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        if (_visibleAgain != null) await _waitForWindow();
        final urgent = _queue.indexWhere(
          (task) => task.priority == CoverPriority.foreground,
        );
        final task = _queue.removeAt(urgent < 0 ? 0 : urgent);
        File? file;
        try {
          if (_current(task)) file = await _load(task);
        } catch (_) {
          // A failed source/cache must not poison the remaining queue.
        }
        _complete(task, file);
      }
    } finally {
      _running = false;
    }
  }

  void _complete(_CoverTask task, File? file) {
    if (file == null || task.document.needsPreparation) {
      if (identical(_pending[task.target.path], task)) {
        _pending.remove(task.target.path);
      }
    }
    task.done.complete(file);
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
    final result = _storePrepared(
      target,
      bytes,
      expectedGeneration,
      _cachedReads[target.path],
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
      return await _writeThumbnail(bytes, target);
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
    try {
      if (await target.exists()) {
        // Validate cached bytes rather than leaving a permanently broken image.
        // Older caches only bounded width. Resize tall strips from these local
        // bytes, including cache-only requests, without reopening the source.
        return await _writeThumbnail(
          await target.readAsBytes(),
          target,
          reuseIfSized: true,
        );
      }
    } catch (_) {
      // A damaged cache is replaceable; source data is never modified.
    }
    return null;
  }

  Future<File?> _loadCached(File target, {int? expectedGeneration}) async {
    final activity = cacheActivity;
    final release = activity == null ? null : await activity.acquire();
    try {
      return _disposed ||
              (expectedGeneration != null && generation != expectedGeneration)
          ? null
          : await _readCached(target);
    } finally {
      release?.call();
    }
  }

  Future<File?> _load(_CoverTask task) async {
    final activity = cacheActivity;
    bool stillNeeded() => _current(task);
    var document = task.document;
    if (document.needsPreparation) {
      final prepared = await prepareDocument?.call(document.id);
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
        if (cached != null || _disposed) return cached;
        if (_visibleAgain != null) continue;
        return await _createCover(document, target);
      } finally {
        release?.call();
      }
    }
    return null;
  }

  Future<File?> _createCover(Document document, File target) async {
    ComicDocument? opened;
    try {
      opened = await openDocument(document.id);
      if (opened.pageCount == 0) return null;
      return await _writeThumbnail(await opened.coverBytes(), target);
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
  }) async {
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
      codec = await descriptor.instantiateCodec(
        targetWidth: width,
        targetHeight: height,
      );
      if (reuseIfSized &&
          width == descriptor.width &&
          height == descriptor.height) {
        return _disposed ? null : target;
      }
      image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || _disposed) return null;
      await target.parent.create(recursive: true);
      final temporary = File('${target.path}.part');
      try {
        await temporary.writeAsBytes(png.buffer.asUint8List(), flush: true);
        await temporary.rename(target.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
      return target;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  void dispose() {
    setWindowHidden(false);
    _disposed = true;
  }
}

class _CoverTask {
  _CoverTask(this.document, this.target, this.generation, this.priority);

  final Document document;
  final File target;
  final int generation;
  CoverPriority priority;
  final done = Completer<File?>();
}
