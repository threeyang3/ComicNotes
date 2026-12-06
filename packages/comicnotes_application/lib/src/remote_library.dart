import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'chapter_source_version.dart';
import 'deferred_remote_companion.dart';
import 'document_factory.dart';
import 'remote_document_cache.dart';
import 'replica_usage.dart';
import 'session_document.dart';
import 'source_registry.dart';

/// Captured synchronously at the operation's invocation, never after queueing.
class SourceBinding {
  SourceBinding(this.registry, this.source);
  final SourceRegistry registry;
  final StorageSource source;
  void check([CancellationToken? cancellation]) {
    cancellation?.throwIfCancelled();
    if (!registry.contains(source.id) ||
        !identical(registry.require(source.id), source)) {
      throw const SourceException(
        kind: SourceErrorKind.cancelled,
        message: 'Source session changed',
        retryable: false,
      );
    }
    if (source is SessionBoundSource)
      (source as SessionBoundSource).session.check();
  }
}

class BrowseDirectory {
  const BrowseDirectory();
  Future<List<SourceEntry>> execute(
    SourceBinding binding,
    SourceLocator locator, {
    required CancellationToken cancellation,
  }) async {
    binding.check(cancellation);
    final entries = await binding.source.list(
      locator,
      cancellation: cancellation,
    );
    binding.check(cancellation);
    return List.unmodifiable(entries);
  }
}

class AddRemotePublication {
  AddRemotePublication({
    required this.catalog,
    required this.validateFirstPage,
    this.inspector = const DefaultDocumentFactory(),
    this.cacheBlockSize = defaultRemoteCacheBlockSize,
    this.cacheMaxBytes = defaultRemoteCacheMaxBytes,
    this.persistentCache,
    this.onPreparedCompanion,
    this.onPreparedMetadata,
  });
  final LibraryCatalog catalog;
  final DocumentInspector inspector;
  final Future<void> Function(Uint8List) validateFirstPage;
  final int cacheBlockSize, cacheMaxBytes;
  final PersistentRangeCache? persistentCache;
  final Future<void> Function(
    LibraryEntry entry,
    SourceBinding binding,
    SourceLocator locator,
    SourceStat stat,
    CancellationToken cancellation,
  )?
  onPreparedCompanion;
  final void Function(DocumentId, String fingerprint, ComicInfo)?
  onPreparedMetadata;

  /// Registration is local-only: no stat, link, archive or image reads.
  Future<RemoteImportResult> register({
    required SourceBinding binding,
    required SourceEntry entry,
    required String title,
    String? originalTitle,
    PublicationId? publicationId,
    PublicationType publicationType = PublicationType.volume,
    int? volumeNumber,
    int? sortOrder,
    bool manualTitle = false,
    String? edition,
    bool editionIsManual = false,
    SeriesId? seriesId,
    String? newSeriesTitle,
    SeriesId? newSeriesId,
    bool notifyNewSeries = true,
    void Function(RemoteImportResult)? onRegistered,
    required CancellationToken cancellation,
  }) async {
    binding.check(cancellation);
    if (entry.kind != SourceEntryKind.file ||
        remoteDocumentFormat(entry.name) == null)
      throw const RemoteImportException('unsupported');
    final prior = catalog.findRemote(binding.source.id, entry.locator);
    if (prior != null && onRegistered == null) {
      return RemoteImportResult(prior, created: false);
    }
    final id = catalog.allocateDocumentId();
    return catalog.importRemote(
      RemoteImport(
        deferred: true,
        document: Document(
          id: id,
          format: remoteDocumentFormat(entry.name)!,
          title: originalTitle ?? title,
          originalFilename: entry.name,
          pageCount: 0,
          expectedRemoteSize: entry.size,
          expectedRemoteRevision: entry.revision,
        ),
        replica: DocumentReplica(
          id: DocumentReplicaId(generateUuidV4()),
          documentId: id,
          sourceId: binding.source.id,
          locator: entry.locator,
          kind: DocumentReplicaKind.remote,
        ),
        pages: const [],
        title: title,
        publicationId: publicationId,
        publicationType: publicationType,
        volumeNumber: volumeNumber,
        sortOrder: sortOrder,
        manualTitle: manualTitle,
        edition: edition,
        editionIsManual: editionIsManual,
        seriesId: seriesId,
        newSeriesTitle: newSeriesTitle,
        newSeriesId: newSeriesId,
        notifyNewSeries: notifyNewSeries,
        onRegistered: onRegistered,
      ),
      beforeCommit: () => binding.check(cancellation),
    );
  }

  Future<RemoteImportResult> execute({
    required SourceBinding binding,
    required SourceEntry entry,
    required String title,
    String? originalTitle,
    int? volumeNumber,
    bool manualTitle = false,
    String? edition,
    bool editionIsManual = false,
    SeriesId? seriesId,
    String? newSeriesTitle,
    Future<void> Function(Document document, Uint8List bytes)? onCoverPrepared,
    required CancellationToken cancellation,
  }) async => (await _prepare(
    binding: binding,
    entry: entry,
    title: title,
    originalTitle: originalTitle,
    volumeNumber: volumeNumber,
    manualTitle: manualTitle,
    edition: edition,
    editionIsManual: editionIsManual,
    seriesId: seriesId,
    newSeriesTitle: newSeriesTitle,
    onCoverPrepared: onCoverPrepared,
    cancellation: cancellation,
    keepOpen: false,
  )).result;

  /// Prepares and hands the same open archive to one foreground reader.
  ///
  /// The caller owns the returned document and must close it. Cancellation or
  /// failure before handoff closes all input, including after a successful
  /// catalog commit; it never rolls that committed registration back.
  Future<({RemoteImportResult result, ComicDocument document})>
  prepareForReading({
    required SourceBinding binding,
    required SourceEntry entry,
    required String title,
    String? originalTitle,
    int? volumeNumber,
    SeriesId? seriesId,
    String? newSeriesTitle,
    Future<void> Function(Document document, Uint8List bytes)? onCoverPrepared,
    ReplicaUsage? usage,
    required CancellationToken cancellation,
    bool deferCompanion = false,
  }) async {
    final prepared = await _prepare(
      binding: binding,
      entry: entry,
      title: title,
      originalTitle: originalTitle,
      volumeNumber: volumeNumber,
      seriesId: seriesId,
      newSeriesTitle: newSeriesTitle,
      onCoverPrepared: onCoverPrepared,
      usage: usage,
      cancellation: cancellation,
      keepOpen: true,
      deferCompanion: deferCompanion,
    );
    return (result: prepared.result, document: prepared.document!);
  }

  Future<({RemoteImportResult result, ComicDocument? document})> _prepare({
    required SourceBinding binding,
    required SourceEntry entry,
    required String title,
    String? originalTitle,
    int? volumeNumber,
    SeriesId? seriesId,
    String? newSeriesTitle,
    Future<void> Function(Document document, Uint8List bytes)? onCoverPrepared,
    ReplicaUsage? usage,
    required CancellationToken cancellation,
    bool manualTitle = false,
    String? edition,
    bool editionIsManual = false,
    required bool keepOpen,
    bool deferCompanion = false,
  }) async {
    void check() => binding.check(cancellation);
    check();
    final format = remoteDocumentFormat(entry.name);
    if (entry.kind != SourceEntryKind.file || format == null) {
      throw const RemoteImportException('unsupported');
    }
    final prior = catalog.findRemote(binding.source.id, entry.locator);
    final before = await binding.source.stat(
      entry.locator,
      cancellation: cancellation,
    );
    check();
    if (before.kind != SourceEntryKind.file)
      throw const RemoteImportException('unsupported');
    _sameVersion(entry.size, entry.revision, before);
    final cache = switch (catalog) {
      DocumentChapterCacheStore store
          when format == DocumentFormat.cbz || format == DocumentFormat.epub =>
        store,
      _ => null,
    };
    ({SourceLocator? locator})? locatedCompanion;
    var chapterVersion = cache == null || deferCompanion
        ? null
        : await _chapterVersion(
            binding,
            entry.locator,
            format,
            before,
            cancellation,
            onRemoteCompanionLocated: (locator) {
              locatedCompanion = (locator: locator);
            },
          );
    check();
    final id = prior?.document.id ?? catalog.allocateDocumentId();
    final raw = await binding.source.openRandomAccess(
      entry.locator,
      cancellation: cancellation,
    );
    RandomAccessDataSource input = raw;
    try {
      check();
      if (chapterVersion != null) {
        try {
          await refreshChapterReadSource(raw, cancellation: cancellation);
        } on SourceException {
          chapterVersion = null;
        }
        check();
      }
      input = cacheRemoteDocumentSource(
        raw,
        sourceId: binding.source.id,
        locator: entry.locator,
        blockSize: cacheBlockSize,
        maxCachedBytes: cacheMaxBytes,
        cancellation: cancellation,
        persistentCache: persistentCache,
      );
    } catch (_) {
      try {
        await raw.close();
      } catch (_) {}
      rethrow;
    }
    // Do not abandon this future on cancellation: a late document still owns
    // its input and must be closed. No library writes occur until it finishes.
    final document = await inspector.inspect(
      id: id,
      format: format,
      source: input,
      pageMap: prior == null ? const [] : catalog.pagesForDocument(id),
      expectedFingerprint: prior?.document.fingerprint,
    );
    var preparedDocument = document;
    var handedOff = false;
    void Function()? release;
    try {
      late RemoteImport data;
      DocumentChapterCacheEntry? chapterCache;
      Uint8List? preparedCover;
      Uint8List? first;
      try {
        check();
        final publication = document.epubPublication;
        if (publication == null) {
          first = await document.readPage(0);
          check();
          await validateFirstPage(first);
        } else {
          // Text chapters are XHTML, not image bytes. Validate the first
          // reading resource through the same bounded manifest-only API.
          await document.readEpubResource(publication.firstReadingPath);
        }
        check();
        if (onCoverPrepared != null) {
          try {
            // Reuse page 0 bytes when the document has no separate cover
            // presentation rather than re-reading/re-rendering page 0.
            preparedCover = first != null && document is! ComicPresentation
                ? first
                : await document.coverBytes();
          } catch (_) {
            // Artwork is derived data; a missing cover cannot fail the import.
          }
          check();
        }
        if (chapterVersion != null) {
          final chapters = await _readChapterCache(
            document,
            binding,
            entry.locator,
            format,
            chapterVersion,
            cancellation,
            locatedCompanion: locatedCompanion,
          );
          chapterCache = chapters.cache;
          preparedDocument = chapters.document;
          check();
        } else if (!deferCompanion &&
            (keepOpen || onPreparedMetadata != null)) {
          // PDF and MOBI do not use the chapter cache but can carry MangaTag
          // companions with the same bibliographic fields.
          preparedDocument = await attachRemoteMangaTagSidecar(
            document,
            binding.source,
            entry.locator,
            format: format,
            cancellation: cancellation,
          );
          check();
        }
        data = RemoteImport(
          document: Document(
            id: id,
            format: format,
            title: originalTitle ?? title,
            originalFilename: entry.name,
            pageCount: document.pageCount,
            fingerprint: document.fingerprint,
          ),
          replica: DocumentReplica(
            id: DocumentReplicaId(generateUuidV4()),
            documentId: id,
            sourceId: binding.source.id,
            locator: entry.locator,
            kind: DocumentReplicaKind.remote,
            fingerprint: document.fingerprint,
          ),
          pages: document.documentPages,
          title: title,
          volumeNumber: volumeNumber,
          manualTitle: manualTitle,
          edition: edition,
          editionIsManual: editionIsManual,
          seriesId: seriesId,
          newSeriesTitle: newSeriesTitle,
        );
      } finally {
        // Closing failure cannot replace a read/validation error or publish data.
        if (!keepOpen) {
          try {
            await document.close();
          } catch (_) {}
        }
      }
      final after = await binding.source.stat(
        entry.locator,
        cancellation: cancellation,
      );
      _sameVersion(before.size, before.revision, after);
      if (chapterCache != null) {
        final afterVersion = await _chapterVersion(
          binding,
          entry.locator,
          format,
          after,
          cancellation,
        );
        if (afterVersion != chapterCache.sourceVersion) {
          // A background import can discard its derived cache. A foreground
          // handoff must not expose companion metadata from a changed version.
          if (keepOpen) throw const RemoteImportException('versionChanged');
          chapterCache = null;
          preparedDocument = document;
        }
      }
      check();
      // Synchronous short transaction: cancellation cannot interleave its writes.
      // After commit return the authoritative result, even if the UI has left.
      final RemoteImportResult result;
      if (prior?.document.needsPreparation == true) {
        catalog.completePreparation(data.document, data.pages);
        result = RemoteImportResult(
          catalog.findRemote(binding.source.id, entry.locator)!,
          created: false,
        );
      } else {
        result = catalog.importRemote(data, beforeCommit: check);
      }
      if (cache != null &&
          chapterCache != null &&
          result.entry.document.fingerprint == data.document.fingerprint) {
        cache.saveChapterCache(result.entry.document.id, chapterCache);
      }
      if ((prior?.document.needsPreparation == true || result.created) &&
          result.entry.document.fingerprint == data.document.fingerprint) {
        if (onPreparedCompanion case final restore?) {
          try {
            await restore(
              result.entry,
              binding,
              entry.locator,
              after,
              cancellation,
            );
          } on SourceException {
            // Optional companion lookup cannot invalidate a prepared book.
          } on FormatException {
            // An unreadable companion leaves the normal import in place.
          } on StateError {
            // A changed book, conflicting revision or draft must be left alone.
          }
        }
        if (preparedDocument.embeddedComicInfo case final info?) {
          try {
            onPreparedMetadata?.call(
              result.entry.document.id,
              document.fingerprint,
              info,
            );
          } on StateError {
            // A stale draft or replaced catalog entry cannot block reading.
          }
        }
      }
      if (preparedCover != null &&
          onCoverPrepared != null &&
          result.entry.document.fingerprint == data.document.fingerprint) {
        try {
          // Publish only after source binding/version checks and catalog commit.
          // A cache failure must not turn that successful commit into an error.
          await onCoverPrepared(result.entry.document, preparedCover);
        } catch (_) {}
      }
      final current = catalog.findRemote(binding.source.id, entry.locator);
      final updatedResult = current == null
          ? result
          : RemoteImportResult(current, created: result.created);
      if (!keepOpen) return (result: updatedResult, document: null);
      check();
      final replica = result.entry.replica;
      final savedPages = catalog.pagesForDocument(result.entry.document.id);
      final openedPages = document.documentPages;
      if (result.entry.document.id != document.id ||
          result.entry.document.fingerprint != document.fingerprint ||
          savedPages.length != openedPages.length ||
          Iterable<int>.generate(
            savedPages.length,
          ).any((index) => savedPages[index].id != openedPages[index].id) ||
          replica == null ||
          replica.kind != DocumentReplicaKind.remote ||
          replica.sourceId != binding.source.id ||
          replica.locator != entry.locator) {
        throw const RemoteImportException('preparationChanged');
      }
      ComicDocument reading = _PreparedRemoteDocument(preparedDocument, first);
      final source = binding.source;
      if (deferCompanion && source is SiblingStorageSource) {
        reading = DeferredRemoteCompanion(
          reading,
          registry: binding.registry,
          source: source,
          locator: entry.locator,
          format: format,
          verifiedStat: after,
          cancellation: cancellation,
          isCurrent: () {
            final current = catalog.findRemote(source.id, entry.locator);
            return current?.document.id == document.id &&
                current?.document.fingerprint == document.fingerprint &&
                current?.replica?.id == replica.id;
          },
          onMetadata: (info, sourceVersion) {
            if (sourceVersion != null && info.chapters.isNotEmpty) {
              cache?.saveChapterCache(
                document.id,
                DocumentChapterCacheEntry(
                  sourceVersion: sourceVersion,
                  fingerprint: document.fingerprint,
                  pageCount: document.pageCount,
                  chapters: [
                    for (final chapter in info.chapters)
                      (title: chapter.title, pageIndex: chapter.pageIndex),
                  ],
                ),
              );
            }
            onPreparedMetadata?.call(document.id, document.fingerprint, info);
          },
        );
      }
      if (source is SessionBoundSource) {
        reading = SessionDocument(
          reading,
          (source as SessionBoundSource).session,
        );
      }
      release = usage?.acquire(replica.id) ?? () {};
      reading = LeasedDocument(
        reading,
        release,
        replicaKind: DocumentReplicaKind.remote,
        replicaLocator: entry.locator,
      );
      handedOff = true;
      return (result: updatedResult, document: reading);
    } finally {
      if (keepOpen && !handedOff) {
        try {
          await document.close();
        } catch (_) {}
        release?.call();
      }
    }
  }

  Future<String?> _chapterVersion(
    SourceBinding binding,
    SourceLocator locator,
    DocumentFormat format,
    SourceStat comicStat,
    CancellationToken cancellation, {
    void Function(SourceLocator? locator)? onRemoteCompanionLocated,
  }) async {
    try {
      return await chapterSourceVersionForReplica(
            binding.source,
            locator,
            format: format,
            comicStat: comicStat,
            cancellation: cancellation,
            onRemoteCompanionLocated: onRemoteCompanionLocated,
          ) ??
          '';
    } on SourceException {
      // A transient metadata failure should leave the existing cache intact.
      return null;
    }
  }

  Future<({ComicDocument document, DocumentChapterCacheEntry? cache})>
  _readChapterCache(
    ComicDocument document,
    SourceBinding binding,
    SourceLocator locator,
    DocumentFormat format,
    String version,
    CancellationToken cancellation, {
    ({SourceLocator? locator})? locatedCompanion,
  }) async {
    try {
      final withSidecar = await attachRemoteMangaTagSidecar(
        document,
        binding.source,
        locator,
        format: format,
        cancellation: cancellation,
        requireRead: true,
        locatedCompanion: locatedCompanion,
      );
      return (
        document: withSidecar,
        cache: DocumentChapterCacheEntry(
          sourceVersion: version,
          fingerprint: document.fingerprint,
          pageCount: document.pageCount,
          chapters: [
            for (final chapter
                in withSidecar.embeddedComicInfo?.chapters ??
                    const <ComicChapter>[])
              (title: chapter.title, pageIndex: chapter.pageIndex),
          ],
        ),
      );
    } on SourceException {
      return (document: document, cache: null);
    }
  }

  void _sameVersion(int? size, String? revision, SourceStat stat) {
    if (stat.kind != SourceEntryKind.file ||
        (size != null && size != stat.size) ||
        (revision != null && revision != stat.revision)) {
      throw const RemoteImportException('versionChanged');
    }
  }
}

/// Transfers the validated first page once, without retaining another page
/// cache. SessionDocument wraps this so even the seed cannot bypass sign-out.
final class _PreparedRemoteDocument extends ComicDocument
    implements
        ComicPresentation,
        ComicInfoDocument,
        EpubResourceDocument,
        ComicReadShutdown,
        CancellableComicPageReads {
  _PreparedRemoteDocument(this.inner, this._firstPage);

  final ComicDocument inner;
  Uint8List? _firstPage;
  Future<void>? _closing;

  @override
  DocumentId get id => inner.id;
  @override
  String get fingerprint => inner.fingerprint;
  @override
  int get pageCount => inner.pageCount;
  @override
  List<ComicPage> get pages => inner.pages;
  @override
  ComicPage pageAt(int index) => inner.pageAt(index);
  @override
  List<DocumentPage> get documentPages => inner.documentPages;
  @override
  ComicInfo? get embeddedComicInfo => inner.embeddedComicInfo;
  @override
  bool get rightToLeft => inner.prefersRightToLeft;
  @override
  EpubPublication? get epubPublication => inner.epubPublication;
  @override
  Future<EpubResource> readEpubResource(String path) {
    _checkOpen();
    return inner.readEpubResource(path);
  }

  void _checkOpen() {
    if (_closing != null) throw StateError('Document is closed');
  }

  @override
  CancellableComicPageRead? get cancellablePageRead =>
      inner.cancellablePageRead == null ? null : _readPage;

  @override
  Future<Uint8List> readPage(int index) => _readPage(index, null);

  Future<Uint8List> _readPage(
    int index,
    CancellationToken? cancellation,
  ) async {
    _checkOpen();
    cancellation?.throwIfCancelled();
    if (index == 0 && _firstPage != null) {
      final bytes = _firstPage!;
      _firstPage = null;
      return bytes;
    }
    return cancellation == null
        ? inner.readPage(index)
        : inner.cancellablePageRead!(index, cancellation);
  }

  @override
  Future<Uint8List> readCover() {
    _checkOpen();
    return inner.coverBytes();
  }

  @override
  void stopPendingReads() => inner.stopPendingReads();

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _firstPage = null;
    await inner.close();
  }
}

/// Formats supported by the remote comic import pipeline.
DocumentFormat? remoteDocumentFormat(String name) {
  final extension = name.toLowerCase().split('.').last;
  return switch (extension) {
    'cbz' => DocumentFormat.cbz,
    'epub' => DocumentFormat.epub,
    'mobi' => DocumentFormat.mobi,
    'pdf' => DocumentFormat.pdf,
    _ => null,
  };
}
