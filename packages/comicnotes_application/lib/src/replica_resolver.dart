import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

final class ReplicaResolver {
  const ReplicaResolver();

  DocumentReplica resolve(Iterable<DocumentReplica> replicas) {
    final candidates = replicas
        .where(
          (replica) => replica.availability == DocumentAvailability.available,
        )
        .toList();
    if (candidates.isEmpty) {
      final all = replicas.toList();
      if (all.any(
        (replica) => replica.availability == DocumentAvailability.offline,
      )) {
        throw const SourceException(
          kind: SourceErrorKind.offline,
          message: 'All document replicas are offline',
          retryable: true,
        );
      }
      if (all.any(
        (replica) => replica.availability == DocumentAvailability.missing,
      )) {
        throw const SourceException(
          kind: SourceErrorKind.notFound,
          message: 'No document replica is currently present',
          retryable: false,
        );
      }
      throw const SourceException(
        kind: SourceErrorKind.unavailable,
        message: 'No available document replica',
        retryable: false,
      );
    }

    candidates.sort((a, b) {
      final kind = _rank(a.kind).compareTo(_rank(b.kind));
      if (kind != 0) return kind;
      final updated = b.updatedAt.compareTo(a.updatedAt);
      if (updated != 0) return updated;
      return a.id.value.compareTo(b.id.value);
    });
    return candidates.first;
  }

  static int _rank(DocumentReplicaKind kind) => switch (kind) {
    DocumentReplicaKind.managedLocal => 0,
    DocumentReplicaKind.local => 1,
    DocumentReplicaKind.remote => 2,
  };
}
