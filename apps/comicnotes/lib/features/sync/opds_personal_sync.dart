import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_database/comicnotes_database.dart';

import 'notes_sync_data.dart';
import 'personal_data_sync_data.dart';

typedef _Json = Map<String, dynamic>;
typedef _Data = ({
  NotesSyncManifest notes,
  List<PersonalDataVersion> records,
  Map<String, String> vocabulary,
});

class OpdsMergeResult extends NotesSyncMergeResult {
  const OpdsMergeResult({
    required super.changed,
    required super.conflicts,
    required super.pendingAttachments,
    required this.updatedNotes,
  });

  final int updatedNotes;
}

/// Online records share the editing, conflict and attachment machinery of
/// ordinary notes. Only the surrounding OPDS snapshot can establish which
/// online documents, pages and library identities these records belong to.
final class OpdsPersonalSync {
  OpdsPersonalSync(NotesSyncData notes, this.personal)
    : notes = notes.catalogSync;

  final NotesSyncData notes;
  final PersonalDataSyncData? personal;

  static void validate(
    Object? data, {
    required bool account,
    NotesSyncScope? scope,
  }) {
    final peer = _decode(data, account: account);
    if (scope == null) return;
    if (!peer.notes.allVersions.every((r) => scope.allows(r.note)) ||
        !peer.notes.deletionDocuments.values.every(scope.documents.contains) ||
        !peer.records.every((r) => _eligible(scope, r, peer.vocabulary))) {
      throw const FormatException('OPDS records outside the supplied catalog');
    }
  }

  static _Data _decode(Object? data, {required bool account}) {
    const fields = {'notes', 'records', 'vocabulary', 'missingAttachments'};
    if (data is! _Json ||
        !data.keys.every(fields.contains) ||
        data['records'] is! List ||
        data['vocabulary'] is! _Json ||
        (data.containsKey('missingAttachments') &&
            (account ||
                data['missingAttachments'] is! int ||
                (data['missingAttachments'] as int) < 0))) {
      throw const FormatException('Invalid OPDS personal data');
    }
    final notes = NotesSyncManifest.fromJson(data['notes']);
    if ((account && notes.assetDigests.isNotEmpty) ||
        notes.deletions.length != notes.deletionDocuments.length) {
      throw const FormatException('Invalid OPDS note scope');
    }
    final raw = data['records'] as List;
    if (raw.length > SqlitePersonalDataStore.maximumRecords) {
      throw PersonalDataCapacityException();
    }
    final records = raw.map(PersonalDataVersion.fromJson).toList();
    final owners = data['vocabulary'] as _Json;
    final vocabulary = <String, String>{};
    var size = 0;
    for (final row in records) {
      if ((size += row.byteCount) > SqlitePersonalDataStore.maximumBytes) {
        throw PersonalDataCapacityException();
      }
      if (row.kind != 'vocabulary') continue;
      final owner = owners[row.id];
      if (owner is! String ||
          owner.isEmpty ||
          (!row.deleted && row.value?['documentId'] != owner)) {
        throw const FormatException('Invalid OPDS vocabulary ownership');
      }
      vocabulary[row.id] = owner;
    }
    if (vocabulary.length != owners.length) {
      throw const FormatException('Unreferenced OPDS vocabulary owner');
    }
    return (notes: notes, records: records, vocabulary: vocabulary);
  }

  // Every accepted record must have positive evidence of membership. This
  // includes tombstones, which cannot depend on their missing former payload.
  static bool _eligible(
    NotesSyncScope scope,
    PersonalDataVersion row,
    Map<String, String> owners,
  ) {
    final value = row.value;
    return switch (row.kind) {
      'personal-review' => switch (jsonDecode(row.id)) {
        ['series', final String id] => scope.series.contains(id),
        ['publication', final String id] => scope.publications.contains(id),
        _ => false,
      },
      'reading-time' =>
        scope.documents.contains(value?['documentId']) &&
            scope.series.contains(value?['seriesId']) &&
            scope.publications.contains(value?['publicationId']),
      'translation-correction' => switch (jsonDecode(row.id)) {
        [final String id, ...] => scope.documents.contains(id),
        _ => false,
      },
      'vocabulary' =>
        scope.documents.contains(owners[row.id]) &&
            (row.deleted || value?['documentId'] == owners[row.id]),
      _ => false,
    };
  }

  Future<Map<String, dynamic>> snapshot({
    required bool account,
    required Set<String> documents,
    required Set<String> series,
    required Set<String> publications,
    Iterable<Map<String, dynamic>> previous = const [],
    Future<void> Function(String, Uint8List)? uploadAsset,
    Future<Uint8List?> Function(String)? recoverConflictAsset,
  }) async {
    final scope = NotesSyncScope(documents, publications, series);
    final data = personal;
    if (data != null && !data.available) {
      throw const NotesSyncInterrupted();
    }
    final owners =
        data?.store.catalogVocabularyOwners() ?? const <String, String>{};
    final records =
        data?.store
            .exportVersions(catalogOnly: true)
            .where((row) => _eligible(scope, row, owners))
            .toList() ??
        const <PersonalDataVersion>[];
    data?.store.validateVersions(records);
    final manifest = account
        ? notes.textSnapshot(
            documents: documents,
            publications: publications,
            series: series,
          )
        : await notes.snapshot(
            catalogScope: scope,
            previous: previous.map((p) => _decode(p, account: false).notes),
            uploadAsset:
                uploadAsset ??
                (_, _) async =>
                    throw StateError('OPDS attachment transport unavailable'),
            recoverConflictAsset: recoverConflictAsset,
          );
    return {
      'notes': manifest.toJson(),
      if (manifest.missingAttachments > 0)
        'missingAttachments': manifest.missingAttachments,
      'records': [for (final row in records) row.toJson()],
      'vocabulary': {
        for (final row in records)
          if (row.kind == 'vocabulary') row.id: owners[row.id]!,
      },
    };
  }

  Future<OpdsMergeResult> merge(
    Iterable<Map<String, dynamic>> incoming, {
    required bool account,
    required Set<String> documents,
    required Set<String> series,
    required Set<String> publications,
    Future<Uint8List?> Function(String)? fetchAsset,
  }) async {
    final scope = NotesSyncScope(documents, publications, series);
    final snapshots = <NotesSyncManifest>[];
    final owners = <String, String>{};
    var candidate = PersonalDataSnapshot.empty();
    final data = personal;
    for (final raw in incoming) {
      final peer = _decode(raw, account: account);
      snapshots.add(peer.notes);
      if (peer.records.isEmpty) continue;
      if (data == null || !data.available) throw const NotesSyncInterrupted();
      data.store.validateVersions(peer.records);
      for (final entry in peer.vocabulary.entries) {
        if (owners.putIfAbsent(entry.key, () => entry.value) != entry.value) {
          throw const FormatException('Conflicting OPDS vocabulary owners');
        }
      }
      candidate = candidate.merge(
        peer.records.where((row) => _eligible(scope, row, peer.vocabulary)),
      );
    }
    final changed =
        candidate.recordCount > 0 &&
        data!.store.mergeCatalog(candidate.versions, vocabularyOwners: owners);
    final merged = await notes.merge(
      snapshots,
      catalogScope: scope,
      catalogTextOnly: account,
      fetchAsset: fetchAsset ?? (_) async => null,
    );
    return OpdsMergeResult(
      updatedNotes: merged.changed,
      changed: merged.changed + (changed ? 1 : 0),
      conflicts: merged.conflicts,
      pendingAttachments: merged.pendingAttachments,
    );
  }
}
