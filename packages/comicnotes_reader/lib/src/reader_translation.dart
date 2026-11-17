import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

/// One explicit translation operation on one real page. Coordinates are in the
/// existing unrotated source space, including when the reader shows a half page.
/// This value never owns a document, starts OCR or creates an annotation.
class ReaderTranslationRequest {
  const ReaderTranslationRequest({
    required this.documentId,
    required this.pageId,
    required this.pageIndex,
    required this.quarterTurns,
    required this.region,
    required this.wholePage,
    required this.readPage,
    required this.revealRegion,
    required this.isCurrent,
  });

  final DocumentId documentId;
  final PageId pageId;
  final int pageIndex;
  final int quarterTurns;
  final NormalizedRect region;

  /// A full original page, even during half-page reading.
  final bool wholePage;

  /// Shares the reader's in-flight reads and byte cache. This only reads the
  /// bound page and rejects a request whose reader has moved or closed.
  final Future<Uint8List> Function() readPage;

  /// Call after closing the comparison panel and before its onTranslate future
  /// completes. Reveals a source rectangle without creating a saved note.
  final Future<void> Function(NormalizedRect region) revealRegion;

  /// Focus loss to the comparison panel does not invalidate the request. Page,
  /// document and rotation changes, a new operation and disposal do.
  final bool Function() isCurrent;
}
