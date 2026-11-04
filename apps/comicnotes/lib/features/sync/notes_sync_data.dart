import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:crypto/crypto.dart';

import '../notes/note_attachments.dart';
import '../notes/note_export_service.dart';
import 'sync_timestamp.dart';

class NotesSyncManifest {
  NotesSyncManifest._(
    Iterable<NotesSyncRecord> records,
    Iterable<AnnotationId> deletions, {
    this.missingAttachments = 0,
  }) : records = List.unmodifiable(
         records.toList()
           ..sort((a, b) => a.note.id.value.compareTo(b.note.id.value)),
       ),
       deletions = Set.unmodifiable(deletions);

  final List<NotesSyncRecord> records;
  final Set<AnnotationId> deletions;
  final int missingAttachments;

  Set<String> get assetDigests => {
    for (final record in records)
      if (record.asset case final asset?) asset.digest,
  };

  String encode() => jsonEncode(toJson());

  Map<String, Object?> toJson() => {
    'format': 'manjian-notes-sync',
    'version': 1,
    'records': [
      for (final record in records)
        {
          'note': record.note.toJson(),
          if (record.asset case final asset?) 'image': asset.toJson(),
        },
    ],
    'deleted': deletions.map((id) => id.value).toList()..sort(),
  };

  factory NotesSyncManifest.decode(String text) =>
      NotesSyncManifest.fromJson(jsonDecode(text));

  factory NotesSyncManifest.fromJson(Object? json) {
    try {
      if (json
          case final Map<String, Object?> object &&
              {
                'format': 'manjian-notes-sync',
                'version': final int version,
                'records': final List<Object?> rawRecords,
                'deleted': final List<Object?> rawDeleted,
              } when version == 1 && object.length == 4) {
        final ids = <AnnotationId>{};
        final deletions = rawDeleted.map((id) => AnnotationId(_id(id))).toSet();
        final records = <NotesSyncRecord>[];
        for (final raw in rawRecords) {
          final row = _object(raw, {'note', 'image'});
          final value = _object(row['note'], _noteV1Fields);
          if (value.length != _noteV1Fields.length) {
            throw const FormatException('Incomplete v1 annotation');
          }
          _id(value['id']);
          _id(value['documentId']);
          _id(value['pageId']);
          if (value['publicationId'] != null) _id(value['publicationId']);
          final index = value['pageIndex'];
          if (index != null && (index is! int || index < 0)) {
            throw const FormatException('Invalid annotation page index');
          }
          _validateV1Annotation(value);
          final note = Annotation.fromJson(value);
          if (!note.style.strokeWidth.isFinite ||
              !note.style.opacity.isFinite ||
              !ids.add(note.id) ||
              deletions.contains(note.id)) {
            throw const FormatException('Invalid annotation');
          }
          final image = row['image'];
          if (image != null && note.kind == AnnotationKind.bookmark) {
            throw const FormatException('Invalid bookmark attachment');
          }
          records.add(
            NotesSyncRecord(
              note,
              image == null ? null : NotesSyncAsset._fromJson(image),
            ),
          );
        }
        return NotesSyncManifest._(records, deletions);
      }
    } on FormatException {
      rethrow;
    } on ArgumentError {
      throw const FormatException('Invalid notes sync annotation');
    } on TypeError {
      throw const FormatException('Invalid notes sync value');
    }
    throw const FormatException('Invalid notes sync manifest');
  }
}

class NotesSyncRecord {
  const NotesSyncRecord(this.note, this.asset);
  final Annotation note;
  final NotesSyncAsset? asset;
}

class NotesSyncAsset {
  const NotesSyncAsset._({
    required this.digest,
    required this.quality,
    this.warning,
    this.provenance,
  });

  final String digest;
  final AnnotationImageQuality quality;
  final String? warning;
  final Map<String, Object?>? provenance;

  factory NotesSyncAsset._fromJson(Object? value) {
    final json = _object(value, {'sha256', 'quality', 'warning', 'source'});
    final digest = json['sha256'];
    if (digest is! String || !_digestPattern.hasMatch(digest)) {
      throw const FormatException('Invalid note attachment digest');
    }
    final source = json['source'] == null
        ? null
        : _object(json['source'], _provenanceFields);
    final provenance = _attachmentProvenance(source);
    if (source != null && source.length != provenance!.length) {
      throw const FormatException('Invalid note attachment source');
    }
    return NotesSyncAsset._(
      digest: digest,
      quality: AnnotationImageQuality.values.byName(json['quality'] as String),
      warning: json['warning'] as String?,
      provenance: provenance,
    );
  }

  Map<String, Object?> toJson() => {
    'sha256': digest,
    'quality': quality.name,
    'warning': ?warning,
    'source': ?provenance,
  };

  ResolvedAnnotationImage image(Uint8List bytes) => ResolvedAnnotationImage(
    bytes: bytes,
    quality: quality,
    warning: warning,
    alreadyCropped: true,
    provenance: provenance,
  );
}

class NotesSyncMergeResult {
  const NotesSyncMergeResult({
    required this.changed,
    required this.conflicts,
    required this.pendingAttachments,
  });

  final int changed, conflicts, pendingAttachments;
}

/// Transport-independent sync for notes and immutable PNG attachments.
class NotesSyncData {
  const NotesSyncData({required this.store, required this.attachments});

  static const maxAttachmentBytes = 256 * 1024 * 1024;
  final SqliteAnnotationStore store;
  final NoteAttachments attachments;

  /// References are emitted only after the respective asset was uploaded or
  /// found in a previously committed manifest. A missing local copy does not
  /// erase a valid previously published reference for the same anchor.
  Future<NotesSyncManifest> snapshot({
    Iterable<NotesSyncManifest> previous = const [],
    required Future<void> Function(String sha256, Uint8List png) uploadAsset,
  }) async {
    final published = <String>{};
    final earlier = <AnnotationId, List<NotesSyncRecord>>{};
    for (final manifest in previous) {
      published.addAll(manifest.assetDigests);
      for (final record in manifest.records) {
        if (record.asset != null) {
          earlier.putIfAbsent(record.note.id, () => []).add(record);
        }
      }
    }
    final count = store.count(
      AnnotationQuery(deletion: AnnotationDeletion.all),
    );
    final notes = store.query(
      AnnotationQuery(
        deletion: AnnotationDeletion.all,
        limit: count == 0 ? 1 : count,
      ),
    );
    final records = <NotesSyncRecord>[];
    var missing = 0;
    for (final note in notes) {
      if (note.kind == AnnotationKind.bookmark) {
        records.add(NotesSyncRecord(note, null));
        continue;
      }
      final image = await _readLocalAttachment(note);
      if (image == null || !_isPng(image.bytes)) {
        missing++;
        final compatible = earlier[note.id]
            ?.where((record) => _sameAnchor(note, record.note))
            .toList();
        compatible?.sort(
          (a, b) => b.note.updatedAt.compareTo(a.note.updatedAt),
        );
        records.add(NotesSyncRecord(note, compatible?.firstOrNull?.asset));
        continue;
      }
      final digest = sha256.convert(image.bytes).toString();
      if (published.add(digest)) await uploadAsset(digest, image.bytes);
      records.add(
        NotesSyncRecord(
          note,
          NotesSyncAsset._(
            digest: digest,
            quality: image.quality,
            warning: image.warning,
            provenance: _attachmentProvenance(image.provenance),
          ),
        ),
      );
    }
    final deletions = store.permanentDeletions();
    return NotesSyncManifest._(
      records.where((record) => !deletions.contains(record.note.id)),
      deletions,
      missingAttachments: missing,
    );
  }

  Future<NotesSyncMergeResult> merge(
    Iterable<NotesSyncManifest> snapshots, {
    required Future<Uint8List?> Function(String sha256) fetchAsset,
    void Function()? onCommittedChange,
  }) async {
    final byId = <AnnotationId, List<NotesSyncRecord>>{};
    final deletions = <AnnotationId>{};
    for (final manifest in snapshots) {
      deletions.addAll(manifest.deletions);
      for (final record in manifest.records) {
        byId.putIfAbsent(record.note.id, () => []).add(record);
      }
    }

    var changed = store.mergePermanentDeletions(deletions);
    if (changed > 0) onCommittedChange?.call();
    var conflicts = 0;
    var pendingAttachments = 0;
    final permanent = store.permanentDeletions();
    for (final item in byId.entries) {
      if (permanent.contains(item.key)) continue;
      final candidates = item.value
        ..sort((a, b) => b.note.updatedAt.compareTo(a.note.updatedAt));
      final incoming = candidates.first.note;
      final current = store.noteForSync(incoming.id);
      if (candidates.any(
            (candidate) =>
                !_sameAnchor(candidate.note, incoming) ||
                (candidate.note.updatedAt.isAtSameMomentAs(
                      incoming.updatedAt,
                    ) &&
                    !_sameNote(candidate.note, incoming)),
          ) ||
          (current != null &&
              (!_sameAnchor(current, incoming) ||
                  (current.updatedAt.isAtSameMomentAs(incoming.updatedAt) &&
                      !_sameNote(current, incoming))))) {
        conflicts++;
        continue;
      }

      final update =
          current == null || incoming.updatedAt.isAfter(current.updatedAt);
      final selected = update ? _keepKnownSource(incoming, current) : current;
      final asset = candidates
          .map((candidate) => candidate.asset)
          .nonNulls
          .firstOrNull;
      var installed = false;
      if (asset != null) {
        final saved = await _readLocalAttachment(selected);
        if (saved == null) {
          final bytes = await fetchAsset(asset.digest);
          if (bytes == null ||
              !_isPng(bytes) ||
              sha256.convert(bytes).toString() != asset.digest) {
            pendingAttachments++;
            continue;
          }
          try {
            installed = await attachments.restoreExact(
              selected,
              asset.image(bytes),
            );
          } on FormatException {
            pendingAttachments++;
            continue;
          } on StateError {
            // A different existing image or damaged attachment needs user
            // attention. Keep it and its note intact.
            conflicts++;
            continue;
          }
        } else if (update &&
            sha256.convert(saved.bytes).toString() != asset.digest) {
          conflicts++;
          continue;
        }
      } else if (selected.kind != AnnotationKind.bookmark &&
          await _readLocalAttachment(selected) == null) {
        pendingAttachments++;
      }

      try {
        if (update && !store.saveFromSync(selected, expected: current)) {
          conflicts++;
          if (installed) await _discardIfUnused(selected, asset!.digest);
          continue;
        }
        if (installed && !update) {
          final local = store.noteForSync(selected.id);
          if (local == null || !_sameAnchor(local, selected)) {
            await attachments.discardNew(
              selected,
              expectedSha256: asset!.digest,
            );
            continue;
          }
        }
      } catch (_) {
        if (installed) await _discardIfUnused(selected, asset!.digest);
        rethrow;
      }
      if (update || installed) {
        changed++;
        onCommittedChange?.call();
      }
    }
    return NotesSyncMergeResult(
      changed: changed,
      conflicts: conflicts,
      pendingAttachments: pendingAttachments,
    );
  }

  Future<ResolvedAnnotationImage?> _readLocalAttachment(Annotation note) async {
    try {
      return await attachments.read(note);
    } on FormatException {
      return null;
    }
  }

  Future<void> _discardIfUnused(Annotation note, String digest) async {
    final local = store.noteForSync(note.id);
    if (local == null || !_sameAnchor(local, note)) {
      await attachments.discardNew(note, expectedSha256: digest);
    }
  }

  static bool _isPng(Uint8List bytes) {
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length <= signature.length || bytes.length > maxAttachmentBytes) {
      return false;
    }
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    return true;
  }
}

final _digestPattern = RegExp(r'^[a-f0-9]{64}$');

// V1 is the on-disk protocol. Annotation.fromJson also handles older local
// database shapes, whose defaults must never replace fields in a sync record.
const _noteV1Fields = {
  'id',
  'documentId',
  'pageId',
  'publicationId',
  'pageIndex',
  'kind',
  'body',
  'title',
  'reviewStatus',
  'deletedAt',
  'source',
  'region',
  'style',
  'tags',
  'coordinateSpaceVersion',
  'createdAt',
  'updatedAt',
};

void _validateV1Annotation(Map<String, Object?> note) {
  final style = _object(note['style'], {'color', 'strokeWidth', 'opacity'});
  if (note['title'] is! String ||
      note['reviewStatus'] is! String ||
      note['tags'] is! List<Object?> ||
      note['coordinateSpaceVersion'] is! int ||
      style['color'] is! int ||
      style['strokeWidth'] is! num ||
      style['opacity'] is! num) {
    throw const FormatException('Invalid v1 annotation fields');
  }
  if (note['region'] != null) {
    _object(note['region'], {'left', 'top', 'right', 'bottom'});
  }
  if (note['source'] != null) {
    final source = _object(note['source'], {
      'seriesTitle',
      'publicationTitle',
      'seriesId',
      'fingerprint',
      'format',
    });
    if (source['seriesId'] != null) _id(source['seriesId']);
  }
  readSyncTimestamp(note['createdAt']);
  readSyncTimestamp(note['updatedAt']);
  if (note['deletedAt'] != null) readSyncTimestamp(note['deletedAt']);
}

Map<String, Object?> _object(Object? value, Set<String> fields) {
  if (value is! Map<String, Object?> || !value.keys.every(fields.contains)) {
    throw const FormatException('Invalid notes sync object');
  }
  return value;
}

String _id(Object? value) {
  if (value is! String ||
      value.isEmpty ||
      value.length > 1024 ||
      value.contains('\u0000')) {
    throw const FormatException('Invalid notes sync identity');
  }
  return value;
}

const _provenanceText = ['seriesTitle', 'publicationTitle', 'fingerprint'];
const _provenanceFields = {..._provenanceText, 'pageIndex'};

Map<String, Object?>? _attachmentProvenance(Map<String, Object?>? source) {
  if (source == null) return null;
  return {
    for (final key in _provenanceText)
      if (source[key] case final String value) key: value,
    if (source['pageIndex'] case final int page when page >= 0)
      'pageIndex': page,
  };
}

bool _sameAnchor(Annotation a, Annotation b) =>
    a.documentId == b.documentId &&
    a.pageId == b.pageId &&
    a.publicationId == b.publicationId &&
    a.pageIndex == b.pageIndex &&
    a.kind == b.kind &&
    a.region == b.region &&
    a.coordinateSpaceVersion == b.coordinateSpaceVersion &&
    a.createdAt.isAtSameMomentAs(b.createdAt) &&
    (a.source?.fingerprint == null ||
        b.source?.fingerprint == null ||
        a.source?.fingerprint == b.source?.fingerprint);

bool _sameNote(Annotation a, Annotation b) {
  final first = a.toJson(), second = b.toJson();
  // Optional display provenance may have been enriched from the local
  // library without changing the user's annotation or its edit timestamp.
  if (a.source == null || b.source == null) {
    first.remove('source');
    second.remove('source');
  }
  return jsonEncode(first) == jsonEncode(second);
}

Annotation _keepKnownSource(Annotation incoming, Annotation? current) {
  final known = current?.source;
  if (incoming.source != null || known == null) return incoming;
  return Annotation.fromJson({...incoming.toJson(), 'source': known.toJson()});
}
