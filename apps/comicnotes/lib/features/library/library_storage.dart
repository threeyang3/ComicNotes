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
    final store = offline?.replicas;
    final batch = store is BatchDocumentReplicaQueries
        ? (store as BatchDocumentReplicaQueries).replicasForDocuments({
            for (final entry in entries) entry.document.id,
          })
        : null;
    for (final entry in entries) {
      final replicas = batch != null
          ? batch[entry.document.id] ?? const <DocumentReplica>[]
          : store?.replicasForDocument(entry.document.id) ??
                [if (entry.replica != null) entry.replica!];
      for (final replica in replicas) {
        if (replica.kind == DocumentReplicaKind.remote) {
          remote.add(entry.document.id);
          continue;
        }
        if (replica.sourceId != const SourceId('local')) continue;
        final available =
            replica.availability == DocumentAvailability.available;
        if (complete.contains(replica.id) && available) {
          downloaded.add(entry.document.id);
          availableLocal.add(entry.document.id);
        }
        if (!downloadReplicas.contains(replica.id) &&
            !replica.id.value.startsWith('offline-')) {
          imported.add(entry.document.id);
          if (available) {
            availableLocal.add(entry.document.id);
            if (replica.kind == DocumentReplicaKind.managedLocal) {
              managedImports.putIfAbsent(entry.document.id, () => replica);
            }
          }
        }
      }
    }
  }

  final downloaded = <DocumentId>{};
  final imported = <DocumentId>{};
  final remote = <DocumentId>{};
  final managedImports = <DocumentId, DocumentReplica>{};

  /// Files with a local replica recorded as available, deduplicated by file.
  final availableLocal = <DocumentId>{};
}
