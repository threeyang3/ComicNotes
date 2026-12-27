import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationToken;

abstract class ComicDocument {
  DocumentId get id;
  String get fingerprint;
  int get pageCount => pages.length;
  ComicPage pageAt(int index) => pages[index];
  List<ComicPage> get pages;
  List<DocumentPage> get documentPages;
  Future<Uint8List> readPage(int index);
  FutureOr<void> close();
}

/// Optional first phase of close. Cancel queued reads and keep resources
/// available to running reads until [ComicDocument.close] drains them.
abstract interface class ComicReadShutdown {
  /// Safe to call again. [ComicDocument.close] still owns drain and release.
  void stopPendingReads();
}

extension ComicReadShutdownAccess on ComicDocument {
  void stopPendingReads() {
    final document = this;
    if (document is ComicReadShutdown) {
      (document as ComicReadShutdown).stopPendingReads();
    }
  }
}

typedef CancellableComicPageRead =
    Future<Uint8List> Function(int page, CancellationToken cancellation);

/// Optional capability for stopping work that no longer has a page consumer.
abstract interface class CancellableComicPageReads {
  CancellableComicPageRead? get cancellablePageRead;
}

extension ComicPageReadAccess on ComicDocument {
  CancellableComicPageRead? get cancellablePageRead => switch (this) {
    final CancellableComicPageReads document => document.cancellablePageRead,
    _ => null,
  };
}

class ImportedComicDocument {
  const ImportedComicDocument({
    required this.document,
    required this.replicaLocation,
  });

  final ComicDocument document;
  final String replicaLocation;
}

class ComicPage {
  const ComicPage({
    required this.id,
    required this.index,
    required this.locator,
    String? sourceName,
    String? name,
    this.chapterResource,
    required this.size,
  }) : sourceName = sourceName ?? name ?? 'page-$index';

  final PageId id;
  final int index;
  final SourcePageLocator locator;
  final String sourceName;

  /// A logical reading resource when it differs from the rendered image.
  final String? chapterResource;
  final int size;

  String get name => sourceName;
}

class ComicDocumentException implements Exception {
  const ComicDocumentException(this.message);

  final String message;

  @override
  String toString() => 'ComicDocumentException: $message';
}

/// A page-level failure with a user-facing message safe to show in the reader.
class ComicPageUnavailable extends ComicDocumentException {
  const ComicPageUnavailable(super.message);
}

class ComicDocumentFingerprintMismatch extends ComicDocumentException {
  const ComicDocumentFingerprintMismatch({
    required this.expected,
    required this.actual,
  }) : super('The CBZ source changed since it was added to the library');

  final String expected;
  final String actual;
}

/// Optional presentation hints; identity and reading pages remain independent
/// of a dedicated cover resource.
abstract interface class ComicPresentation {
  bool get rightToLeft;
  Future<Uint8List> readCover();
}

extension ComicPresentationAccess on ComicDocument {
  bool get prefersRightToLeft =>
      this is ComicPresentation && (this as ComicPresentation).rightToLeft;
  Future<Uint8List> coverBytes() => this is ComicPresentation
      ? (this as ComicPresentation).readCover()
      : readPage(0);
}

/// Metadata and navigation supplied with a comic document.
class ComicInfo {
  const ComicInfo({
    this.title,
    this.series,
    this.number,
    this.issue,
    this.comicInfoVolume,
    this.genres,
    this.tags,
    this.readingDirection,
    this.extraMetadata = const {},
    this.mangaTag,
    this.publicationFormat,
    this.writer,
    this.penciller,
    this.translator,
    this.publisher,
    this.imprint,
    this.edition,
    this.summary,
    this.gtin,
    this.web,
    this.languageIso,
    this.originalTitle,
    this.originalLanguageIso,
    this.isManga = false,
    this.releaseDate,
    this.originalReleaseDate,
    this.chapters = const [],
  });

  final String? title;
  final String? series;
  final String? number;
  final String? issue, comicInfoVolume, genres, tags, readingDirection;
  final Map<String, String> extraMetadata;

  /// Only the validated, file-bound companion can carry history across exports.
  final Map<String, dynamic>? mangaTag;

  /// An explicit ComicInfo Format or Type label, independent of file format.
  final String? publicationFormat;
  final String? writer;
  final String? penciller;
  final String? translator;
  final String? publisher;
  final String? imprint;
  final String? edition;
  final String? summary;
  final String? gtin;
  final String? web;
  final String? languageIso;
  final String? originalTitle;
  final String? originalLanguageIso;

  /// Whether ComicInfo explicitly identifies the archive as manga.
  final bool isManga;
  final DateTime? releaseDate;
  final DateTime? originalReleaseDate;
  final List<ComicChapter> chapters;
}

class ComicChapter {
  const ComicChapter({
    required this.title,
    required this.pageIndex,
    this.id,
    this.parentId,
    this.number,
    this.fragment,
  });

  final String? id, parentId, number, fragment;

  final String title;

  /// The zero-based index in the document's established reading order.
  final int pageIndex;
}

abstract interface class ComicInfoDocument {
  ComicInfo? get embeddedComicInfo;
}

enum ComicInfoLoadStatus { loaded, absent, failed, cancelled }

/// Usable metadata can accompany any outcome, including an embedded fallback.
typedef ComicInfoLoadResult = ({ComicInfo? info, ComicInfoLoadStatus status});

/// Optional companion metadata can arrive after the document is readable.
abstract interface class DeferredComicInfoDocument {
  Future<ComicInfo?> loadComicInfo();

  /// An explicit retry may replace a failed attempt. Concurrent callers join
  /// the same attempt, and successful or confirmed absent results are reused.
  Future<ComicInfoLoadResult> loadComicInfoResult({bool retry = false});

  /// Reader companions are optional. Even after loading, an absent result
  /// must not be recorded as a verified empty directory by a cache writer.
  bool get hasDeferredComicInfo;
}

extension ComicInfoAccess on ComicDocument {
  ComicInfo? get embeddedComicInfo => this is ComicInfoDocument
      ? (this as ComicInfoDocument).embeddedComicInfo
      : null;

  Future<ComicInfo?> loadComicInfo() => this is DeferredComicInfoDocument
      ? (this as DeferredComicInfoDocument).loadComicInfo()
      : Future.value(embeddedComicInfo);

  Future<ComicInfoLoadResult> loadComicInfoResult({bool retry = false}) {
    final document = this;
    if (document is DeferredComicInfoDocument) {
      return (document as DeferredComicInfoDocument).loadComicInfoResult(
        retry: retry,
      );
    }
    final info = embeddedComicInfo;
    return Future.value((
      info: info,
      status: info == null
          ? ComicInfoLoadStatus.absent
          : ComicInfoLoadStatus.loaded,
    ));
  }

  bool get hasDeferredComicInfo =>
      this is DeferredComicInfoDocument &&
      (this as DeferredComicInfoDocument).hasDeferredComicInfo;
}

/// A transport may offer a screen-sized rendition of a verified ZIP entry.
/// Returning null explicitly permits the ordinary version-pinned page read.
/// Authentication and revision failures must throw, never silently fall back.
abstract interface class ArchiveScreenSource {
  Future<Uint8List?> readScreenEntry(
    SourcePageLocator locator,
    int width, {
    CancellationToken? cancellation,
  });
}

abstract interface class ArchiveScreenDocument {
  ArchiveScreenSource? get archiveScreenSource;
}

/// Optional capabilities of the authenticated file handle. Archive order
/// need not match the reader's natural sort order (or even be contiguous).
abstract interface class ArchiveScreenHintSource
    implements ArchiveScreenSource {
  Future<Uint8List?> readScreenEntryWithHint(
    SourcePageLocator locator,
    int width,
    SourcePageLocator adjacent, {
    CancellationToken? cancellation,
  });
}

abstract interface class ArchiveScreenTransfer {
  int? get screenTransferBytesPerSecond;
}

extension ComicScreenRead on ComicDocument {
  // A prepared spread can mix a rendition with an unsupported entry's
  // original. Mark only those fallback buffers, without retaining them or
  // assuming that the requested width describes both pages.
  static final _fallbacks = Expando<bool>();
  static bool usedOriginalFallback(Uint8List bytes) =>
      _fallbacks[bytes] == true;

  ArchiveScreenSource? get screenSource => switch (this) {
    final ArchiveScreenDocument document => document.archiveScreenSource,
    _ => null,
  };

  int? get screenTransferBytesPerSecond => switch (screenSource) {
    final ArchiveScreenTransfer source => source.screenTransferBytesPerSecond,
    _ => null,
  };

  /// Only display reads may use screen images. The regular document contract
  /// (including covers, notes and exports) continues to return original bytes.
  Future<Uint8List> readForScreen(
    int index,
    int? width, {
    int? adjacentPage,
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (width != null && width != 0) {
      final source = screenSource;
      if (source != null) {
        final locator = pageAt(index).locator;
        final rendered =
            source is ArchiveScreenHintSource &&
                adjacentPage != null &&
                (index - adjacentPage).abs() == 1 &&
                adjacentPage >= 0 &&
                adjacentPage < pageCount
            ? await source.readScreenEntryWithHint(
                locator,
                width,
                pageAt(adjacentPage).locator,
                cancellation: cancellation,
              )
            : await source.readScreenEntry(
                locator,
                width,
                cancellation: cancellation,
              );
        cancellation?.throwIfCancelled();
        if (rendered != null) return rendered;
      }
    }
    final read = cancellablePageRead;
    // An uncancellable source still owns its file until this read settles.
    // In particular, spread preparation must drain both pages before closing.
    final original = read != null && cancellation != null
        ? await read(index, cancellation)
        : await readPage(index);
    cancellation?.throwIfCancelled();
    if (width != null && width != 0) _fallbacks[original] = true;
    return original;
  }
}
