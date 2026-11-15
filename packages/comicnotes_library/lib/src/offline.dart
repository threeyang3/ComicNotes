import 'dart:convert';
import 'package:comicnotes_core/comicnotes_core.dart';

enum OfflinePhase {
  preparing,
  transferring,
  verifying,
  publishing,
  completed,
  cancelled,
  failed,
  interrupted,
  cleanupRequired,
  quarantined,
  deleting,
  deleted,
  missing,
}

class OfflineException implements Exception {
  const OfflineException(this.code);
  final String code;
  @override
  String toString() => 'OfflineException($code)';
}

String pageMapSignature(Iterable<DocumentPage> pages) => jsonEncode([
  for (final p in pages)
    [p.id.value, p.pageIndex, p.sourceName, p.fingerprint, p.locator.toJson()],
]);

/// UI projection: deliberately excludes page maps, source locators and hashes.
class OfflineStatus {
  const OfflineStatus({
    required this.id,
    required this.documentId,
    required this.phase,
    required this.size,
    required this.written,
    required this.ownsFinal,
    this.error,
  });
  final String id;
  final DocumentId documentId;
  final OfflinePhase phase;
  final int size, written;
  final bool ownsFinal;
  final String? error;
  DocumentReplicaId get replicaId => DocumentReplicaId('offline-$id');
  bool get terminal => const [
    OfflinePhase.completed,
    OfflinePhase.cancelled,
    OfflinePhase.failed,
    OfflinePhase.interrupted,
    OfflinePhase.deleted,
    OfflinePhase.missing,
  ].contains(phase);
}

class OfflineOperation {
  const OfflineOperation({
    required this.id,
    required this.documentId,
    required this.sourceReplicaId,
    required this.sourceId,
    required this.fingerprint,
    required this.pageMap,
    required this.size,
    this.locationId,
    this.revision,
    this.phase = OfflinePhase.preparing,
    this.written = 0,
    this.digest,
    this.ownsStage = false,
    this.ownsFinal = false,
    this.error,
  });
  final String id, fingerprint, pageMap;
  final DocumentId documentId;
  final DocumentReplicaId sourceReplicaId;
  final SourceId sourceId;
  final int size, written;
  final String? revision, digest, error, locationId;
  final OfflinePhase phase;
  final bool ownsStage, ownsFinal;
  String get _locationPrefix =>
      locationId == null ? '' : 'locations/$locationId/';
  String get staging => '${_locationPrefix}staging/$id.part';
  String get target => '${_locationPrefix}objects/$id.cbz';
  DocumentReplicaId get replicaId => DocumentReplicaId('offline-$id');
  bool get terminal => const [
    OfflinePhase.completed,
    OfflinePhase.cancelled,
    OfflinePhase.failed,
    OfflinePhase.interrupted,
    OfflinePhase.deleted,
    OfflinePhase.missing,
  ].contains(phase);
  OfflineOperation change({
    OfflinePhase? phase,
    int? written,
    int? size,
    String? fingerprint,
    String? pageMap,
    String? revision,
    String? digest,
    bool? ownsStage,
    bool? ownsFinal,
    String? error,
  }) => OfflineOperation(
    id: id,
    documentId: documentId,
    sourceReplicaId: sourceReplicaId,
    sourceId: sourceId,
    fingerprint: fingerprint ?? this.fingerprint,
    pageMap: pageMap ?? this.pageMap,
    size: size ?? this.size,
    locationId: locationId,
    revision: revision ?? this.revision,
    phase: phase ?? this.phase,
    written: written ?? this.written,
    digest: digest ?? this.digest,
    ownsStage: ownsStage ?? this.ownsStage,
    ownsFinal: ownsFinal ?? this.ownsFinal,
    error: error,
  );
}

abstract interface class OfflineStore {
  List<OfflineOperation> all();
  OfflineOperation? latest(DocumentId id);
  OfflineStatus? summary(DocumentId id);
  void save(OfflineOperation operation);
  void publish(
    OfflineOperation operation,
    String localPath,
    void Function() check,
  );
  void beginDelete(OfflineOperation operation);
  void finishDelete(OfflineOperation operation);
  void missing(OfflineOperation operation);
  void quarantine(OfflineOperation operation);
  void locationUnavailable(OfflineOperation operation);
  void locationRestored(OfflineOperation operation);
}
