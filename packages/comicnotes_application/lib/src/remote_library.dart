import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'chapter_source_version.dart';
import 'document_factory.dart';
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
    this.cacheBlockSize = 256 * 1024,
    this.cacheMaxBytes = 32 * 1024 * 1024,
  });
  final LibraryCatalog catalog;
  final DocumentInspector inspector;
  final Future<void> Function(Uint8List) validateFirstPage;
  final int cacheBlockSize, cacheMaxBytes;

  /// Registration is local-only: no stat, link, archive or image reads.
  Future<RemoteImportResult> register({
    required SourceBinding binding,
    required SourceEntry entry,
    required String title,
    String? originalTitle,
    int? volumeNumber,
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
        volumeNumber: volumeNumber,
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
    SeriesId? seriesId,
    String? newSeriesTitle,
    Future<void> Function(Document document, Uint8List bytes)? onCoverPrepared,
    required CancellationToken cancellation,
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
    var chapterVersion = cache == null
        ? null
        : await _chapterVersion(
            binding,
            entry.locator,
            format,
            before,
            cancellation,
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
      input = CachedRandomAccessDataSource(
        raw,
        blockSize: cacheBlockSize,
        maxCachedBytes: cacheMaxBytes,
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
    late RemoteImport data;
    DocumentChapterCacheEntry? chapterCache;
    Uint8List? preparedCover;
    try {
      check();
      final first = await document.readPage(0);
      check();
      await validateFirstPage(first);
      check();
      if (onCoverPrepared != null) {
        try {
          // Reuse the already open archive/PDF rather than opening the entire
          // document again just to obtain its cover after preparation.
          preparedCover = await document.coverBytes();
        } catch (_) {
          // Artwork is derived data; a missing cover cannot fail the import.
        }
        check();
      }
      if (chapterVersion != null) {
        chapterCache = await _readChapterCache(
          document,
          binding,
          entry.locator,
          format,
          chapterVersion,
          cancellation,
        );
        check();
      }
      data = RemoteImport(
        document: Document(
          id: id,
          format: format,
          title: originalTitle ?? title,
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
        seriesId: seriesId,
        newSeriesTitle: newSeriesTitle,
      );
    } finally {
      // Closing failure cannot replace a read/validation error or publish data.
      try {
        await document.close();
      } catch (_) {}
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
      if (afterVersion != chapterCache.sourceVersion) chapterCache = null;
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
    if (preparedCover != null &&
        onCoverPrepared != null &&
        result.entry.document.fingerprint == data.document.fingerprint) {
      try {
        // Publish only after source binding/version checks and catalog commit.
        // A cache failure must not turn that successful commit into an error.
        await onCoverPrepared(result.entry.document, preparedCover);
      } catch (_) {}
    }
    return result;
  }

  Future<String?> _chapterVersion(
    SourceBinding binding,
    SourceLocator locator,
    DocumentFormat format,
    SourceStat comicStat,
    CancellationToken cancellation,
  ) async {
    try {
      return await chapterSourceVersionForReplica(
            binding.source,
            locator,
            format: format,
            comicStat: comicStat,
            cancellation: cancellation,
          ) ??
          '';
    } on SourceException {
      // A transient metadata failure should leave the existing cache intact.
      return null;
    }
  }

  Future<DocumentChapterCacheEntry?> _readChapterCache(
    ComicDocument document,
    SourceBinding binding,
    SourceLocator locator,
    DocumentFormat format,
    String version,
    CancellationToken cancellation,
  ) async {
    try {
      final withSidecar = await attachRemoteMangaTagSidecar(
        document,
        binding.source,
        locator,
        format: format,
        cancellation: cancellation,
        requireRead: true,
      );
      return DocumentChapterCacheEntry(
        sourceVersion: version,
        fingerprint: document.fingerprint,
        pageCount: document.pageCount,
        chapters: [
          for (final chapter
              in withSidecar.embeddedComicInfo?.chapters ??
                  const <ComicChapter>[])
            (title: chapter.title, pageIndex: chapter.pageIndex),
        ],
      );
    } on SourceException {
      return null;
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
