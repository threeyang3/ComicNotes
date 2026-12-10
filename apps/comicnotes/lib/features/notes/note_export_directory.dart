import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const portableNotesFolderName = '漫笺笔记'; // l10n-ignore

String portableNoteKey(AnnotationId id) =>
    sha256.convert(utf8.encode(id.value)).toString();

String portableNoteFilename(String key) => 'note-$key.md';

/// Writes a complete snapshot beside its final path so one rename publishes it.
Future<T> publishNoteExportDirectory<T>({
  required String destination,
  required String directoryName,
  required String stagingPrefix,
  required Future<T> Function(Directory staging, String outputPath) write,
}) async {
  final root = Directory(destination).absolute;
  if (!await root.exists()) {
    throw FileSystemException('Export destination does not exist', destination);
  }
  final outputPath = p.join(root.path, directoryName);
  if (await FileSystemEntity.type(outputPath, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw FileSystemException(
      'Export destination is already occupied',
      outputPath,
    );
  }

  final staging = await root.createTemp(stagingPrefix);
  try {
    final result = await write(staging, outputPath);
    await staging.rename(outputPath);
    return result;
  } catch (_) {
    if (await staging.exists()) await staging.delete(recursive: true);
    rethrow;
  }
}
