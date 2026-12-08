import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show mangaTagSidecarSuffix;
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:path/path.dart' as p;

import '../../platform/ipad_original_files.dart';
import 'local_import_mode.dart';

class LocalImportRemovalResult {
  const LocalImportRemovalResult({
    required this.deletedFiles,
    required this.detachedFiles,
  });

  final int deletedFiles, detachedFiles;
}

class LocalImportRemovalException implements Exception {
  const LocalImportRemovalException(
    this.code, {
    this.deletedFiles = 0,
    this.detachedFiles = 0,
  });

  final String code;
  final int deletedFiles, detachedFiles;

  @override
  String toString() => 'LocalImportRemovalException($code)';
}

/// Removes only imported local copies. Document identities, pages, editions,
/// progress, notes and the separate durable note attachments stay untouched.
class LocalImportRemoval {
  LocalImportRemoval({
    required this.replicas,
    required this.usage,
    required this.offline,
    required String documentsDirectory,
    this.originalFiles = const IPadOriginalFiles(),
  }) : documentsDirectory = p.normalize(p.absolute(documentsDirectory));

  final DocumentReplicaStore replicas;
  final ReplicaUsage usage;
  final OfflineStore offline;
  final String documentsDirectory;
  final IPadOriginalFiles originalFiles;

  /// Include missing/unavailable imports so stale registrations can be cleared.
  /// Every recorded download identity is excluded, including old operations.
  List<DocumentReplica> importedReplicas(DocumentId id) {
    final downloaded = offline
        .all()
        .map((operation) => operation.replicaId)
        .toSet();
    return replicas
        .replicasForDocument(id)
        .where(
          (replica) =>
              replica.sourceId == const SourceId('local') &&
              replica.kind != DocumentReplicaKind.remote &&
              !replica.id.value.startsWith('offline-') &&
              !downloaded.contains(replica.id),
        )
        .toList()
      ..sort((a, b) => a.id.value.compareTo(b.id.value));
  }

  /// All imported replicas are processed in identity order. A failed operation
  /// stops the batch and reports partial progress; retry clears a registration
  /// even if its file was deleted before a database failure. Files are removed
  /// before their registration, so a file error leaves that registration intact.
  Future<LocalImportRemovalResult> remove(DocumentId id) async {
    final unlocks = <void Function()>[];
    var deleted = 0, detached = 0;
    try {
      final imports = importedReplicas(id);
      if (imports.isEmpty) {
        throw const LocalImportRemovalException('notImported');
      }
      // Lock every candidate before the first change, including pending opens.
      for (final replica in imports) {
        unlocks.add(usage.deleting(replica.id));
      }
      for (final replica in imports) {
        final owned = isReferencedLocalReplica(replica)
            ? null
            : await _ownedPath(replica.location);
        var removedFile = false;
        if (owned != null) {
          try {
            await File(owned).delete();
            removedFile = true;
            deleted++;
          } on FileSystemException catch (error) {
            if (!_missing(error)) rethrow;
          }
          final sidecar = await _ownedPath('$owned$mangaTagSidecarSuffix');
          if (sidecar != null) {
            try {
              await File(sidecar).delete();
            } on FileSystemException catch (error) {
              if (!_missing(error)) rethrow;
            }
          }
        }
        // No catalog/document deletion: the retained entry still provides note
        // provenance and can use a different replica if one is available.
        replicas.removeReplica(replica.id);
        if (IPadOriginalFiles.isReference(replica.location)) {
          try {
            await originalFiles.forgetReference(replica.location);
          } on Exception {
            // The reference is already detached from the library.
          }
        }
        if (!removedFile) detached++;
      }
      return LocalImportRemovalResult(
        deletedFiles: deleted,
        detachedFiles: detached,
      );
    } on LocalImportRemovalException {
      rethrow;
    } on OfflineException catch (error) {
      throw LocalImportRemovalException(
        error.code,
        deletedFiles: deleted,
        detachedFiles: detached,
      );
    } on FileSystemException {
      throw LocalImportRemovalException(
        'file',
        deletedFiles: deleted,
        detachedFiles: detached,
      );
    } catch (_) {
      throw LocalImportRemovalException(
        'storage',
        deletedFiles: deleted,
        detachedFiles: detached,
      );
    } finally {
      for (final unlock in unlocks.reversed) {
        unlock();
      }
    }
  }

  static bool _missing(FileSystemException error) =>
      error.osError?.errorCode == 2 || error.osError?.errorCode == 20;

  /// Legacy migrations may call an external file managedLocal. The managed
  /// directory boundary and each component, rather than that flag, determine
  /// ownership. Symbolic links and non-files are detached without deleting them.
  Future<String?> _ownedPath(String location) async {
    if (!p.isAbsolute(location)) return null;
    final full = p.normalize(location);
    if (!p.isWithin(documentsDirectory, full)) return null;
    var current = documentsDirectory;
    final rootType = await FileSystemEntity.type(current, followLinks: false);
    if (rootType != FileSystemEntityType.directory &&
        rootType != FileSystemEntityType.notFound) {
      return null;
    }
    final parts = p.split(p.relative(full, from: documentsDirectory));
    for (var index = 0; index < parts.length; index++) {
      current = p.join(current, parts[index]);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        // Let unlink distinguish missing paths from permission errors.
        return full;
      }
      final expected = index == parts.length - 1
          ? FileSystemEntityType.file
          : FileSystemEntityType.directory;
      if (type != expected) return null;
    }
    return full;
  }
}
