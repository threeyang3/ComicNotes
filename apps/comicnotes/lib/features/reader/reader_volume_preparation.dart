import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/painting.dart';

List<int> _firstScreenPages(
  ComicDocument document, {
  required int page,
  required ReaderPreferences preferences,
  List<int> standalonePages = const [],
}) {
  final pageCount = document.pageCount;
  if (page < 0 || page >= pageCount) {
    throw RangeError.range(page, 0, pageCount - 1, 'page');
  }
  // Start source reads in page order regardless of the visual reading direction.
  final layout = ReaderLayoutEngine(
    mode: preferences.doublePage && preferences.layout != 'continuous'
        ? ReaderPageMode.double
        : ReaderPageMode.single,
    coverAlone: preferences.coverAlone,
    standalonePages: standalonePages,
  );
  return layout.pageIndicesFor(page, pageCount: pageCount);
}

/// Choose one quality for the whole spread. A tiny divider must not force
/// an original scan on the other side of the viewport.
int firstScreenPageBytes(
  ComicDocument document, {
  required int page,
  required ReaderPreferences preferences,
  required List<int> standalonePages,
}) => _firstScreenPages(
  document,
  page: page,
  preferences: preferences,
  standalonePages: standalonePages,
).map((index) => document.pageAt(index).size).reduce(math.max);

/// Prepare only the visible spread, with at most two operations in flight.
/// Future.wait is deliberately not eagerError: all reads must settle before a
/// failed/cancelled preparation returns ownership for the caller's cleanup.
Future<Map<int, Uint8List>> prepareVolumeFirstScreen(
  ComicDocument document, {
  required int page,
  required ReaderPreferences preferences,
  required Size viewport,
  required double devicePixelRatio,
  Map<PageId, ReaderPageRotation> pageRotations = const {},
  required CancellationToken cancellation,
  List<int> standalonePages = const [],
  Map<int, Uint8List> availablePages = const {},
  Future<void>? foreground,
  int? screenWidth,
}) async {
  cancellation.throwIfCancelled();
  final pages = _firstScreenPages(
    document,
    page: page,
    preferences: preferences,
    standalonePages: standalonePages,
  );
  final continuous = preferences.layout == 'continuous';
  // Source order, including RTL spreads. Never request another image on the
  // client; only the last visible page may suggest its immediate successor.
  final next = pages.last + 1;
  final scaled = screenWidth != null && screenWidth != 0;
  final slot = Size(
    continuous ? math.min(viewport.width, 1100) : viewport.width / pages.length,
    viewport.height,
  );
  final fit = continuous
      ? BoxFit.fitWidth
      : ReaderFit.values.byName(preferences.fit).boxFit;
  final providers = <ImageProvider>[];
  try {
    Future<MapEntry<int, Uint8List>> prepare(int index) => _preparePage(
      document,
      index,
      readerViewportDecode(
        slot,
        devicePixelRatio: devicePixelRatio,
        fit: fit,
        rotated:
            pageRotations[document.pageAt(index).id]?.quarterTurns.isOdd ??
            false,
        splitWide:
            !continuous && !preferences.doublePage && preferences.splitWide,
      ),
      cancellation,
      availablePages[index],
      providers,
      scaled ? screenWidth : null,
      scaled && index == pages.last && next < document.pageCount ? next : null,
    );
    // A speculative spread leaves one connection for the visible chapter.
    // Once the user turns, start its other half even if page one is slow.
    // Both paths join the original read and drain before returning ownership.
    final first = prepare(pages.first);
    Future<MapEntry<int, Uint8List>> remaining(int index) async {
      if (foreground != null) {
        await Future.any<void>([first.then<void>((_) {}), foreground]);
      }
      return prepare(index);
    }

    final prepared = await Future.wait([
      first,
      for (final index in pages.skip(1)) remaining(index),
    ]);
    cancellation.throwIfCancelled();
    return Map.fromEntries(prepared);
  } catch (_) {
    for (final provider in providers) {
      unawaited(provider.evict());
    }
    rethrow;
  }
}

Future<MapEntry<int, Uint8List>> _preparePage(
  ComicDocument document,
  int index,
  ReaderViewportDecode target,
  CancellationToken cancellation,
  Uint8List? available,
  List<ImageProvider> providers,
  int? screenWidth,
  int? adjacentPage,
) async {
  cancellation.throwIfCancelled();
  final Uint8List data;
  try {
    data =
        available ??
        await document.readForScreen(
          index,
          screenWidth,
          adjacentPage: adjacentPage,
          cancellation: cancellation,
        );
  } on SourceException {
    rethrow;
  } on ComicDocumentFingerprintMismatch {
    rethrow;
  } catch (_) {
    throw ComicDocumentException(tr('页面读取或显示失败，文件可能已损坏。请重试或选择其他文件。'));
  }
  cancellation.throwIfCancelled();
  final provider = readerViewportImageProvider(data, target);
  providers.add(provider);
  final stream = provider.resolve(ImageConfiguration.empty);
  final decoded = Completer<void>();
  final listener = ImageStreamListener(
    (frame, _) {
      frame.dispose();
      if (!decoded.isCompleted) decoded.complete();
    },
    onError: (_, _) {
      if (!decoded.isCompleted) {
        decoded.completeError(
          ComicDocumentException(tr('页面读取或显示失败，文件可能已损坏。请重试或选择其他文件。')),
        );
      }
    },
  );
  decoded.future.ignore();
  stream.addListener(listener);
  try {
    await cancellation.wait(decoded.future);
  } catch (_) {
    unawaited(provider.evict());
    rethrow;
  } finally {
    stream.removeListener(listener);
  }
  if (cancellation.isCancelled) {
    unawaited(provider.evict());
    cancellation.throwIfCancelled();
  }
  return MapEntry(index, data);
}

/// The reader consumes prepared bytes once. A warming read can be shared
/// independently of any caller's cancellation token.
class PreparedVolumeDocument extends ComicDocument
    implements
        ComicPresentation,
        ComicInfoDocument,
        DeferredComicInfoDocument,
        ComicReadShutdown,
        ArchiveScreenDocument,
        RemoteReadThroughput,
        CancellableComicPageReads {
  PreparedVolumeDocument(
    this._inner,
    Map<int, Uint8List> firstScreen, {
    this.preparedScreenWidth,
  }) {
    for (final entry in firstScreen.entries) {
      _checkPage(entry.key);
      // A prepared rendition is only handed to the display cache. Raw reads
      // (notably annotation exports) must always see the original entry.
      final original =
          preparedScreenWidth == null ||
          preparedScreenWidth == 0 ||
          ComicScreenRead.usedOriginalFallback(entry.value);
      (original ? _ready : _displayOnly)[entry.key] = entry.value;
    }
  }

  PreparedVolumeDocument.warming(
    this._inner, {
    required int page,
    required ReaderPreferences preferences,
    List<int> standalonePages = const [],
  }) : preparedScreenWidth = null {
    for (final index in _firstScreenPages(
      _inner,
      page: page,
      preferences: preferences,
      standalonePages: standalonePages,
    )) {
      final read = _firstScreen[index] = _startRead(
        index,
        () => _inner.readPage(index),
      );
      read.then((bytes) {
        if (identical(_firstScreen[index], read)) {
          _firstScreen.remove(index);
          _ready[index] = bytes;
        }
      }).ignore();
    }
  }

  final ComicDocument _inner;
  final int? preparedScreenWidth;
  final _displayOnly = <int, Uint8List>{};
  @override
  ArchiveScreenSource? get archiveScreenSource =>
      _readsStopped ? null : _inner.screenSource;
  final _firstScreen = <int, Future<Uint8List>>{};
  final _ready = <int, Uint8List>{};

  /// Transfer only finished pages. In-flight reads and failures still
  /// belong to their original future and remain available to the viewport.
  Map<int, Uint8List> takeInitialPages() {
    _ensureOpen();
    final pages = <int, Uint8List>{..._ready, ..._displayOnly};
    _displayOnly.clear();
    _ready.clear();
    return pages;
  }

  final _inFlight = <Object, Future<Uint8List>>{};
  static final _coverKey = Object();
  bool _readsStopped = false;
  Completer<void>? _drained;
  Future<void>? _closing;

  @override
  int? get recentBytesPerSecond => switch (_inner) {
    final RemoteReadThroughput meter when !_readsStopped =>
      meter.recentBytesPerSecond,
    _ => null,
  };

  @override
  DocumentId get id => _inner.id;
  @override
  String get fingerprint => _inner.fingerprint;
  @override
  int get pageCount => _inner.pageCount;
  @override
  ComicPage pageAt(int index) => _inner.pageAt(index);
  @override
  List<ComicPage> get pages => _inner.pages;
  @override
  List<DocumentPage> get documentPages => _inner.documentPages;
  @override
  ComicInfo? get embeddedComicInfo => _inner.embeddedComicInfo;
  @override
  Future<ComicInfo?> loadComicInfo() => _inner.loadComicInfo();
  @override
  Future<ComicInfoLoadResult> loadComicInfoResult({bool retry = false}) =>
      _inner.loadComicInfoResult(retry: retry);
  @override
  bool get hasDeferredComicInfo => _inner.hasDeferredComicInfo;
  @override
  bool get rightToLeft => _inner.prefersRightToLeft;

  void _checkPage(int index) {
    if (index < 0 || index >= pageCount) {
      throw RangeError.range(index, 0, pageCount - 1, 'index');
    }
  }

  void _ensureOpen() {
    if (_readsStopped) throw StateError('Prepared document is closed');
    // Prepared bytes are outside the normal reader/source wrappers. Even a
    // completed warm-up must respect a source session that was revoked later.
    var inner = _inner;
    while (true) {
      if (inner is LeasedDocument) {
        inner = inner.inner;
      } else if (inner is SessionDocument) {
        inner.session.check();
        inner = inner.inner;
      } else if (inner is PreparedVolumeDocument) {
        inner._ensureOpen();
        return;
      } else {
        return;
      }
    }
  }

  Future<Uint8List> _startRead(Object key, Future<Uint8List> Function() read) {
    _ensureOpen();
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final completion = Completer<Uint8List>();
    final operation = completion.future;
    // Register before invoking an upstream that can throw synchronously or
    // return SynchronousFuture. Cleanup never captures an unassigned future.
    _inFlight[key] = operation;
    operation.ignore();
    unawaited(_performRead(key, completion, read));
    return operation;
  }

  Future<void> _performRead(
    Object key,
    Completer<Uint8List> completion,
    Future<Uint8List> Function() read,
  ) async {
    try {
      final bytes = await read();
      _ensureOpen();
      completion.complete(bytes);
    } catch (error, stack) {
      completion.completeError(error, stack);
    } finally {
      if (identical(_inFlight[key], completion.future)) _inFlight.remove(key);
      if (_inFlight.isEmpty) _drained?.complete();
    }
  }

  @override
  Future<Uint8List> readCover() async {
    _ensureOpen();
    return _startRead(_coverKey, _inner.coverBytes);
  }

  @override
  CancellableComicPageRead? get cancellablePageRead =>
      _inner.cancellablePageRead == null ? null : _readPage;

  @override
  Future<Uint8List> readPage(int index) => _readPage(index, null);

  Future<Uint8List> _readPage(
    int index,
    CancellationToken? cancellation,
  ) async {
    _ensureOpen();
    _checkPage(index);
    cancellation?.throwIfCancelled();
    final cached = _ready.remove(index);
    if (cached != null) return cached;
    final prepared = _firstScreen.remove(index);
    // Ordinary cancellable reads belong to one caller. A retry must be able
    // to start while the cancelled call still drains. Only a caller-independent
    // read (such as warm-up) can be shared safely here.
    final operation =
        prepared ??
        _inFlight[index] ??
        _startRead(
          cancellation == null ? index : Object(),
          () => cancellation == null
              ? _inner.readPage(index)
              : _inner.cancellablePageRead!(index, cancellation),
        );
    final bytes = await (cancellation?.wait(operation) ?? operation);
    _ensureOpen();
    return bytes;
  }

  @override
  void stopPendingReads() {
    if (_readsStopped) return;
    _readsStopped = true;
    _firstScreen.clear();
    _displayOnly.clear();
    _ready.clear();
    _inner.stopPendingReads();
  }

  @override
  Future<void> close() {
    final closing = _closing;
    if (closing != null) return closing;
    final completion = Completer<void>();
    // Publish before stopping reads so every caller joins the same close.
    _closing = completion.future;
    unawaited(_finishClose(completion));
    return completion.future;
  }

  Future<void> _finishClose(Completer<void> completion) async {
    try {
      try {
        stopPendingReads();
      } finally {
        // Closing only needs completion. A page error belongs to the reader
        // that requested it, which can be running in a different error zone.
        if (_inFlight.isNotEmpty) {
          _drained = Completer<void>();
          await _drained!.future;
        }
        await _inner.close();
      }
      completion.complete();
    } catch (error, stack) {
      completion.completeError(error, stack);
    } finally {
      _inFlight.clear();
    }
  }
}
