import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';

import '../notes/note_attachments.dart';
import '../notes/note_export_service.dart';
import 'sync_timestamp.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class NotesSyncManifest {
  NotesSyncManifest._(
    Iterable<NotesSyncRecord> records,
    Iterable<AnnotationId> deletions, {
    Iterable<NotesSyncRecord> conflicts = const [],
    this.missingAttachments = 0,
  }) : records = List.unmodifiable(
         records.toList()
           ..sort((a, b) => a.note.id.value.compareTo(b.note.id.value)),
       ),
       conflicts = List.unmodifiable(
         conflicts.toList()..sort((a, b) => a.key.compareTo(b.key)),
       ),
       deletions = Set.unmodifiable(deletions);

  final List<NotesSyncRecord> records;
  final List<NotesSyncRecord> conflicts;
  final Set<AnnotationId> deletions;
  final int missingAttachments;

  Iterable<NotesSyncRecord> get allVersions sync* {
    yield* records;
    yield* conflicts;
  }

  Set<String> get assetDigests => {
    for (final record in allVersions)
      if (record.asset case final asset?) asset.digest,
  };

  NotesSyncManifest restrictTo(Set<String> documents) => NotesSyncManifest._(
    records.where((r) => documents.contains(r.note.documentId.value)),
    deletions,
    conflicts: conflicts.where(
      (r) => documents.contains(r.note.documentId.value),
    ),
  );

  int get version {
    var version = 2;
    for (final record in allVersions) {
      if (record.note.point != null) return 4;
      if (record.note.spread != null) version = 3;
    }
    return version;
  }

  String encode() => jsonEncode(toJson());

  Map<String, Object?> toJson() => {
    'format': 'manjian-notes-sync',
    'version': version,
    'records': records.map((record) => record.toJson()).toList(),
    'conflicts': conflicts.map((record) => record.toJson()).toList(),
    'deleted': deletions.map((id) => id.value).toList()..sort(),
  };

  factory NotesSyncManifest.decode(String text) =>
      NotesSyncManifest.fromJson(jsonDecode(text));

  factory NotesSyncManifest.fromJson(Object? json, {int? expectedVersion}) {
    try {
      if (json
          case final Map<String, Object?> object &&
              {
                'format': 'manjian-notes-sync',
                'version': final int version,
                'records': final List<Object?> rawRecords,
                'deleted': final List<Object?> rawDeleted,
              }
          when (expectedVersion == null || version == expectedVersion) &&
              ((version == 1 && object.length == 4) ||
                  ((version >= 2 && version <= 4) &&
                      object.length == 5 &&
                      object['conflicts'] is List<Object?>))) {
        final ids = <AnnotationId>{};
        final deletions = rawDeleted.map((id) => AnnotationId(_id(id))).toSet();
        final records = <NotesSyncRecord>[];
        for (final raw in rawRecords) {
          final record = NotesSyncRecord._fromJson(raw, version: version);
          if (!ids.add(record.note.id) || deletions.contains(record.note.id)) {
            throw const FormatException('Invalid annotation');
          }
          records.add(record);
        }
        final variants = <String>{};
        final conflicts = <NotesSyncRecord>[];
        if (version >= 2) {
          for (final raw in object['conflicts'] as List<Object?>) {
            final record = NotesSyncRecord._fromJson(raw, version: version);
            if (!variants.add(record.key) ||
                deletions.contains(record.note.id)) {
              throw const FormatException('Invalid annotation conflict');
            }
            conflicts.add(record);
          }
        }
        return NotesSyncManifest._(records, deletions, conflicts: conflicts);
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
  const NotesSyncRecord(this.state, this.asset);

  final AnnotationSyncState state;
  final NotesSyncAsset? asset;
  Annotation get note => state.note;

  String get key =>
      sha256.convert(utf8.encode(jsonEncode(toJson()))).toString();

  Map<String, Object?> toJson() => {
    ...state.toJson(),
    if (asset case final image?) 'image': image.toJson(),
  };

  factory NotesSyncRecord._fromJson(Object? raw, {required int version}) {
    final row = _object(raw, {
      'note',
      'image',
      if (version >= 2) ...{'content', 'trash'},
    });
    final value = _object(row['note'], {
      ..._noteV1Fields,
      if (version >= 3) 'spread',
      if (version >= 4) 'point',
    });
    if (!_noteV1Fields.every(value.containsKey)) {
      throw const FormatException('Incomplete annotation');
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
    if (value.containsKey('spread')) _validateSpread(value['spread']);
    if (value.containsKey('point')) _object(value['point'], {'x', 'y'});
    final note = Annotation.fromJson(value);
    if (!note.style.strokeWidth.isFinite || !note.style.opacity.isFinite) {
      throw const FormatException('Invalid annotation');
    }
    final image = row['image'];
    if (image != null && note.kind == AnnotationKind.bookmark) {
      throw const FormatException('Invalid bookmark attachment');
    }
    return NotesSyncRecord(
      AnnotationSyncState(
        note,
        content: row.containsKey('content')
            ? AnnotationSyncRevision.fromJson(row['content'])
            : null,
        trash: row.containsKey('trash')
            ? AnnotationSyncRevision.fromJson(row['trash'])
            : null,
      ),
      image == null ? null : NotesSyncAsset._fromJson(image),
    );
  }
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

  // Account sync never opens attachment files or publishes image references.
  NotesSyncManifest textSnapshot(bool Function(Annotation) allowed) {
    final deleted = store.permanentDeletions();
    return NotesSyncManifest._(
      [
        for (final state in store.readAllForSync())
          if (!deleted.contains(state.note.id) && allowed(state.note))
            NotesSyncRecord(state, null),
      ],
      deleted,
      conflicts: [
        for (final raw in store.conflictsForSync().values)
          for (final variant in _readVariants(raw))
            if (!deleted.contains(variant.note.id) && allowed(variant.note))
              NotesSyncRecord(variant.state, null),
      ],
    );
  }

  /// References are emitted only after the respective asset was uploaded or
  /// found in a previously committed manifest. A missing local copy does not
  /// erase a valid previously published reference for the same anchor.
  Future<NotesSyncManifest> snapshot({
    Iterable<NotesSyncManifest> previous = const [],
    required Future<void> Function(String sha256, Uint8List png) uploadAsset,
    Future<Uint8List?> Function(String sha256)? recoverConflictAsset,
  }) async {
    final published = <String>{};
    final earlier = <AnnotationId, List<NotesSyncRecord>>{};
    for (final manifest in previous) {
      published.addAll(manifest.assetDigests);
      for (final record in manifest.allVersions) {
        if (record.asset != null) {
          earlier.putIfAbsent(record.note.id, () => []).add(record);
        }
      }
    }
    final notes = store.readAllForSync();
    final variants = store
        .conflictsForSync()
        .values
        .expand(_readVariants)
        .toList();
    final records = <NotesSyncRecord>[];
    var missing = 0;
    for (final state in notes) {
      final note = state.note;
      if (note.kind == AnnotationKind.bookmark) {
        records.add(NotesSyncRecord(state, null));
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
        records.add(NotesSyncRecord(state, compatible?.firstOrNull?.asset));
        continue;
      }
      final digest = sha256.convert(image.bytes).toString();
      if (published.add(digest)) await uploadAsset(digest, image.bytes);
      records.add(
        NotesSyncRecord(
          state,
          NotesSyncAsset._(
            digest: digest,
            quality: image.quality,
            warning: image.warning,
            provenance: _attachmentProvenance(image.provenance),
          ),
        ),
      );
    }
    final outgoingVariants = <String, NotesSyncRecord>{};
    for (final variant in variants) {
      final asset = variant.asset;
      if (asset == null || published.contains(asset.digest)) {
        outgoingVariants[variant.key] = variant;
        continue;
      }
      // A conflict may have come from a previously selected sync directory.
      // Carry its content forward, and only publish an image that exists here.
      final image = await _readLocalAttachment(variant.note);
      final local = image?.bytes;
      var bytes =
          local != null &&
              _isPng(local) &&
              sha256.convert(local).toString() == asset.digest
          ? local
          : null;
      if (bytes == null && recoverConflictAsset != null) {
        bytes = await recoverConflictAsset(asset.digest);
        if (bytes == null) {
          throw StateError('Missing saved conflict attachment');
        }
      }
      if (bytes != null) {
        await uploadAsset(asset.digest, bytes);
        published.add(asset.digest);
        outgoingVariants[variant.key] = variant;
      } else {
        missing++;
        final withoutAsset = NotesSyncRecord(variant.state, null);
        outgoingVariants[withoutAsset.key] = withoutAsset;
      }
    }
    final deletions = store.permanentDeletions();
    return NotesSyncManifest._(
      records.where((record) => !deletions.contains(record.note.id)),
      deletions,
      conflicts: outgoingVariants.values.where(
        (record) => !deletions.contains(record.note.id),
      ),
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
      for (final record in manifest.allVersions) {
        byId.putIfAbsent(record.note.id, () => []).add(record);
      }
    }

    for (final entry in store.conflictsForSync().entries) {
      byId.putIfAbsent(entry.key, () => []).addAll(_readVariants(entry.value));
    }

    var changed = store.mergePermanentDeletions(deletions);
    if (changed > 0) onCommittedChange?.call();
    var conflicts = 0;
    var pendingAttachments = 0;
    final permanent = store.permanentDeletions();
    for (final item in byId.entries) {
      if (permanent.contains(item.key)) continue;
      final id = item.key;
      final current = store.readForSync(id);
      final previousConflict = store.conflictForSync(id);
      final versions = _variants(item.value, current);
      final fork = _NoteFork(versions);
      if (fork.conflicts) {
        final retained = store.saveSyncConflict(
          id,
          jsonEncode(
            fork.retainedVersions.map((record) => record.toJson()).toList(),
          ),
        );
        if (retained) conflicts++;
        continue;
      }
      final selected = fork.select(current: current);
      final result = await _apply(
        selected,
        asset: fork.assetFor(selected.note),
        current: current,
        previousConflict: previousConflict,
        fetchAsset: fetchAsset,
      );
      if (result.changed) {
        changed++;
        onCommittedChange?.call();
      }
      if (result.conflict) conflicts++;
      if (result.pendingAttachment) pendingAttachments++;
    }
    return NotesSyncMergeResult(
      changed: changed,
      conflicts: conflicts,
      pendingAttachments: pendingAttachments,
    );
  }

  List<NotesSyncConflict> get conflicts => [
    for (final entry in store.conflictsForSync().entries)
      ?_conflictFor(entry.key, entry.value),
  ];

  NotesSyncConflict? _conflictFor(AnnotationId id, String stored) {
    final current = store.readForSync(id);
    final fork = _NoteFork(_variants(_readVariants(stored), current));
    return fork.conflicts
        ? NotesSyncConflict(
            id: id,
            local: current?.note,
            versions: fork.retainedVersions,
            contentVersions: fork.contentChoices,
            trashVersions: fork.trashChoices,
            anchorConflict: fork.anchorConflict,
            contentConflict: fork.contentConflict,
            trashConflict: fork.trashConflict,
          )
        : null;
  }

  /// Resolve only the conflicting domains. All observed versions become
  /// ancestors of the chosen one so an unchanged offline snapshot cannot
  /// reopen the same conflict. The compare-and-save also covers downloads.
  Future<void> resolveConflict(
    AnnotationId id, {
    String? contentSelection,
    String? trashSelection,
    required Future<Uint8List?> Function(String sha256) fetchAsset,
  }) async {
    final previousConflict = store.conflictForSync(id);
    if (previousConflict == null) throw StateError(tr('冲突已处理，请重新查看'));
    final current = store.readForSync(id);
    final fork = _NoteFork(_variants(_readVariants(previousConflict), current));
    if (!fork.conflicts) throw StateError(tr('冲突已处理，请重新查看'));
    if (fork.anchorConflict) throw StateError(tr('笔记出处不一致，无法直接替换'));
    final chosenContent = _choose(
      fork.content,
      contentSelection,
      fork.contentConflict,
    );
    final chosenTrash = _choose(fork.trash, trashSelection, fork.trashConflict);
    final selected = fork.select(
      current: current,
      chosenContent: chosenContent,
      chosenTrash: chosenTrash,
    );
    final result = await _apply(
      selected,
      asset: chosenContent?.asset ?? fork.assetFor(selected.note),
      current: current,
      previousConflict: previousConflict,
      fetchAsset: fetchAsset,
      notify: true,
    );
    if (result.pendingAttachment && !result.changed) {
      throw StateError(tr('图片暂不可用，请同步后重试'));
    }
    if (result.conflict) throw StateError(tr('本机笔记或图片已变更，请重新查看'));
  }

  static NotesSyncRecord? _choose(
    List<NotesSyncRecord> versions,
    String? selection,
    bool conflict,
  ) {
    if (!conflict) return null;
    final version = versions
        .where((version) => version.key == selection)
        .firstOrNull;
    if (version == null) throw StateError(tr('笔记版本已变更，请重新查看'));
    return version;
  }

  Future<({bool changed, bool conflict, bool pendingAttachment})> _apply(
    AnnotationSyncState selected, {
    required NotesSyncAsset? asset,
    required AnnotationSyncState? current,
    required String? previousConflict,
    required Future<Uint8List?> Function(String sha256) fetchAsset,
    bool notify = false,
  }) async {
    final note = selected.note;
    final update =
        previousConflict != null ||
        jsonEncode(selected.toJson()) != jsonEncode(current?.toJson());
    final statusOnly =
        current != null &&
        current.contentRevision.head == selected.contentRevision.head &&
        _sameAnchor(current.note, note);
    const conflict = (changed: false, conflict: true, pendingAttachment: false);
    const pending = (changed: false, conflict: false, pendingAttachment: true);
    var installed = false;
    var pendingAttachment = false;
    // Explicitly resolving a trash fork never touches an existing note's image.
    final checkAttachment = !statusOnly || !notify;
    if (checkAttachment && asset != null) {
      final saved = await _readLocalAttachment(note);
      if (saved == null) {
        Uint8List? bytes;
        try {
          bytes = await fetchAsset(asset.digest);
        } on SourceException catch (error) {
          // A single damaged screenshot must not block the remaining sync.
          if (error.kind != SourceErrorKind.integrity) rethrow;
        }
        if (bytes == null ||
            !_isPng(bytes) ||
            sha256.convert(bytes).toString() != asset.digest) {
          if (!statusOnly) return pending;
          pendingAttachment = true;
        } else {
          try {
            installed = await attachments.restoreExact(
              note,
              asset.image(bytes),
            );
          } on FormatException {
            if (!statusOnly) return pending;
            pendingAttachment = true;
          } on StateError {
            // A different existing image or damaged attachment needs attention.
            return conflict;
          }
        }
      } else if (update &&
          sha256.convert(saved.bytes).toString() != asset.digest) {
        return conflict;
      }
    } else if (checkAttachment &&
        note.kind != AnnotationKind.bookmark &&
        await _readLocalAttachment(note) == null) {
      pendingAttachment = true;
    }

    try {
      if (update &&
          !store.saveFromSync(
            selected,
            expected: current,
            expectedConflict: previousConflict,
            notify: notify,
          )) {
        if (installed) await _discardIfUnused(note, asset!.digest);
        return conflict;
      }
      if (installed && !update) {
        final local = store.noteForSync(note.id);
        if (local == null || !_sameAnchor(local, note)) {
          await attachments.discardNew(note, expectedSha256: asset!.digest);
          return conflict;
        }
      }
    } catch (_) {
      if (installed) await _discardIfUnused(note, asset!.digest);
      rethrow;
    }
    return (
      changed: update || installed,
      conflict: false,
      pendingAttachment: pendingAttachment,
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

const _rectangleFields = {'left', 'top', 'right', 'bottom'};

void _validateSpread(Object? value) {
  final spread = _object(value, {'left', 'right', 'aspectRatio'});
  for (final side in ['left', 'right']) {
    final page = _object(spread[side], {
      'pageId',
      'pageIndex',
      'region',
      'quarterTurns',
      'placement',
    });
    _id(page['pageId']);
    _object(page['region'], _rectangleFields);
    if (page.containsKey('placement')) {
      _object(page['placement'], _rectangleFields);
    }
  }
}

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
    _object(note['region'], _rectangleFields);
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
    a.point == b.point &&
    a.spread == b.spread &&
    a.coordinateSpaceVersion == b.coordinateSpaceVersion &&
    a.createdAt.isAtSameMomentAs(b.createdAt) &&
    (a.source?.fingerprint == null ||
        b.source?.fingerprint == null ||
        a.source?.fingerprint == b.source?.fingerprint);

class NotesSyncConflict {
  const NotesSyncConflict({
    required this.id,
    required this.local,
    required this.versions,
    required this.contentVersions,
    required this.trashVersions,
    required this.anchorConflict,
    required this.contentConflict,
    required this.trashConflict,
  });

  final AnnotationId id;
  final Annotation? local;
  final List<NotesSyncRecord> versions, contentVersions, trashVersions;
  final bool anchorConflict, contentConflict, trashConflict;
}

List<NotesSyncRecord> _readVariants(String stored) =>
    (jsonDecode(stored) as List<Object?>)
        .map((row) => NotesSyncRecord._fromJson(row, version: 4))
        .toList();

List<NotesSyncRecord> _variants(
  Iterable<NotesSyncRecord> records,
  AnnotationSyncState? current,
) {
  final withImages = {
    for (final record in records)
      if (record.asset != null) jsonEncode(record.state.toJson()),
  };
  final versions = <String, NotesSyncRecord>{
    for (final record in records)
      if (record.asset != null ||
          !withImages.contains(jsonEncode(record.state.toJson())))
        record.key: record,
  };
  if (current != null) {
    final local = NotesSyncRecord(current, null);
    final same = records.any(
      (record) =>
          jsonEncode(record.state.toJson()) == jsonEncode(current.toJson()),
    );
    if (!same) versions[local.key] = local;
  }
  return versions.values.toList()..sort((a, b) {
    final order = b.note.updatedAt.compareTo(a.note.updatedAt);
    return order == 0 ? a.key.compareTo(b.key) : order;
  });
}

class _NoteFork {
  _NoteFork(this.versions)
    : anchorConflict = _anchorConflict(versions),
      content = _frontier(versions, trash: false),
      trash = _frontier(versions, trash: true);

  final List<NotesSyncRecord> versions, content, trash;
  final bool anchorConflict;

  late final contentChoices = _distinctVersions(
    content,
    (note) => jsonEncode(
      AnnotationSyncState.contentSnapshot(note, includeTimestamp: false),
    ),
  );

  late final trashChoices = _distinctVersions(
    trash,
    AnnotationSyncState.trashSnapshot,
  );

  bool get contentConflict => contentChoices.length > 1;
  bool get trashConflict => trashChoices.length > 1;

  bool get conflicts => anchorConflict || contentConflict || trashConflict;

  List<NotesSyncRecord> get retainedVersions =>
      anchorConflict ? versions : {...content, ...trash}.toList()
        ..sort((a, b) => a.key.compareTo(b.key));

  NotesSyncAsset? assetFor(Annotation note) => versions
      .where((version) => _sameAnchor(note, version.note))
      .map((version) => version.asset)
      .nonNulls
      .firstOrNull;

  AnnotationSyncState select({
    required AnnotationSyncState? current,
    NotesSyncRecord? chosenContent,
    NotesSyncRecord? chosenTrash,
  }) {
    final body = (chosenContent ?? content.first).state;
    final status = (chosenTrash ?? trash.first).state;
    final knownSource =
        current?.note.source ??
        versions.map((record) => record.note.source).nonNulls.firstOrNull;
    final note = Annotation.fromJson({
      ...(current?.note ?? body.note).toJson(),
      ...AnnotationSyncState.contentSnapshot(body.note),
      'deletedAt': AnnotationSyncState.trashSnapshot(status.note),
      'source': knownSource?.toJson(),
    });
    return AnnotationSyncState(
      note,
      content: _selectRevision(
        content.map((version) => version.state.contentRevision),
        currentRevision: body.content,
        choice: chosenContent == null
            ? null
            : AnnotationSyncState.contentSnapshot(body.note),
      ),
      trash: _selectRevision(
        trash.map((version) => version.state.trashRevision),
        currentRevision: status.trash,
        choice: chosenTrash == null
            ? null
            : ['trash', AnnotationSyncState.trashSnapshot(status.note)],
      ),
    );
  }

  static AnnotationSyncRevision? _selectRevision(
    Iterable<AnnotationSyncRevision> revisions, {
    required AnnotationSyncRevision? currentRevision,
    required Object? choice,
  }) =>
      revisions.map((revision) => revision.head).toSet().length > 1 ||
          choice != null
      ? AnnotationSyncRevision.join(revisions, choice: choice)
      : currentRevision;

  static List<NotesSyncRecord> _frontier(
    List<NotesSyncRecord> versions, {
    required bool trash,
  }) {
    final revisions = {
      for (final version in versions)
        version: trash
            ? version.state.trashRevision
            : version.state.contentRevision,
    };
    final result = <NotesSyncRecord>[];
    for (final candidate in versions) {
      final revision = revisions[candidate]!;
      final dominated = versions.any((other) {
        if (other == candidate) return false;
        final head = revisions[other]!;
        if (head.ancestors.contains(revision.head) &&
            !revision.ancestors.contains(head.head)) {
          return true;
        }
        // The published V1 protocol only had an edit timestamp. Preserve
        // that ordering when both versions lack recorded ancestry. If a
        // revised head has evidence of a branch, wall time cannot win.
        final legacyContent =
            candidate.state.content == null && other.state.content == null;
        return legacyContent &&
            (!trash ||
                (candidate.state.trash == null && other.state.trash == null)) &&
            other.note.updatedAt.isAfter(candidate.note.updatedAt);
      });
      if (!dominated) result.add(candidate);
    }
    final seen = <(String, String?)>{};
    return [
      for (final version in result.isEmpty ? versions : result)
        if (seen.add((
          revisions[version]!.head,
          trash
              ? AnnotationSyncState.trashSnapshot(version.note)
              : jsonEncode(AnnotationSyncState.contentSnapshot(version.note)),
        )))
          version,
    ];
  }

  static List<NotesSyncRecord> _distinctVersions(
    List<NotesSyncRecord> candidates,
    String? Function(Annotation) value,
  ) {
    final seen = <String?>{};
    return [
      for (final record in candidates)
        if (seen.add(value(record.note))) record,
    ];
  }

  static bool _anchorConflict(List<NotesSyncRecord> versions) {
    final anchor = versions
        .firstWhere(
          (record) => record.note.source?.fingerprint != null,
          orElse: () => versions.first,
        )
        .note;
    return versions.any((version) => !_sameAnchor(version.note, anchor));
  }
}
