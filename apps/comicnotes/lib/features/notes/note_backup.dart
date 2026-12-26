import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart'
    show SqliteAnnotationStore;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'note_attachments.dart';
import 'note_export_service.dart';
import 'note_sources.dart';

class NoteBackupResult {
  const NoteBackupResult(this.directory, this.noteCount, this.warnings);
  final String directory;
  final int noteCount;
  final List<String> warnings;
}

class NoteRestoreResult {
  const NoteRestoreResult({
    required this.created,
    required this.skipped,
    required this.conflicts,
    this.deletionConflicts = const [],
    required this.warnings,
  });
  final int created, skipped;
  final List<String> conflicts, warnings;

  /// The subset of conflicts where restoring would undo a permanent deletion.
  final List<String> deletionConflicts;
}

class _BackupRecord {
  const _BackupRecord(this.note, this.image);
  final Annotation note;
  final _BackupImage? image;
}

class _BackupImage {
  const _BackupImage({
    required this.file,
    required this.digest,
    required this.quality,
    required this.warning,
    required this.provenance,
  });

  static const _maxBytes = 256 * 1024 * 1024;
  final File file;
  final String digest;
  final AnnotationImageQuality quality;
  final String? warning;
  final Map<String, Object?>? provenance;

  Stream<List<int>> _checkedChunks() async* {
    // The manifest accepts only images/<sha256>.png. Check its directories and
    // the file again on each read in case the selected backup has changed.
    final images = file.parent;
    if (await FileSystemEntity.type(images.parent.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(images.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw FormatException(tr('备份图片缺失或包含链接'));
    }
    if (await file.length() > _maxBytes) {
      throw FormatException(tr('备份图片过大'));
    }
    var size = 0;
    await for (final chunk in file.openRead()) {
      size += chunk.length;
      if (size > _maxBytes) throw FormatException(tr('备份图片过大'));
      yield chunk;
    }
  }

  void _verify(Digest actual) {
    if (actual.toString() != digest) {
      throw FormatException(tr('备份图片校验失败；原笔记未修改'));
    }
  }

  Future<void> validate() async =>
      _verify(await sha256.bind(_checkedChunks()).first);

  Future<ResolvedAnnotationImage> read() async {
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in _checkedChunks()) {
      buffer.add(chunk);
    }
    final bytes = buffer.takeBytes();
    _verify(sha256.convert(bytes));
    return ResolvedAnnotationImage(
      bytes: bytes,
      alreadyCropped: true,
      quality: quality,
      warning: warning,
      provenance: provenance,
    );
  }
}

/// Portable notes only: no library replacement, credentials, or original files.
/// Images are published before the single atomic store write; a failed write
/// removes only images created by this restore. Interrupted unreferenced images
/// can be recovered by retrying, or reclaimed by attachment maintenance.
class NoteBackup {
  const NoteBackup({
    required this.store,
    required this.attachments,
    this.catalog,
  });
  final AnnotationStore store;
  final NoteAttachments attachments;
  final LibraryCatalog? catalog;
  static const _manifest = 'notes-backup.json';
  static const _format = 'manjian-notes-backup';

  List<Annotation> _allNotes([
    AnnotationVisibility visibility = const AnnotationVisibility(),
  ]) {
    final query = AnnotationQuery(
      deletion: AnnotationDeletion.all,
      visibility: visibility,
    );
    return store.query(
      AnnotationQuery(
        deletion: AnnotationDeletion.all,
        visibility: visibility,
        limit: store.count(query).clamp(1, 1 << 30),
      ),
    );
  }

  Future<NoteBackupResult> create(
    String destination, {
    AnnotationVisibility Function()? readVisibility,
  }) async {
    final root = Directory(destination).absolute;
    if (!await root.exists()) throw StateError(tr('备份目标目录不存在'));
    final managed = p.normalize(p.absolute(attachments.directory));
    if (p.equals(managed, root.path) || p.isWithin(managed, root.path)) {
      throw StateError(tr('请选择笔记附件目录之外的备份位置'));
    }
    final entries = {
      for (final entry in catalog?.entries ?? <LibraryEntry>[])
        entry.document.id: entry,
    };
    final notes = _allNotes(
      readVisibility?.call() ?? const AnnotationVisibility(),
    );
    final exported = <Annotation>[];
    final stage = await root.createTemp('.manjian-notes-backup-');
    var published = false;
    try {
      await Directory(p.join(stage.path, 'images')).create();
      final assets = <String, Object?>{};
      final warnings = <String>[];
      for (final note in notes) {
        if (note.kind == AnnotationKind.bookmark) {
          exported.add(withNoteSource(note, entries[note.documentId]));
          continue;
        }
        ResolvedAnnotationImage? image;
        try {
          image = await attachments.read(note);
        } catch (_) {
          warnings.add(trf('{id}：附件校验失败，已保留文字与出处', {'id': note.id.value}));
          final inspection = await attachments.inspect(note);
          exported.add(
            withNoteSource(
              note,
              entries[note.documentId],
              provenance: inspection.provenance,
            ),
          );
          continue;
        }
        if (image == null) {
          warnings.add(trf('{id}：附件缺失，已保留文字与出处', {'id': note.id.value}));
          final inspection = await attachments.inspect(note);
          exported.add(
            withNoteSource(
              note,
              entries[note.documentId],
              provenance: inspection.provenance,
            ),
          );
          continue;
        }
        final digest = sha256.convert(image.bytes).toString();
        exported.add(
          withNoteSource(
            note,
            entries[note.documentId],
            provenance: image.provenance ?? const {},
          ),
        );
        final name = 'images/$digest.png';
        await File(
          p.join(stage.path, name),
        ).writeAsBytes(image.bytes, flush: true);
        assets[note.id.value] = {
          'path': name,
          'sha256': digest,
          'quality': image.quality.name,
          'warning': image.warning,
          'provenance': image.provenance,
        };
      }
      await File(p.join(stage.path, _manifest)).writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'format': _format,
          'schemaVersion': switch (exported) {
            _ when exported.any((note) => note.point != null) => 3,
            _ when exported.any((note) => note.spread != null) => 2,
            _ => 1,
          },
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'annotations': exported.map((n) => n.toJson()).toList(),
          'assets': assets,
          'warnings': warnings,
        }),
        flush: true,
      );
      final visibility = readVisibility?.call();
      if (visibility != null && !notes.every(visibility.includes)) {
        throw StateError(tr('笔记可见范围有变化，请重试备份'));
      }
      final output = p.join(root.path, 'Manjian-notes-${generateUuidV4()}');
      await stage.rename(output);
      published = true;
      return NoteBackupResult(
        output,
        notes.length,
        List.unmodifiable(warnings),
      );
    } finally {
      if (!published && await stage.exists()) {
        await stage.delete(recursive: true);
      }
    }
  }

  Future<List<_BackupRecord>> _inspect(String directory) async {
    final root = p.normalize(p.absolute(directory));
    if (await FileSystemEntity.type(root, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(
              p.join(root, _manifest),
              followLinks: false,
            ) !=
            FileSystemEntityType.file) {
      throw FormatException(tr('请选择完整的漫笺笔记备份目录'));
    }
    final json = jsonDecode(await File(p.join(root, _manifest)).readAsString());
    if (json is! Map<String, dynamic> || json['format'] != _format) {
      throw FormatException(tr('不支持的笔记备份格式或版本'));
    }
    try {
      return switch (json['schemaVersion']) {
        int version when version >= 1 && version <= 3 => await _readArchive(
          root,
          json,
        ),
        _ => throw FormatException(tr('不支持的笔记备份格式或版本')),
      };
    } on TypeError {
      throw FormatException(tr('笔记备份内容格式错误'));
    } on ArgumentError {
      throw FormatException(tr('笔记备份内容格式错误'));
    }
  }

  Future<List<_BackupRecord>> _readArchive(
    String root,
    Map<String, dynamic> json,
  ) async {
    final notes = (json['annotations'] as List)
        .map((n) => Annotation.fromJson(Map<String, Object?>.from(n as Map)))
        .toList();
    final version = json['schemaVersion'] as int;
    if ((version < 2 && notes.any((note) => note.spread != null)) ||
        (version < 3 && notes.any((note) => note.point != null))) {
      throw FormatException(tr('不支持的笔记备份格式或版本'));
    }
    final ids = notes.map((n) => n.id.value).toSet();
    if (ids.length != notes.length) throw FormatException(tr('备份包含重复笔记身份'));
    final assets = Map<String, dynamic>.from(json['assets'] as Map);
    if (assets.keys.any((id) => !ids.contains(id))) {
      throw FormatException(tr('备份包含未知附件'));
    }
    final result = <_BackupRecord>[];
    for (final note in notes) {
      final asset = assets.containsKey(note.id.value)
          ? assets[note.id.value] as Map<String, dynamic>
          : null;
      _BackupImage? image;
      if (asset != null) {
        final digest = asset['sha256'] as String;
        final path = asset['path'] as String;
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
            path != 'images/$digest.png' ||
            note.kind == AnnotationKind.bookmark) {
          throw FormatException(tr('无效的备份图片路径'));
        }
        image = _BackupImage(
          file: File(p.join(root, path)),
          digest: digest,
          quality: AnnotationImageQuality.values.byName(
            asset['quality'] as String,
          ),
          warning: asset['warning'] as String?,
          provenance: asset['provenance'] == null
              ? null
              : Map<String, Object?>.from(asset['provenance'] as Map),
        );
        await image.validate();
      }
      result.add(_BackupRecord(note, image));
    }
    return result;
  }

  /// Existing identities are never silently overwritten, including trash.
  Future<NoteRestoreResult> restore(String directory) async {
    final records = await _inspect(directory);
    final current = {for (final note in _allNotes()) note.id: note};
    final incoming = <_BackupRecord>[];
    final conflicts = <String>[];
    final deleted = <String>[];
    bool deletionConflict(_BackupRecord record) {
      final id = record.note.id;
      if (store case SqliteAnnotationStore db
          when db.isPermanentlyDeleted(id)) {
        deleted.add(id.value);
        conflicts.add(id.value);
        return true;
      }
      return false;
    }

    var skipped = 0;
    for (final record in records) {
      final existing = current[record.note.id];
      if (existing == null) {
        if (!deletionConflict(record)) incoming.add(record);
      } else if (_sameNote(existing, record.note)) {
        final image = record.image;
        if (image != null) {
          try {
            final saved = await attachments.read(existing);
            if (saved == null ||
                sha256.convert(saved.bytes).toString() != image.digest) {
              conflicts.add(existing.id.value);
              continue;
            }
          } catch (_) {
            conflicts.add(existing.id.value);
            continue;
          }
        }
        skipped++;
      } else {
        conflicts.add(existing.id.value);
      }
    }
    final installed = <_BackupRecord>{};
    final warnings = <String>[];
    try {
      for (final record in incoming) {
        if (record.image case final image?) {
          if (await attachments.restoreExact(record.note, await image.read())) {
            installed.add(record);
          }
        }
      }
      // Recheck after async image installation. Never overwrite a note created
      // by another screen while this restore was preparing its attachments.
      incoming.removeWhere(deletionConflict);
      final ids = incoming.map((r) => r.note.id).toList();
      if (ids.isNotEmpty &&
          store.count(
                AnnotationQuery(
                  annotationIds: ids,
                  deletion: AnnotationDeletion.all,
                ),
              ) >
              0) {
        throw StateError(tr('恢复期间笔记已变化，请重试；已有记录未覆盖'));
      }
      if (incoming.isNotEmpty) store.saveAll(incoming.map((r) => r.note));
      // Only uncommitted images need cleanup, including late deletions.
      installed.removeAll(incoming);
    } finally {
      for (final record in installed) {
        // A newer committed record is authoritative, even during rollback.
        if (store.count(
              AnnotationQuery(
                annotationIds: [record.note.id],
                deletion: AnnotationDeletion.all,
              ),
            ) ==
            0) {
          try {
            await attachments.discardNew(
              record.note,
              expectedSha256: record.image!.digest,
            );
          } catch (error) {
            if (error is! FileSystemException &&
                error is! FormatException &&
                error is! StateError) {
              rethrow;
            }
            // A changed attachment is not ours to remove. Leave it for
            // maintenance, and still clean the rest of the batch.
            warnings.add(
              trf('{id}：附件未清理，请检查笔记附件', {'id': record.note.id.value}),
            );
          }
        }
      }
    }
    for (final record in incoming) {
      if (record.image == null && record.note.kind != AnnotationKind.bookmark) {
        warnings.add(trf('{id}：备份没有图片，文字和出处已恢复', {'id': record.note.id.value}));
      }
    }
    return NoteRestoreResult(
      created: incoming.length,
      skipped: skipped,
      conflicts: List.unmodifiable(conflicts),
      deletionConflicts: List.unmodifiable(deleted),
      warnings: List.unmodifiable(warnings),
    );
  }

  static bool _sameNote(Annotation existing, Annotation incoming) {
    final current = existing.toJson(), restored = incoming.toJson();
    // A legacy backup can enrich display provenance without changing the note.
    // Missing optional snapshots do not turn identical user content into a
    // conflict; known, differing snapshots still do. Existing data stays intact.
    final currentSource = current['source'] as Map<String, Object?>?;
    final restoredSource = restored['source'] as Map<String, Object?>?;
    if (currentSource == null || restoredSource == null) {
      current.remove('source');
      restored.remove('source');
    } else if (currentSource['seriesId'] == null ||
        restoredSource['seriesId'] == null) {
      currentSource.remove('seriesId');
      restoredSource.remove('seriesId');
    }
    return jsonEncode(current) == jsonEncode(restored);
  }
}
