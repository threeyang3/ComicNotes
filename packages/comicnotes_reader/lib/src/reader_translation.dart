import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

/// Display mode for in-page translation bubbles rendered over a comic page.
enum ReaderTranslationOverlayMode {
  /// Hide all in-page translation bubbles and collapsed badges.
  hidden,

  /// Show only the translated text inside each in-page bubble.
  translationOnly,

  /// Show both original source text and translated text inside each bubble.
  bilingual,
}

/// Controls when the compact corner badge (index + hide button) is shown on
/// expanded in-page translation bubbles. Collapsed bubbles always keep their
/// small numbered pill so they can be expanded back.
enum ReaderTranslationBubbleBadgeMode {
  /// Show the corner badge only when hovering a bubble.
  onHover,

  /// Always display the corner badge on expanded bubbles.
  always,

  /// Hide the corner badge on expanded bubbles (tap the bubble to collapse).
  hidden,
}

/// One translated text block rendered over its source region on a comic page.
class ReaderTranslationOverlayEntry {
  const ReaderTranslationOverlayEntry({
    required this.id,
    required this.order,
    required this.region,
    required this.sourceText,
    required this.translatedText,
    this.isManualCorrection = false,
    this.sourceSelection,
  });

  final String id;
  final int order;
  final NormalizedRect region;
  final String sourceText;
  final String translatedText;
  final bool isManualCorrection;

  /// Original OCR selection in page coordinates. Null denotes a whole page.
  /// Multiple blocks may share a selection, and the block box is not the
  /// region used for looking up that selection's OCR cache.
  final NormalizedRect? sourceSelection;

  bool get hasVisibleText =>
      translatedText.trim().isNotEmpty || sourceText.trim().isNotEmpty;

  ReaderTranslationOverlayEntry copyWith({
    int? order,
    NormalizedRect? sourceSelection,
  }) => ReaderTranslationOverlayEntry(
    id: id,
    order: order ?? this.order,
    region: region,
    sourceText: sourceText,
    translatedText: translatedText,
    isManualCorrection: isManualCorrection,
    sourceSelection: sourceSelection ?? this.sourceSelection,
  );
}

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
    this.requestNextSelection,
    this.onOverlayUpdated,
    this.onClearMachineOverlays,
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

  /// Request another region after the current comparison panel has fully
  /// closed. This records an intent only; it does not select a region, read a
  /// page or start OCR. The reader rechecks the source and active aid state
  /// when its onTranslate callback completes before entering selection mode.
  final void Function()? requestNextSelection;

  /// Replaces the bubbles for this selection, including when no current
  /// translations remain. Other selections on the page stay visible.
  final void Function(List<ReaderTranslationOverlayEntry> entries)?
  onOverlayUpdated;

  /// Remove machine results across the document after clearing the local
  /// caches or changing translation engines. Keep the user's corrections.
  final void Function()? onClearMachineOverlays;
}
