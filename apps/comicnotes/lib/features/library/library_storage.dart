import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

/// A file may have both a remote and a local replica; the catalog's preferred
/// replica alone cannot establish which storage shelf it belongs to.
class LibraryStorage {
  LibraryStorage(
    Iterable<LibraryEntry> entries, {
    OfflineCoordinator? offline,
  }) {
    final operations = offline?.store.all() ?? const <OfflineOperation>[];
    final downloadReplicas = operations.map((o) => o.replicaId).toSet();
    final complete = {
      for (final operation in operations)
        if (operation.phase == OfflinePhase.completed && operation.ownsFinal)
          operation.replicaId,
    };
    for (final entry in entries) {
      final replicas =
          offline?.replicas.replicasForDocument(entry.document.id) ??
          [if (entry.replica != null) entry.replica!];
      for (final replica in replicas) {
        if (replica.kind == DocumentReplicaKind.remote ||
            replica.sourceId != const SourceId('local')) {
          continue;
        }
        if (complete.contains(replica.id) &&
            replica.availability == DocumentAvailability.available) {
          downloaded.add(entry.document.id);
        }
        if (!downloadReplicas.contains(replica.id) &&
            !replica.id.value.startsWith('offline-')) {
          imported.add(entry.document.id);
        }
      }
    }
  }

  final downloaded = <DocumentId>{};
  final imported = <DocumentId>{};
}
