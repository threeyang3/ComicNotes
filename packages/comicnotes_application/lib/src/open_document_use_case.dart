import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'document_factory.dart';
import 'replica_resolver.dart';
import 'source_registry.dart';
import 'session_document.dart';
import 'replica_usage.dart';

final class OpenDocumentUseCase {
  const OpenDocumentUseCase({
    required this.documents,
    required this.replicas,
    required this.pageMaps,
    required this.sources,
    this.resolver = const ReplicaResolver(),
    this.factory = const DefaultDocumentFactory(),
    this.remoteCacheBlockSize = 256 * 1024,
    this.remoteCacheMaxBytes = 32 * 1024 * 1024,
    this.usage,
    this.offline,
  });

  final ReplicaUsage? usage;
  final OfflineStore? offline;
  final DocumentStore documents;
  final DocumentReplicaStore replicas;
  final LibraryCatalog pageMaps;
  final SourceRegistry sources;
  final ReplicaResolver resolver;
  final DocumentFactory factory;
  final int remoteCacheBlockSize;
  final int remoteCacheMaxBytes;

  Future<ComicDocument> execute(
    DocumentId documentId, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final document = documents.documentById(documentId);
    if (document == null) {
      throw SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Document does not exist: ${documentId.value}',
        retryable: false,
      );
    }

    final candidates = replicas.replicasForDocument(documentId).toList();
    final localState = offline?.latest(documentId);
    if (localState?.phase == OfflinePhase.cleanupRequired &&
        candidates.any((r) => r.id == localState!.replicaId)) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'Local download requires removal or repair',
        retryable: false,
      );
    }
    while (true) {
      cancellation?.throwIfCancelled();
      final replica = resolver.resolve(candidates);
      if (replica.kind == DocumentReplicaKind.remote &&
          !sources.contains(replica.sourceId)) {
        throw const SourceException(
          kind: SourceErrorKind.unauthorized,
          message:
              'Remote source is signed out; reconnect it to read this file',
          retryable: false,
        );
      }
      final storage = sources.require(replica.sourceId);
      if (!storage.capabilities.randomAccess) {
        throw const SourceException(
          kind: SourceErrorKind.rangeUnsupported,
          message: 'Source does not support random access',
          retryable: false,
        );
      }
      final release = usage?.acquire(replica.id) ?? () {};
      RandomAccessDataSource raw;
      try {
        raw = await storage.openRandomAccess(
          replica.locator,
          cancellation: cancellation,
        );
      } on SourceException catch (error) {
        release();
        cancellation?.throwIfCancelled();
        if (replica.kind == DocumentReplicaKind.remote ||
            error.kind != SourceErrorKind.notFound)
          rethrow;
        replicas.saveReplica(
          DocumentReplica(
            id: replica.id,
            documentId: replica.documentId,
            sourceId: replica.sourceId,
            locator: replica.locator,
            kind: replica.kind,
            availability: DocumentAvailability.missing,
            fingerprint: replica.fingerprint,
            cachedAt: replica.cachedAt,
          ),
        );
        final owned = offline?.latest(documentId);
        if (owned?.replicaId == replica.id) offline!.missing(owned!);
        candidates.removeWhere((r) => r.id == replica.id);
        if (candidates.isEmpty) rethrow;
        continue;
      } catch (_) {
        release();
        rethrow;
      }
      try {
        final opened = await _openReplica(
          document,
          replica,
          storage,
          raw,
          cancellation,
        );
        return LeasedDocument(opened, release);
      } catch (_) {
        release();
        rethrow;
      }
    }
  }

  Future<ComicDocument> _openReplica(
    Document document,
    DocumentReplica replica,
    StorageSource storage,
    RandomAccessDataSource raw,
    CancellationToken? cancellation,
  ) async {
    var input = raw;
    try {
      if (replica.kind == DocumentReplicaKind.remote) {
        input = CachedRandomAccessDataSource(
          raw,
          blockSize: remoteCacheBlockSize,
          maxCachedBytes: remoteCacheMaxBytes,
        );
      }
      cancellation?.throwIfCancelled();
    } catch (_) {
      try {
        await input.close();
      } catch (_) {}
      rethrow;
    }
    // Calling the factory transfers source ownership to the returned document
    // or to the factory's failure path.
    final opened = await factory.open(
      document: document,
      source: input,
      pageMap: pageMaps.pagesForDocument(document.id),
    );
    if (cancellation?.isCancelled ?? false) {
      try {
        await opened.close();
      } catch (_) {}
      cancellation!.throwIfCancelled();
    }
    if (storage is SessionBoundSource) {
      final session = (storage as SessionBoundSource).session;
      if (!session.active) {
        try {
          await opened.close();
        } catch (_) {}
        session.check();
      }
      return SessionDocument(opened, session);
    }
    return opened;
  }
}
