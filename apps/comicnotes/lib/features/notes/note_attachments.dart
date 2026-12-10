import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

import 'note_export_service.dart';

enum NoteAttachmentState {
  healthy,
  missing,
  corrupt,
  anchorMismatch,
  notRequired,
}

class NoteAttachmentInspection {
  const NoteAttachmentInspection({
    required this.state,
    this.byteLength = 0,
    this.provenance = const {},
    this.message,
    this.hasMetadata = false,
  });

  final NoteAttachmentState state;
  final int byteLength;
  final Map<String, Object?> provenance;
  final String? message;
  final bool hasMetadata;
  String? get fingerprint => provenance['fingerprint'] is String
      ? provenance['fingerprint'] as String
      : null;

  bool conflictsWithSource(Annotation note) {
    final captured = fingerprint;
    final snapshot = note.source?.fingerprint;
    return captured != null &&
        captured.isNotEmpty &&
        snapshot != null &&
        snapshot.isNotEmpty &&
        captured != snapshot;
  }
}

class NoteAttachmentStatistics {
  const NoteAttachmentStatistics({
    required this.noteCount,
    required this.imageCount,
    required this.totalBytes,
    required this.orphanCount,
    required this.orphanBytes,
    required this.missingCount,
    required this.corruptCount,
    required this.anchorMismatchCount,
  });

  final int noteCount, imageCount, totalBytes, orphanCount, orphanBytes;
  final int missingCount, corruptCount, anchorMismatchCount;
  double get averageBytes => imageCount == 0 ? 0 : totalBytes / imageCount;
}

Annotation? resolveLegacyNotePage(Annotation note, ComicDocument document) {
  if (note.spread != null ||
      note.pageIndex == null ||
      note.pageId.value != 'legacy-${note.pageIndex}') {
    return null;
  }
  final page = _stablePageAtSavedIndex(note, document);
  return page == null
      ? null
      : Annotation.fromJson({...note.toJson(), 'pageId': page.id.value});
}

/// Verify the opened edition before resolving a saved index to a local page ID.
int? verifiedNotePageByIndex(
  Annotation note,
  ComicDocument document,
  Document expected,
  String? capturedFingerprint,
) {
  final index = note.pageIndex;
  if (document.id != expected.id ||
      capturedFingerprint == null ||
      capturedFingerprint.isEmpty ||
      capturedFingerprint != expected.fingerprint ||
      capturedFingerprint != document.fingerprint ||
      document.pageCount != expected.pageCount ||
      index == null ||
      index < 0 ||
      index >= document.pageCount) {
    return null;
  }
  final page = document.pageAt(index);
  return page.index == index &&
          page.id.value.isNotEmpty &&
          !page.id.value.startsWith('legacy-')
      ? index
      : null;
}

ComicPage? _stablePageAtSavedIndex(Annotation note, ComicDocument document) {
  final index = note.pageIndex;
  final fingerprint = note.source?.fingerprint;
  if (document.id != note.documentId ||
      (fingerprint != null &&
          fingerprint.isNotEmpty &&
          fingerprint != document.fingerprint) ||
      index == null ||
      index < 0 ||
      index >= document.pageCount) {
    return null;
  }
  final page = document.pageAt(index);
  if (page.index != index ||
      page.id.value.isEmpty ||
      page.id.value.startsWith('legacy-')) {
    return null;
  }
  return page;
}

/// Durable crops, separate from evictable reading/cover caches.
/// Source anchors remain authoritative; edits to content never change them.
class NoteAttachments {
  const NoteAttachments(this.directory);
  final String directory;
  static final _managedName = RegExp(r'^[a-f0-9]{64}$');
  static final _writes = <String, Future<void>>{};
  static final _imageName = RegExp(r'^image(?:-[a-f0-9]{64})?\.png$');

  String _anchor(Annotation note, {String? pageId}) => jsonEncode({
    'documentId': note.documentId.value,
    'pageId': pageId ?? note.pageId.value,
    'region': note.toJson()['region'],
    if (note.point case final point?) 'point': point.toJson(),
    if (note.spread case final spread?) 'spread': spread.toJson(),
    'coordinateSpaceVersion': note.coordinateSpaceVersion,
  });

  bool _matchesAnchor(Annotation note, Map<String, dynamic> metadata) {
    if (metadata['annotationId'] != note.id.value) return false;
    final anchor = _anchor(note);
    if (metadata['anchor'] == anchor) return true;
    final index = note.pageIndex;
    final source = metadata['source'];
    if (index == null ||
        note.pageId.value != 'legacy-$index' ||
        metadata['legacyAnchor'] != anchor ||
        source is! Map ||
        source['documentId'] != note.documentId.value ||
        source['pageIndex'] != index) {
      return false;
    }
    final pageId = source['pageId'];
    return pageId is String &&
        pageId.isNotEmpty &&
        !pageId.startsWith('legacy-') &&
        metadata['anchor'] == _anchor(note, pageId: pageId);
  }

  String _name(Annotation note) =>
      sha256.convert(utf8.encode(note.id.value)).toString();
  String _path(Annotation note) => p.join(directory, _name(note));

  /// Stable managed directory for validated archive staging and rollback.
  String managedPath(Annotation note) => _path(note);

  Future<T> _locked<T>(Annotation note, Future<T> Function() operation) =>
      _lockedPath(_path(note), operation);

  Future<T> _lockedPath<T>(String path, Future<T> Function() operation) async {
    final key = p.normalize(p.absolute(path));
    final previous = _writes[key] ?? Future<void>.value();
    final task = previous.then((_) => operation());
    final settled = task.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _writes[key] = settled;
    try {
      return await task;
    } finally {
      if (identical(_writes[key], settled)) _writes.remove(key);
    }
  }

  /// Save the durable crop before the atomic note-store write. Only a newly
  /// created attachment is rolled back if that write fails; existing data stays.
  Future<void> commit(
    Annotation note,
    ResolvedAnnotationImage image, {
    required Future<void> Function() saveNote,
  }) => _locked(note, () async {
    final created =
        await FileSystemEntity.type(_path(note), followLinks: false) ==
        FileSystemEntityType.notFound;
    await _save(note, image);
    try {
      await saveNote();
    } catch (_) {
      if (created && await Directory(_path(note)).exists()) {
        await Directory(_path(note)).delete(recursive: true);
      }
      rethrow;
    }
  });

  /// Changes only the page identity, under the same lock as attachment writes.
  /// Publishing both exact anchors before the database write leaves the old
  /// note readable if that write fails or the app stops between the two steps.
  Future<Annotation?> migrateLegacyPage(
    Annotation note,
    ComicDocument document, {
    required AnnotationStore store,
  }) async {
    if (note.spread != null) return note;
    final page = _stablePageAtSavedIndex(note, document);
    if (page == null) return note;
    final legacyId = 'legacy-${page.index}';
    final legacy = note.pageId.value == legacyId;
    if (!legacy && note.pageId != page.id) return note;
    return _locked(note, () async {
      Annotation? current() => store
          .query(AnnotationQuery(annotationIds: [note.id], limit: 1))
          .firstOrNull;

      final before = legacy ? current() : note;
      if (before == null || _anchor(before) != _anchor(note)) return before;
      final target = _path(before);
      final type = await FileSystemEntity.type(target, followLinks: false);
      if (legacy && type == FileSystemEntityType.notFound) {
        // Resolve for display only. A preview may still save an attachment using
        // the legacy record. Once present, it can be migrated with the record.
        final latest = current();
        return latest == null
            ? null
            : resolveLegacyNotePage(latest, document) ?? latest;
      }
      if (type != FileSystemEntityType.directory) return before;
      final oldAnchor = _anchor(before, pageId: legacyId);
      final newAnchor = _anchor(before, pageId: page.id.value);
      final metadata = await _metadata(before);
      if (metadata == null || metadata['annotationId'] != before.id.value) {
        return before;
      }
      // Existing stable notes require only a metadata check. Reconcile only
      // attachments left on their exact legacy anchor by an earlier reader.
      if (!legacy && metadata['anchor'] != oldAnchor) return before;
      final source = metadata['source'];
      if (source is! Map ||
          source['documentId'] != before.documentId.value ||
          source['pageIndex'] != page.index) {
        return before;
      }
      final storedFingerprint = source['fingerprint'];
      final snapshotFingerprint = before.source?.fingerprint;
      if ((storedFingerprint != null && storedFingerprint is! String) ||
          (storedFingerprint is String &&
              storedFingerprint.isNotEmpty &&
              storedFingerprint != document.fingerprint) ||
          (snapshotFingerprint != null &&
              snapshotFingerprint.isNotEmpty &&
              snapshotFingerprint != document.fingerprint) ||
          (storedFingerprint != document.fingerprint &&
              snapshotFingerprint != document.fingerprint) ||
          document.fingerprint.isEmpty) {
        return before;
      }
      if (metadata['anchor'] == oldAnchor && source['pageId'] == legacyId) {
        final stage = await Directory(directory).createTemp('.migrate-page-');
        try {
          final pending = File(p.join(stage.path, 'source.json'));
          await pending.writeAsString(
            jsonEncode({
              ...metadata,
              'anchor': newAnchor,
              'legacyAnchor': oldAnchor,
              'source': {...source, 'pageId': page.id.value},
            }),
            flush: true,
          );
          await pending.rename(p.join(target, 'source.json'));
        } finally {
          await stage.delete(recursive: true);
        }
      } else if (metadata['anchor'] != newAnchor ||
          metadata['legacyAnchor'] != oldAnchor ||
          source['pageId'] != page.id.value) {
        return before;
      }
      // Rebase only the verified page change onto any newer content edits.
      final latest = current();
      if (!legacy || latest == null || _anchor(latest) != oldAnchor) {
        return latest;
      }
      final migrated = resolveLegacyNotePage(latest, document);
      if (migrated == null || _anchor(migrated) != newAnchor) return latest;
      store.save(migrated);
      return migrated;
    });
  }

  /// Restore validated PNG bytes without re-encoding: archive checksums and
  /// original pixels remain identical across devices. Existing data is never
  /// replaced. The return value identifies newly created directories for rollback.
  Future<bool> restoreExact(
    Annotation note,
    ResolvedAnnotationImage restored,
  ) => _locked(note, () async {
    if (note.kind == AnnotationKind.bookmark) {
      throw ArgumentError(tr('页面书签无需图片附件'));
    }
    if (!restored.alreadyCropped) {
      throw ArgumentError('Restored attachment must already be cropped');
    }
    await Isolate.run(() => _validatePng(restored.bytes));
    final existing = await read(note);
    if (existing != null) {
      if (sha256.convert(existing.bytes) != sha256.convert(restored.bytes)) {
        throw StateError(tr('已有笔记图片与备份不同，未覆盖'));
      }
      return false;
    }
    if (await FileSystemEntity.type(_path(note), followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError(tr('已有附件与备份冲突，未覆盖'));
    }
    await _publishNew(note, restored, restored.bytes);
    return true;
  });

  Future<void> discardNew(Annotation note, {required String expectedSha256}) =>
      _locked(note, () async {
        final metadata = await _metadata(note);
        if (metadata == null ||
            metadata['sha256'] != expectedSha256 ||
            metadata['annotationId'] != note.id.value ||
            metadata['anchor'] != _anchor(note)) {
          throw StateError(tr('附件内容已改变，未执行回滚删除'));
        }
        if (await FileSystemEntity.type(_path(note), followLinks: false) !=
            FileSystemEntityType.directory) {
          throw StateError(tr('附件路径已改变，未执行回滚删除'));
        }
        await Directory(_path(note)).delete(recursive: true);
      });

  Future<Map<String, dynamic>?> _metadata(Annotation note) async {
    final metadata = File(p.join(_path(note), 'source.json'));
    if (await FileSystemEntity.type(metadata.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final json = jsonDecode(await metadata.readAsString());
    if (json is! Map<String, dynamic>) {
      throw FormatException(tr('笔记图片元数据格式错误'));
    }
    return json;
  }

  String _imagePath(Annotation note, Map<String, dynamic> metadata) {
    final imageName = metadata['imageFile'] ?? 'image.png';
    if (imageName is! String || !_imageName.hasMatch(imageName)) {
      throw FormatException(tr('笔记图片路径无效'));
    }
    return p.join(_path(note), imageName);
  }

  static const _isolateHashThreshold = 64 * 1024;

  static Future<String> _sha256Hex(Uint8List bytes) {
    if (bytes.length < _isolateHashThreshold) {
      return Future.value(sha256.convert(bytes).toString());
    }
    final payload = TransferableTypedData.fromList([bytes]);
    return Isolate.run(
      () => sha256.convert(payload.materialize().asUint8List()).toString(),
      debugName: 'NoteAttachment SHA-256',
    );
  }

  Future<
    ({
      NoteAttachmentInspection inspection,
      Map<String, Object?>? metadata,
      Uint8List? bytes,
    })
  >
  _inspectWithBytes(Annotation note) async {
    if (note.kind == AnnotationKind.bookmark) {
      return (
        inspection: const NoteAttachmentInspection(
          state: NoteAttachmentState.notRequired,
        ),
        metadata: null,
        bytes: null,
      );
    }
    Map<String, Object?>? metadata;
    var provenance = const <String, Object?>{};
    var byteLength = 0;
    try {
      if (await FileSystemEntity.type(_path(note), followLinks: false) ==
          FileSystemEntityType.link) {
        throw FormatException(tr('附件目录不能是符号链接'));
      }
      metadata = await _metadata(note);
      if (metadata == null) {
        return (
          inspection: NoteAttachmentInspection(
            state: NoteAttachmentState.missing,
            message: tr('尚无持久化图片或附件元数据缺失'),
          ),
          metadata: null,
          bytes: null,
        );
      }
      if (metadata['source'] is Map) {
        provenance = Map<String, Object?>.from(metadata['source'] as Map);
      }
      if (!_matchesAnchor(note, metadata)) {
        return (
          inspection: NoteAttachmentInspection(
            state: NoteAttachmentState.anchorMismatch,
            provenance: provenance,
            hasMetadata: true,
            message: tr('附件与笔记的原始出处不匹配'),
          ),
          metadata: metadata,
          bytes: null,
        );
      }
      if (metadata['anchor'] != _anchor(note)) {
        provenance = {...provenance, 'pageId': note.pageId.value};
      }
      final file = File(_imagePath(note, metadata));
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        return (
          inspection: NoteAttachmentInspection(
            state: NoteAttachmentState.missing,
            provenance: provenance,
            hasMetadata: true,
            message: tr('笔记图片文件缺失'),
          ),
          metadata: metadata,
          bytes: null,
        );
      }
      if (type != FileSystemEntityType.file) {
        throw FormatException(tr('笔记图片必须是普通文件'));
      }
      final bytes = await file.readAsBytes();
      byteLength = bytes.length;
      if (await _sha256Hex(bytes) != metadata['sha256']) {
        throw FormatException(tr('笔记图片校验失败'));
      }
      AnnotationImageQuality.values.byName(metadata['quality'] as String);
      if (metadata['warning'] != null && metadata['warning'] is! String) {
        throw FormatException(tr('笔记图片元数据格式错误'));
      }
      return (
        inspection: NoteAttachmentInspection(
          state: NoteAttachmentState.healthy,
          byteLength: byteLength,
          provenance: provenance,
          hasMetadata: true,
        ),
        metadata: metadata,
        bytes: bytes,
      );
    } catch (error) {
      return (
        inspection: NoteAttachmentInspection(
          state: NoteAttachmentState.corrupt,
          byteLength: byteLength,
          provenance: provenance,
          hasMetadata: metadata != null,
          message: error is FormatException ? error.message : tr('无法读取笔记图片'),
        ),
        metadata: metadata,
        bytes: null,
      );
    }
  }

  Future<NoteAttachmentInspection> inspect(Annotation note) async =>
      (await _inspectWithBytes(note)).inspection;

  Future<ResolvedAnnotationImage?> read(Annotation note) async {
    final result = await _inspectWithBytes(note);
    final status = result.inspection;
    switch (status.state) {
      case NoteAttachmentState.missing:
      case NoteAttachmentState.anchorMismatch:
      case NoteAttachmentState.notRequired:
        return null;
      case NoteAttachmentState.corrupt:
        throw FormatException(status.message ?? tr('笔记图片校验失败'));
      case NoteAttachmentState.healthy:
        final metadata = result.metadata;
        final bytes = result.bytes;
        if (metadata == null || bytes == null) return null;
        return ResolvedAnnotationImage(
          bytes: bytes,
          alreadyCropped: true,
          quality: AnnotationImageQuality.values.byName(
            metadata['quality'] as String,
          ),
          warning: metadata['warning'] as String?,
          provenance: status.provenance,
        );
    }
  }

  Map<String, Object?> _source(
    Annotation note,
    ResolvedAnnotationImage image,
  ) => {
    ...?image.provenance,
    'documentId': note.documentId.value,
    'pageId': note.pageId.value,
    'publicationId': note.publicationId?.value,
    'pageIndex': image.provenance?['pageIndex'] ?? note.pageIndex,
    'region': note.toJson()['region'],
    if (note.point case final point?) 'point': point.toJson(),
  };

  Map<String, Object?> _record(
    Annotation note,
    ResolvedAnnotationImage image,
    String digest, {
    String? imageFile,
  }) => {
    'version': 1,
    'annotationId': note.id.value,
    'anchor': _anchor(note),
    'sha256': digest,
    'imageFile': ?imageFile,
    'quality': image.quality.name,
    'warning': image.warning,
    'source': _source(note, image),
  };

  Future<ResolvedAnnotationImage> save(
    Annotation note,
    ResolvedAnnotationImage image,
  ) => _locked(note, () => _save(note, image));

  Future<ResolvedAnnotationImage> _save(
    Annotation note,
    ResolvedAnnotationImage image,
  ) async {
    if (note.kind == AnnotationKind.bookmark) {
      throw ArgumentError(tr('页面书签无需图片附件'));
    }
    final existing = await read(note);
    if (existing != null) return existing;
    // Existing metadata carries the original version. Only an explicit repair
    // may replace a missing image; ordinary preview loading cannot do that.
    if (await FileSystemEntity.type(_path(note), followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError(tr('附件已存在或缺失，请检查后显式修复'));
    }
    final bytes = await cropAnnotationImage(note, image);
    return _publishNew(note, image, bytes);
  }

  Future<ResolvedAnnotationImage> _publishNew(
    Annotation note,
    ResolvedAnnotationImage image,
    Uint8List bytes,
  ) async {
    final parent = await Directory(directory).create(recursive: true);
    final staging = await parent.createTemp('.pending-');
    try {
      await File(
        p.join(staging.path, 'image.png'),
      ).writeAsBytes(bytes, flush: true);
      await File(p.join(staging.path, 'source.json')).writeAsString(
        jsonEncode(_record(note, image, sha256.convert(bytes).toString())),
        flush: true,
      );
      final target = Directory(_path(note));
      if (await target.exists()) {
        final concurrent = await read(note);
        if (concurrent == null) throw StateError(tr('笔记选区已改变'));
        return concurrent;
      }
      await staging.rename(target.path);
      return (await read(note))!;
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  /// Replace a damaged image after the caller verified the captured source.
  /// The immutable image blob is published first; renaming source.json is the
  /// commit point. Failure before that leaves the old attachment authoritative.
  Future<ResolvedAnnotationImage> repair(
    Annotation note,
    ResolvedAnnotationImage image, {
    required String expectedFingerprint,
  }) => _locked(
    note,
    () => _repair(note, image, expectedFingerprint: expectedFingerprint),
  );

  Future<ResolvedAnnotationImage> _repair(
    Annotation note,
    ResolvedAnnotationImage image, {
    required String expectedFingerprint,
  }) async {
    final status = await inspect(note);
    if (status.conflictsWithSource(note)) {
      throw StateError(tr('笔记与附件记录的原始版本不一致，未替换附件'));
    }
    final captured = status.fingerprint ?? note.source?.fingerprint;
    if ((status.state != NoteAttachmentState.missing &&
            status.state != NoteAttachmentState.corrupt) ||
        expectedFingerprint.isEmpty ||
        captured != expectedFingerprint ||
        image.provenance?['fingerprint'] != expectedFingerprint ||
        image.provenance?['pageId'] != note.pageId.value) {
      throw StateError(tr('无法验证原始文件版本与页面，未替换附件'));
    }
    Map<String, dynamic>? originalMetadata;
    try {
      originalMetadata = await _metadata(note);
    } on FormatException {
      // A captured source snapshot can also validate recovery of lost metadata.
    }
    if ((originalMetadata != null &&
            originalMetadata['anchor'] != _anchor(note)) ||
        (originalMetadata == null &&
            note.source?.fingerprint != expectedFingerprint)) {
      throw StateError(tr('笔记出处已改变或无法验证，未替换附件'));
    }
    final targetType = await FileSystemEntity.type(
      _path(note),
      followLinks: false,
    );
    if (targetType != FileSystemEntityType.notFound &&
        targetType != FileSystemEntityType.directory) {
      throw StateError(tr('附件路径无效，未替换附件'));
    }
    final bytes = await cropAnnotationImage(note, image);
    final digest = sha256.convert(bytes).toString();
    final imageFile = 'image-$digest.png';
    final target = await Directory(_path(note)).create(recursive: true);
    final staging = await target.createTemp('.repair-');
    try {
      final stagedImage = File(p.join(staging.path, imageFile));
      await stagedImage.writeAsBytes(bytes, flush: true);
      final stagedMetadata = File(p.join(staging.path, 'source.json'));
      await stagedMetadata.writeAsString(
        jsonEncode(_record(note, image, digest, imageFile: imageFile)),
        flush: true,
      );
      // Do not follow an externally introduced image symlink.
      final newImagePath = p.join(target.path, imageFile);
      if (await FileSystemEntity.type(newImagePath, followLinks: false) ==
          FileSystemEntityType.link) {
        throw StateError(tr('附件图片路径被符号链接占用'));
      }
      await stagedImage.rename(newImagePath);
      await stagedMetadata.rename(p.join(target.path, 'source.json'));
      String? previousImage;
      try {
        previousImage = originalMetadata == null
            ? p.join(target.path, 'image.png')
            : _imagePath(note, originalMetadata);
      } on FormatException {
        // Invalid old paths are retained, never followed during cleanup.
      }
      if (previousImage != null &&
          previousImage != newImagePath &&
          await File(previousImage).exists()) {
        try {
          await File(previousImage).delete();
        } on FileSystemException {
          // The committed metadata already points to the verified new blob.
          // A stale old blob can be retained without losing the repaired image.
        }
      }
      return (await read(note))!;
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<NoteAttachmentStatistics> statistics(
    Iterable<Annotation> annotations,
  ) async {
    final notes = annotations.toList();
    final names = notes.map(_name).toSet();
    var missing = 0, corrupt = 0, mismatched = 0;
    for (final note in notes) {
      switch ((await inspect(note)).state) {
        case NoteAttachmentState.missing:
          missing++;
        case NoteAttachmentState.corrupt:
          corrupt++;
        case NoteAttachmentState.anchorMismatch:
          mismatched++;
        case NoteAttachmentState.healthy:
        case NoteAttachmentState.notRequired:
          break;
      }
    }
    var images = 0, bytes = 0, orphans = 0, orphanBytes = 0;
    for (final child in await _managedDirectories()) {
      var childBytes = 0, childImages = 0;
      await for (final file in child.list(followLinks: false)) {
        if (file is File && _imageName.hasMatch(p.basename(file.path))) {
          childBytes += await file.length();
          childImages++;
        }
      }
      images += childImages;
      bytes += childBytes;
      if (!names.contains(p.basename(child.path))) {
        orphans++;
        orphanBytes += childBytes;
      }
    }
    return NoteAttachmentStatistics(
      noteCount: notes.length,
      imageCount: images,
      totalBytes: bytes,
      orphanCount: orphans,
      orphanBytes: orphanBytes,
      missingCount: missing,
      corruptCount: corrupt,
      anchorMismatchCount: mismatched,
    );
  }

  Future<List<Directory>> _managedDirectories() async {
    final parent = Directory(directory);
    if (!await parent.exists() ||
        await FileSystemEntity.type(directory, followLinks: false) !=
            FileSystemEntityType.directory) {
      return const [];
    }
    return parent
        .list(followLinks: false)
        .where(
          (child) =>
              child is Directory &&
              _managedName.hasMatch(p.basename(child.path)),
        )
        .cast<Directory>()
        .toList();
  }

  /// Explicit maintenance only. The caller must include active AND trashed
  /// annotations, re-read synchronously before each removal. Young attachments
  /// are protected because saving an image precedes committing the note record.
  Future<int> collectOrphans({
    required Iterable<Annotation> Function() currentNotes,
    Duration gracePeriod = const Duration(days: 1),
    DateTime? now,
  }) async {
    if (gracePeriod.isNegative) throw ArgumentError.value(gracePeriod);
    final cutoff = (now ?? DateTime.now()).subtract(gracePeriod);
    var removed = 0;
    for (final child in await _managedDirectories()) {
      if (await _lockedPath(
        child.path,
        () => _collectOrphan(child, currentNotes, cutoff),
      )) {
        removed++;
      }
    }
    return removed;
  }

  Future<bool> _collectOrphan(
    Directory child,
    Iterable<Annotation> Function() currentNotes,
    DateTime cutoff,
  ) async {
    final name = p.basename(child.path);
    if (currentNotes().any((note) => _name(note) == name)) return false;
    final stat = await child.stat();
    if (!stat.modified.isBefore(cutoff)) return false;
    final metadata = File(p.join(child.path, 'source.json'));
    if (await FileSystemEntity.type(metadata.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    try {
      final json = jsonDecode(await metadata.readAsString());
      if (json is! Map ||
          json['annotationId'] is! String ||
          sha256
                  .convert(utf8.encode(json['annotationId'] as String))
                  .toString() !=
              name) {
        return false;
      }
    } catch (_) {
      return false;
    }
    final entries = await child.list(followLinks: false).toList();
    // An unknown entry may belong to another producer or an active repair.
    if (entries.any(
      (entry) =>
          entry is! File ||
          (p.basename(entry.path) != 'source.json' &&
              !_imageName.hasMatch(p.basename(entry.path))),
    )) {
      return false;
    }
    if (currentNotes().any((note) => _name(note) == name)) return false;
    if (await FileSystemEntity.type(child.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return false;
    }
    await child.delete(recursive: true);
    return true;
  }
}

void _validatePng(Uint8List bytes) {
  final decoder = image.PngDecoder();
  final info = decoder.startDecode(bytes);
  if (info == null ||
      info.width < 1 ||
      info.height < 1 ||
      info.width * info.height > 40000000 ||
      info.numFrames != 1 ||
      decoder.decodeFrame(0) == null) {
    throw FormatException(tr('备份附件不是有效的静态 PNG 图片'));
  }
}
