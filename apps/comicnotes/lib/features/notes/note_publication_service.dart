import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

import 'note_export_service.dart';
import 'note_publication_store.dart';

enum NotePublicationStatus {
  newItem,
  unchanged,
  localModified,
  externalModified,
  bothModified,
  missing,
  existingUnverified,
}

class NotePublicationItem {
  const NotePublicationItem(this.note, this.status);
  final Annotation note;
  final NotePublicationStatus status;
}

class NotePublicationException implements Exception {
  const NotePublicationException(this.code, {this.note});
  final String code;
  final Annotation? note;
}

class NotePublicationPreview {
  NotePublicationPreview._(
    this._target,
    this._original,
    this._hasTargetMarker,
    this._legacyPreviousPath,
    this._recoveredRecords,
    this._sourceTitles,
    List<NotePublicationItem> items,
  ) : items = List.unmodifiable(items);

  final NotePublicationTarget _target;
  final Uint8List? _original;
  final bool _hasTargetMarker;
  final String? _legacyPreviousPath;
  final List<NotePublicationRecord> _recoveredRecords;
  final Map<String, String> _sourceTitles;
  final List<NotePublicationItem> items;

  String get path => _target.path;
  bool get create => _original == null;
  bool get needsLegacyConfirmation => _legacyPreviousPath != null;
  int get newCount => items
      .where((item) => item.status == NotePublicationStatus.newItem)
      .length;
}

class NotePublicationResult {
  const NotePublicationResult({
    required this.added,
    required this.recordPending,
    this.recoveryPath,
  });
  final int added;
  final bool recordPending;
  final String? recoveryPath;
}

/// Appends new annotations to one selected document. Receipts in the Markdown
/// let a retry recover if the external commit succeeded before local bookkeeping.
class NotePublicationService {
  NotePublicationService({required this.store, required this.resolveImage});

  final NotePublicationStore store;
  final ResolveAnnotationImage resolveImage;

  static final _safeId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static final _targetMarker = RegExp(
    r'<!--\s*manjian:work-note:v1:([A-Za-z0-9_-]{1,128}):([0-9a-f]{64})\s*-->',
  );
  static final _noteMarker = RegExp(
    r'<!--\s*comicnote:annotation:([A-Za-z0-9_-]{1,128}):(start|end)\s*-->',
  );
  static final _receipt = RegExp(
    r'^\r?\n<!-- manjian:published:v1:([0-9a-f]{64}):([0-9a-f]{64}) -->\r?\n',
  );
  static final _busyPaths = <String>{};
  static final _busyScopes = <String>{};

  Future<NotePublicationPreview> preview({
    required String scopeKey,
    required String path,
    required bool create,
    required List<Annotation> annotations,
    String? directory,
    Map<String, String> sourceTitles = const {},
  }) async {
    final ids = <String>{};
    if (scopeKey.isEmpty ||
        annotations.isEmpty ||
        annotations.any(
          (note) =>
              note.deletedAt != null ||
              !_safeId.hasMatch(note.id.value) ||
              !ids.add(note.id.value),
        )) {
      throw const NotePublicationException('invalidSelection');
    }
    final selectedPath = await _selectedMarkdown(path, directory);
    final known = store.targetForScope(scopeKey);
    final byPath = store.targetForPath(selectedPath);
    if (byPath != null && byPath.scopeKey != scopeKey) {
      throw const NotePublicationException('targetMismatch');
    }
    final type = await FileSystemEntity.type(selectedPath, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.notFound) {
      throw const NotePublicationException('invalidTarget');
    }
    if (create && type != FileSystemEntityType.notFound) {
      throw const NotePublicationException('targetExists');
    }
    if (type == FileSystemEntityType.notFound && (!create || known != null)) {
      throw const NotePublicationException('targetMissing');
    }

    final original = create ? null : await File(selectedPath).readAsBytes();
    final String markdown;
    try {
      markdown = original == null ? '' : utf8.decode(original);
    } on FormatException {
      throw const NotePublicationException('invalidTarget');
    }
    final markers = _targetMarker.allMatches(markdown).toList();
    if (markers.length > 1 ||
        (markers.isEmpty && markdown.contains('<!-- manjian:work-note:'))) {
      throw const NotePublicationException('invalidTarget');
    }
    final marker = markers.firstOrNull;
    final targetId = marker?[1] ?? known?.id ?? generateUuidV4();
    if ((marker != null && marker[2] != _hashString(scopeKey)) ||
        (known != null && known.id != targetId) ||
        (byPath != null && byPath.id != targetId)) {
      throw const NotePublicationException('targetMismatch');
    }
    final byId = store.targetById(targetId);
    if (byId != null && byId.scopeKey != scopeKey) {
      throw const NotePublicationException('targetMismatch');
    }
    final target = NotePublicationTarget(
      scopeKey: scopeKey,
      id: targetId,
      path: selectedPath,
    );

    final prior = store.recordsForTarget(targetId);
    final external = _scanNotes(markdown);
    final legacyPreviousPath =
        marker == null && known != null && known.path != selectedPath
        ? known.path
        : null;
    if (legacyPreviousPath != null &&
        (prior.isEmpty ||
            prior.values.any(
              (record) =>
                  record.contentHash != null ||
                  record.blockHash != null ||
                  external[record.annotationId]?.isLegacyBlock != true,
            ) ||
            !await _canRelocateLegacyTarget(
              legacyPreviousPath,
              selectedPath,
            ))) {
      throw const NotePublicationException('targetMismatch');
    }
    final recovered = <NotePublicationRecord>[];
    final items = <NotePublicationItem>[];
    for (final note in annotations) {
      final id = note.id.value;
      final stored = prior[id];
      final block = external[id];
      final localHash = stored?.contentHash ?? block?.contentHash;
      final blockHash = stored?.blockHash ?? block?.originalBlockHash;
      final NotePublicationStatus status;
      if (block == null) {
        status = stored == null
            ? NotePublicationStatus.newItem
            : NotePublicationStatus.missing;
      } else {
        if (stored == null || stored.contentHash == null) {
          recovered.add(
            NotePublicationRecord(
              annotationId: id,
              contentHash: localHash,
              blockHash: blockHash,
            ),
          );
        }
        final localChanged = localHash != null && localHash != _localHash(note);
        final externalChanged =
            blockHash != null && blockHash != block.actualBlockHash;
        status = switch ((localChanged, externalChanged)) {
          (true, true) => NotePublicationStatus.bothModified,
          (true, false) => NotePublicationStatus.localModified,
          (false, true) => NotePublicationStatus.externalModified,
          (false, false) =>
            localHash == null || blockHash == null
                ? NotePublicationStatus.existingUnverified
                : NotePublicationStatus.unchanged,
        };
      }
      items.add(NotePublicationItem(note, status));
    }
    return NotePublicationPreview._(
      target,
      original,
      marker != null,
      legacyPreviousPath,
      recovered,
      Map.unmodifiable(sourceTitles),
      items,
    );
  }

  Future<NotePublicationResult> publish(
    NotePublicationPreview preview, {
    bool confirmLegacyTarget = false,
    bool Function()? isCancelled,
  }) async {
    if (preview.needsLegacyConfirmation && !confirmLegacyTarget) {
      throw const NotePublicationException('legacyTargetUnconfirmed');
    }
    final path = preview.path;
    final scope = preview._target.scopeKey;
    if (_busyPaths.contains(path) || _busyScopes.contains(scope)) {
      throw const NotePublicationException('busy');
    }
    _busyPaths.add(path);
    _busyScopes.add(scope);
    try {
      return await _publish(preview, isCancelled);
    } finally {
      _busyPaths.remove(path);
      _busyScopes.remove(scope);
    }
  }

  Future<NotePublicationResult> _publish(
    NotePublicationPreview preview,
    bool Function()? isCancelled,
  ) async {
    void check() {
      if (isCancelled?.call() ?? false) {
        throw const NotePublicationException('cancelled');
      }
    }

    check();
    await _assertFresh(preview);
    check();
    final added = preview.items
        .where((item) => item.status == NotePublicationStatus.newItem)
        .map((item) => item.note)
        .toList();
    final records = [...preview._recoveredRecords];
    if (added.isEmpty) {
      // A first-time legacy export only gains a binding when we append to it.
      return NotePublicationResult(
        added: 0,
        recordPending:
            (preview._hasTargetMarker || preview.needsLegacyConfirmation) &&
            !await _saveRecords(preview._target, records),
      );
    }
    if (!preview.create) _assertWritable(preview.path);

    final directory = Directory(p.dirname(preview.path));
    final staging = await directory.createTemp('.manjian-publish-');
    final installed = <_PreparedAsset>[];
    final newDirectories = <Directory>[];
    var committed = false;
    String? recoveryPath;
    try {
      final original = preview._original;
      final newline = _lineEnding(original);
      final append = StringBuffer();
      if (original == null) {
        append.write(
          '# ${escapeAnnotationMarkdownInline(p.basenameWithoutExtension(preview.path))}$newline$newline',
        );
      } else if (original.isNotEmpty) {
        append.write('$newline$newline');
      }
      if (!preview._hasTargetMarker) {
        append.write(
          '<!-- manjian:work-note:v1:${preview._target.id}:'
          '${_hashString(preview._target.scopeKey)} -->$newline$newline',
        );
      }
      final assets = <_PreparedAsset>[];
      for (final note in added) {
        check();
        String? assetPath, warning;
        var pageIndex = note.pageIndex;
        if (note.kind != AnnotationKind.bookmark) {
          final ResolvedAnnotationImage resolved;
          final Uint8List bytes;
          try {
            resolved = await resolveImage(note);
            check();
            if (resolved.bytes.length > 256 * 1024 * 1024) {
              throw const FormatException('Image is too large');
            }
            bytes = resolved.alreadyCropped
                ? resolved.bytes
                : await cropAnnotationImage(note, resolved);
            if (resolved.alreadyCropped) {
              final info = image.PngDecoder().startDecode(bytes);
              if (info == null ||
                  info.width < 1 ||
                  info.height < 1 ||
                  info.width * info.height > 40000000) {
                throw const FormatException('Invalid saved PNG');
              }
            }
          } catch (_) {
            check();
            throw NotePublicationException('imageUnavailable', note: note);
          }
          check();
          pageIndex = resolved.provenance?['pageIndex'] as int? ?? pageIndex;
          warning = resolved.warning;
          final digest = sha256.convert(bytes).toString();
          final name = '${note.id.value}-$digest.png';
          assetPath = 'assets/manjian/$name';
          final staged = File(p.join(staging.path, name));
          await staged.writeAsBytes(bytes, flush: true);
          assets.add(
            _PreparedAsset(
              staged,
              File(p.join(directory.path, 'assets', 'manjian', name)),
              digest,
              note,
            ),
          );
        }
        final body = annotationMarkdownBody(
          note,
          pageIndex: pageIndex,
          assetPath: assetPath,
          sourceTitle: preview._sourceTitles[note.documentId.value],
          warning: warning,
          includeReviewStatus: false,
        ).replaceAll('\r\n', '\n').replaceAll('\n', newline);
        final localHash = _localHash(note);
        final blockHash = _hashString(body);
        append.write(
          '${annotationMarkdownMarker(note.id, start: true)}$newline'
          '<!-- manjian:published:v1:$localHash:$blockHash -->$newline'
          '$body${annotationMarkdownMarker(note.id, start: false)}$newline$newline',
        );
        records.add(
          NotePublicationRecord(
            annotationId: note.id.value,
            contentHash: localHash,
            blockHash: blockHash,
          ),
        );
      }

      final stagedMarkdown = File(p.join(staging.path, 'work-note.md.tmp'));
      final writer = await stagedMarkdown.open(mode: FileMode.write);
      try {
        if (original != null) await writer.writeFrom(original);
        await writer.writeString(append.toString());
        await writer.flush();
      } finally {
        await writer.close();
      }
      check();
      await _assertFresh(preview);
      check();
      if (assets.isNotEmpty) {
        final assetParent = Directory(p.join(directory.path, 'assets'));
        for (final dir in [
          assetParent,
          Directory(p.join(assetParent.path, 'manjian')),
        ]) {
          await _ensureAssetDirectory(dir, newDirectories);
        }
        for (final asset in assets) {
          check();
          await _installAsset(asset, installed);
        }
      }
      if (original != null) {
        recoveryPath = await store.saveRecovery(preview._target.id, original);
      }
      check();
      await _assertFresh(preview);
      check();
      if (!preview.create) {
        final mode = _assertWritable(preview.path);
        _preserveMode(stagedMarkdown.path, mode);
      }
      // Same-volume replacement publishes the whole document in one operation.
      // The last read and rename are adjacent but cannot lock other editors.
      stagedMarkdown.renameSync(preview.path);
      committed = true;
      return NotePublicationResult(
        added: added.length,
        recordPending: !await _saveRecords(preview._target, records),
        recoveryPath: recoveryPath,
      );
    } finally {
      if (!committed) {
        for (final asset in installed.reversed) {
          try {
            if (await _isFile(asset.output.path) &&
                (!asset.finished ||
                    await _hashFile(asset.output) == asset.digest)) {
              await asset.output.delete();
            }
          } on FileSystemException {
            // Keep the original commit error; a published name is immutable.
          }
        }
        for (final directory in newDirectories.reversed) {
          try {
            await directory.delete();
          } on FileSystemException {
            // Never recursively remove files added by another editor.
          }
        }
      }
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // Cleanup cannot turn an already published Markdown into failure.
      }
    }
  }

  Future<bool> _saveRecords(
    NotePublicationTarget target,
    List<NotePublicationRecord> records,
  ) async {
    try {
      await store.save(target: target, records: records);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _assertFresh(NotePublicationPreview preview) async {
    final parent = p.dirname(preview.path);
    if (await Directory(parent).resolveSymbolicLinks() != parent) {
      throw const NotePublicationException('targetChanged');
    }
    final scope = store.targetForScope(preview._target.scopeKey);
    final byPath = store.targetForPath(preview.path);
    if ((scope != null && scope.id != preview._target.id) ||
        (scope != null && preview.create) ||
        (scope != null &&
            !preview._hasTargetMarker &&
            scope.path != (preview._legacyPreviousPath ?? preview.path)) ||
        (byPath != null && byPath.id != preview._target.id)) {
      throw const NotePublicationException('targetMismatch');
    }
    if (preview._legacyPreviousPath case final previousPath?) {
      if (scope == null ||
          !await _canRelocateLegacyTarget(previousPath, preview.path)) {
        throw const NotePublicationException('targetChanged');
      }
    }
    final type = await FileSystemEntity.type(preview.path, followLinks: false);
    final original = preview._original;
    if (original == null) {
      if (type != FileSystemEntityType.notFound) {
        throw const NotePublicationException('targetChanged');
      }
      return;
    }
    if (type != FileSystemEntityType.file ||
        !_equalBytes(await File(preview.path).readAsBytes(), original)) {
      throw const NotePublicationException('targetChanged');
    }
  }

  static Future<bool> _canRelocateLegacyTarget(
    String previousPath,
    String selectedPath,
  ) async {
    final previousType = await FileSystemEntity.type(
      previousPath,
      followLinks: false,
    );
    try {
      // Both spellings can resolve after a case-only rename.
      if (previousType == FileSystemEntityType.file &&
          previousPath.toLowerCase() == selectedPath.toLowerCase()) {
        return await FileSystemEntity.identical(previousPath, selectedPath);
      }
      if (previousType != FileSystemEntityType.notFound) return false;
      // type() can report notFound for permission errors as well.
      await File(previousPath).resolveSymbolicLinks();
      return false;
    } on PathNotFoundException {
      return previousType == FileSystemEntityType.notFound;
    } on FileSystemException {
      return false;
    }
  }

  static Future<String> _selectedMarkdown(
    String path,
    String? directory,
  ) async {
    final normalized = p.normalize(p.absolute(path));
    if (p.extension(normalized).toLowerCase() != '.md') {
      throw const NotePublicationException('invalidTarget');
    }
    final parent = await Directory(
      p.dirname(normalized),
    ).resolveSymbolicLinks();
    if (directory != null &&
        parent != await Directory(directory).resolveSymbolicLinks()) {
      throw const NotePublicationException('invalidTarget');
    }
    return p.join(parent, p.basename(normalized));
  }

  static int _assertWritable(String path) {
    final stat = FileStat.statSync(path);
    if (stat.type != FileSystemEntityType.file) {
      throw const NotePublicationException('targetChanged');
    }
    // Directory rename permission can exceed file write permission. Probe
    // the existing file without Dart's append-mode creation flag.
    const writeBits = 0x92;
    if (stat.mode & writeBits == 0 ||
        ((Platform.isMacOS || Platform.isLinux) && !_hasWriteAccess(path))) {
      throw const NotePublicationException('targetNotWritable');
    }
    return stat.mode;
  }

  static bool _hasWriteAccess(String path) =>
      _withPosixPath(path, (libc, pointer) {
        final access = libc
            .lookupFunction<
              Int Function(Pointer<Uint8>, Int),
              int Function(Pointer<Uint8>, int)
            >('access');
        return access(pointer, 2) == 0; // W_OK
      });

  static void _preserveMode(String path, int originalMode) {
    if (!Platform.isMacOS && !Platform.isLinux) return;
    final result = _withPosixPath(path, (libc, pointer) {
      // Darwin uses a 16-bit mode_t, while Linux uses a 32-bit mode_t.
      final chmod = Platform.isMacOS
          ? libc.lookupFunction<
              Int Function(Pointer<Uint8>, Uint16),
              int Function(Pointer<Uint8>, int)
            >('chmod')
          : libc.lookupFunction<
              Int Function(Pointer<Uint8>, Uint32),
              int Function(Pointer<Uint8>, int)
            >('chmod');
      return chmod(pointer, originalMode & 0x1ff);
    });
    if (result != 0) {
      throw const NotePublicationException('targetNotWritable');
    }
  }

  static T _withPosixPath<T>(
    String path,
    T Function(DynamicLibrary, Pointer<Uint8>) use,
  ) {
    final libc = DynamicLibrary.process();
    final malloc = libc
        .lookupFunction<
          Pointer<Void> Function(IntPtr),
          Pointer<Void> Function(int)
        >('malloc');
    final free = libc
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    final bytes = utf8.encode(path);
    final pointer = malloc(bytes.length + 1).cast<Uint8>();
    if (pointer == nullptr) {
      throw const NotePublicationException('targetNotWritable');
    }
    try {
      final cPath = pointer.asTypedList(bytes.length + 1)..setAll(0, bytes);
      cPath[bytes.length] = 0;
      return use(libc, pointer);
    } finally {
      free(pointer.cast());
    }
  }

  static Future<void> _ensureAssetDirectory(
    Directory directory,
    List<Directory> created,
  ) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      await directory.create();
      created.add(directory);
    } else if (type != FileSystemEntityType.directory) {
      throw const NotePublicationException('assetConflict');
    }
  }

  static Future<void> _installAsset(
    _PreparedAsset asset,
    List<_PreparedAsset> installed,
  ) async {
    final path = asset.output.path;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      if (type == FileSystemEntityType.file &&
          await _hashFile(asset.output) == asset.digest) {
        return;
      }
      throw NotePublicationException('assetConflict', note: asset.note);
    }
    // Exclusive creation refuses an intervening same-name file.
    await asset.output.create(exclusive: true);
    installed.add(asset);
    final writer = await asset.output.open(mode: FileMode.append);
    try {
      await for (final bytes in asset.staged.openRead()) {
        await writer.writeFrom(bytes);
      }
      await writer.flush();
    } finally {
      await writer.close();
    }
    asset.finished = true;
    if (await _hashFile(asset.output) != asset.digest) {
      throw NotePublicationException('assetConflict', note: asset.note);
    }
  }

  static Future<bool> _isFile(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) ==
      FileSystemEntityType.file;

  static Future<String> _hashFile(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  static String _hashString(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  static String _localHash(Annotation note) => _hashString(
    jsonEncode([
      note.title,
      note.body,
      note.tags,
      note.documentId.value,
      note.pageId.value,
      note.pageIndex,
      note.kind.name,
      note.region?.toJson(),
      note.coordinateSpaceVersion,
      note.source?.fingerprint,
      if (note.point case final point?) point.toJson(),
    ]),
  );

  static bool _equalBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }

  static String _lineEnding(Uint8List? bytes) {
    final index = bytes?.indexOf(10) ?? -1;
    return index > 0 && bytes![index - 1] == 13 ? '\r\n' : '\n';
  }

  static Map<String, _ExternalNote> _scanNotes(String markdown) {
    final open = <String, int>{};
    final found = <String, _ExternalNote>{};
    for (final marker in _noteMarker.allMatches(markdown)) {
      final id = marker[1]!;
      if (marker[2] == 'start') {
        if (open.containsKey(id) || found.containsKey(id)) {
          found[id] = const _ExternalNote();
        }
        open[id] = marker.end;
      } else {
        final start = open.remove(id);
        if (start == null || found.containsKey(id)) {
          found[id] = const _ExternalNote();
          continue;
        }
        final inside = markdown.substring(start, marker.start);
        final receipt = _receipt.firstMatch(inside);
        found[id] = receipt == null
            ? _ExternalNote(
                isLegacyBlock: !inside.contains('<!-- manjian:published:'),
              )
            : _ExternalNote(
                contentHash: receipt[1],
                originalBlockHash: receipt[2],
                actualBlockHash: _hashString(inside.substring(receipt.end)),
              );
      }
    }
    for (final id in open.keys) {
      // A broken pair still occupies this identity.
      found[id] = const _ExternalNote();
    }
    return found;
  }
}

class _ExternalNote {
  const _ExternalNote({
    this.isLegacyBlock = false,
    this.contentHash,
    this.originalBlockHash,
    this.actualBlockHash,
  });
  final bool isLegacyBlock;
  final String? contentHash;
  final String? originalBlockHash;
  final String? actualBlockHash;
}

class _PreparedAsset {
  _PreparedAsset(this.staged, this.output, this.digest, this.note);
  final File staged;
  final File output;
  final String digest;
  final Annotation note;
  bool finished = false;
}
