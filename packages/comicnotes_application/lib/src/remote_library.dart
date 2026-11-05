import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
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
    required CancellationToken cancellation,
  }) async {
    void check() => binding.check(cancellation);
    check();
    if (entry.kind != SourceEntryKind.file ||
        remoteDocumentFormat(entry.name) == null) {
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
    final id = prior?.document.id ?? catalog.allocateDocumentId();
    final raw = await binding.source.openRandomAccess(
      entry.locator,
      cancellation: cancellation,
    );
    RandomAccessDataSource input = raw;
    try {
      check();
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
      format: remoteDocumentFormat(entry.name)!,
      source: input,
      pageMap: prior == null ? const [] : catalog.pagesForDocument(id),
      expectedFingerprint: prior?.document.fingerprint,
    );
    late RemoteImport data;
    try {
      check();
      final first = await document.readPage(0);
      check();
      await validateFirstPage(first);
      check();
      data = RemoteImport(
        document: Document(
          id: id,
          format: remoteDocumentFormat(entry.name)!,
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
    check();
    // Synchronous short transaction: cancellation cannot interleave its writes.
    // After commit return the authoritative result, even if the UI has left.
    if (prior?.document.needsPreparation == true) {
      catalog.completePreparation(data.document, data.pages);
      return RemoteImportResult(
        catalog.findRemote(binding.source.id, entry.locator)!,
        created: false,
      );
    }
    return catalog.importRemote(data, beforeCommit: check);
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
