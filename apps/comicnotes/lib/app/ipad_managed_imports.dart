import 'dart:io';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

const _sandboxMarker = '/Containers/Data/Application/';
final _containerId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);
final _importFormats = RegExp(r'^(cbz|epub|mobi|pdf)$');
final _importSuffix = RegExp(r'^[a-zA-Z0-9]{6}$');

/// Installing an iOS update can move its data container while keeping its
/// contents. Rewrite registrations for the app's own imported copies only.
void relocateIPadManagedImports(
  Database database,
  SqliteLibraryCatalog catalog,
  String documentsDirectory,
) {
  final current = p.normalize(documentsDirectory);
  final root = _sandboxRoot(current);
  if (root == null || !_plainDirectories(root)) return;
  final relocations = <({String id, String before, String after})>[];
  final claims = <String, int>{};
  for (final row in database.select('''
    SELECT r.id, r.location, d.format
    FROM document_replicas r JOIN documents d ON d.id = r.document_id
    WHERE r.source_id = 'local' AND r.kind = 'managedLocal'
      AND r.id NOT LIKE 'offline-%'
  ''')) {
    final before = row['location'] as String;
    final format = row['format'] as String;
    final directory = p.dirname(before);
    final owner = p.basename(directory);
    final filename = p.basename(before);
    // LocalDocumentFactory and CbzDocument create their own mkdtemp directory
    // for each import, then write original.<format> inside it.
    if (!_importFormats.hasMatch(format) ||
        !owner.startsWith('$format-') ||
        !_importSuffix.hasMatch(owner.substring(format.length + 1)) ||
        filename != 'original.$format' ||
        p.normalize(before) != before) {
      continue;
    }
    final previous = _sandboxRoot(p.dirname(directory));
    if (previous == null ||
        previous.prefix != root.prefix ||
        previous.suffix != root.suffix ||
        previous.id.toLowerCase() == root.id.toLowerCase()) {
      continue;
    }
    final targetDirectory = p.join(current, owner);
    final after = p.join(targetDirectory, filename);
    if (!_isDirectory(targetDirectory) ||
        FileSystemEntity.typeSync(after, followLinks: false) !=
            FileSystemEntityType.file) {
      continue;
    }
    claims.update(after, (count) => count + 1, ifAbsent: () => 1);
    relocations.add((id: row['id'] as String, before: before, after: after));
  }
  if (relocations.isEmpty) return;
  catalog.commitOrganizationChanges(() {
    for (final move in relocations) {
      if (claims[move.after] != 1) continue;
      database.execute(
        '''
        UPDATE document_replicas SET location = ?
        WHERE id = ? AND location = ? AND NOT EXISTS (
          SELECT 1 FROM document_replicas WHERE source_id = 'local' AND location = ?
        )
        ''',
        [move.after, move.id, move.before, move.after],
      );
    }
  }, notify: false);
}

typedef _SandboxRoot = ({
  String prefix,
  String id,
  String suffix,
  String directory,
});

_SandboxRoot? _sandboxRoot(String directory) {
  final marker = directory.indexOf(_sandboxMarker);
  if (marker < 0 ||
      !p.isAbsolute(directory) ||
      p.basename(directory) != 'documents') {
    return null;
  }
  final idStart = marker + _sandboxMarker.length;
  final idEnd = directory.indexOf('/', idStart);
  if (idEnd < 0) return null;
  final id = directory.substring(idStart, idEnd);
  if (!_containerId.hasMatch(id)) return null;
  var prefix = directory.substring(0, idStart);
  // iOS exposes its system container path with both /var and /private/var.
  if (prefix.startsWith('/private/var/')) {
    prefix = prefix.substring('/private'.length);
  }
  return (
    prefix: prefix,
    id: id,
    suffix: directory.substring(idEnd + 1),
    directory: directory.substring(0, idEnd),
  );
}

bool _plainDirectories(_SandboxRoot root) {
  var directory = root.directory;
  if (!_isDirectory(directory)) return false;
  for (final part in p.split(root.suffix)) {
    directory = p.join(directory, part);
    if (!_isDirectory(directory)) return false;
  }
  return true;
}

bool _isDirectory(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) ==
    FileSystemEntityType.directory;
