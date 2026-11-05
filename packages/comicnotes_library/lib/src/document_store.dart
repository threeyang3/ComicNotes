import 'package:comicnotes_core/comicnotes_core.dart';

abstract interface class DocumentStore {
  Document? documentById(DocumentId documentId);
}

abstract interface class DocumentReplicaStore {
  List<DocumentReplica> replicasForDocument(DocumentId documentId);

  void saveReplica(DocumentReplica replica);

  void removeReplica(DocumentReplicaId replicaId);
}

abstract interface class BatchDocumentReplicaQueries {
  Map<DocumentId, List<DocumentReplica>> replicasForDocuments(
    Set<DocumentId> documentIds,
  );
}

final class MemoryDocumentStore implements DocumentStore, DocumentReplicaStore {
  MemoryDocumentStore({
    Iterable<Document> documents = const [],
    Iterable<DocumentReplica> replicas = const [],
  }) : _documents = {for (final document in documents) document.id: document} {
    for (final replica in replicas) {
      saveReplica(replica);
    }
  }

  final Map<DocumentId, Document> _documents;
  final Map<DocumentId, List<DocumentReplica>> _replicas = {};

  void saveDocument(Document document) {
    _documents[document.id] = document;
  }

  @override
  Document? documentById(DocumentId documentId) => _documents[documentId];

  @override
  List<DocumentReplica> replicasForDocument(DocumentId documentId) =>
      List.unmodifiable(_replicas[documentId] ?? const <DocumentReplica>[]);

  @override
  void saveReplica(DocumentReplica replica) {
    final replicas = _replicas.putIfAbsent(
      replica.documentId,
      () => <DocumentReplica>[],
    );
    replicas.removeWhere((current) => current.id == replica.id);
    replicas.add(replica);
  }

  @override
  void removeReplica(DocumentReplicaId replicaId) {
    for (final replicas in _replicas.values) {
      replicas.removeWhere((replica) => replica.id == replicaId);
    }
  }
}
