import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/painting.dart';

List<int> _firstScreenPages(
  ComicDocument document, {
  required int page,
  required ReaderPreferences preferences,
  List<int> standalonePages = const [],
}) {
  final layout = ReaderLayoutEngine(
    mode: preferences.doublePage && preferences.layout != 'continuous'
        ? ReaderPageMode.double
        : ReaderPageMode.single,
    coverAlone: preferences.coverAlone,
    standalonePages: standalonePages,
  );
  final position = layout.positionForPage(page);
  final start = layout.pageAtPosition(position);
  return [
    start,
    if (layout.mode == ReaderPageMode.double &&
        layout.pageAtPosition(position + 1) > start + 1 &&
        start + 1 < document.pageCount)
      start + 1,
  ];
}

/// Validate only the pages that the target viewport will show on entry.
Future<Map<int, Uint8List>> prepareVolumeFirstScreen(
  ComicDocument document, {
  required int page,
  required ReaderPreferences preferences,
  required int decodeWidth,
  required CancellationToken cancellation,
  List<int> standalonePages = const [],
}) async {
  final pages = _firstScreenPages(
    document,
    page: page,
    preferences: preferences,
    standalonePages: standalonePages,
  );
  final bytes = <int, Uint8List>{};
  for (final index in pages) {
    cancellation.throwIfCancelled();
    final Uint8List data;
    try {
      // Keep ownership until any in-flight document read has settled.
      data = await document.readPage(index);
    } on SourceException {
      rethrow;
    } on ComicDocumentFingerprintMismatch {
      rethrow;
    } catch (_) {
      throw const ComicDocumentException('无法读取目标页面。');
    }
    cancellation.throwIfCancelled();
    final provider = readerImageProvider(
      data,
      width: decodeWidth ~/ pages.length,
    );
    final stream = provider.resolve(ImageConfiguration.empty);
    final decoded = Completer<void>();
    final listener = ImageStreamListener(
      (frame, _) {
        frame.dispose();
        if (!decoded.isCompleted) decoded.complete();
      },
      onError: (_, _) {
        if (!decoded.isCompleted) {
          decoded.completeError(const ComicDocumentException('无法显示目标页面。'));
        }
      },
    );
    stream.addListener(listener);
    try {
      await cancellation.wait(decoded.future);
    } finally {
      stream.removeListener(listener);
    }
    bytes[index] = data;
  }
  return bytes;
}

/// The reader cache consumes these bytes once, then owns their normal lifetime.
class PreparedVolumeDocument extends ComicDocument
    implements ComicPresentation, ComicInfoDocument {
  PreparedVolumeDocument(this._inner, Map<int, Uint8List> firstScreen)
    : _firstScreen = firstScreen.map(
        (page, data) => MapEntry(page, Future.value(data)),
      );

  // The initial reader can report its own image errors. Start its visible
  // reads while the launcher restores notes, without waiting to enter the UI.
  PreparedVolumeDocument.warming(
    this._inner, {
    required int page,
    required ReaderPreferences preferences,
    List<int> standalonePages = const [],
  }) : _firstScreen = {
         for (final index in _firstScreenPages(
           _inner,
           page: page,
           preferences: preferences,
           standalonePages: standalonePages,
         ))
           index: Future.sync(() => _inner.readPage(index)),
       } {
    for (final read in _firstScreen.values) {
      // A fast source error can arrive before the reader takes ownership.
      read.ignore();
    }
  }

  final ComicDocument _inner;
  final Map<int, Future<Uint8List>> _firstScreen;

  @override
  DocumentId get id => _inner.id;
  @override
  String get fingerprint => _inner.fingerprint;
  @override
  List<ComicPage> get pages => _inner.pages;
  @override
  List<DocumentPage> get documentPages => _inner.documentPages;
  @override
  ComicInfo? get embeddedComicInfo => _inner.embeddedComicInfo;
  @override
  bool get rightToLeft => _inner.prefersRightToLeft;
  @override
  Future<Uint8List> readCover() => _inner.coverBytes();
  @override
  Future<Uint8List> readPage(int index) async =>
      _firstScreen.remove(index) ?? _inner.readPage(index);
  @override
  Future<void> close() async {
    _firstScreen.clear();
    await _inner.close();
  }
}
