import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'document_factory.dart';
import 'replica_resolver.dart';
import 'source_registry.dart';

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
  });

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

    final replica = resolver.resolve(replicas.replicasForDocument(documentId));
    final storage = sources.require(replica.sourceId);
    if (!storage.capabilities.randomAccess) {
      throw SourceException(
        kind: SourceErrorKind.rangeUnsupported,
        message:
            'Source does not support random access: ${storage.displayName}',
        retryable: false,
      );
    }

    cancellation?.throwIfCancelled();
    final raw = await storage.openRandomAccess(
      replica.locator,
      cancellation: cancellation,
    );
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
    return factory.open(
      document: document,
      source: input,
      pageMap: pageMaps.pagesForDocument(documentId),
    );
  }
}
