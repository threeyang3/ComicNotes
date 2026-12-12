import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const portableNotesFolderName = '漫笺笔记'; // l10n-ignore

String portableNoteKey(AnnotationId id) =>
    sha256.convert(utf8.encode(id.value)).toString();

String portableNoteFilename(String key) => 'note-$key.md';

final _devices = {
  'CON',
  'NUL',
  'AUX',
  'PRN',
  for (final prefix in ['COM', 'LPT'])
    for (final digit in '123456789¹²³'.split('')) '$prefix$digit',
};

bool isReservedNoteName(String name) =>
    _devices.contains(name.split('.').first.trimRight().toUpperCase());

/// A visible, portable filename stem. Reserve room for the snapshot ID,
/// file extension and encoded Unicode characters on the destination volume.
String noteFilenameStem(String title) {
  final plain = String.fromCharCodes(title.trim().runes.take(80))
      .replaceAll(RegExp(r'[\x00-\x1f\x7f"*/:<>?\\|]'), '_')
      .replaceFirst(RegExp(r'^[. ]+'), '');
  final visible = isReservedNoteName(plain) ? '_$plain' : plain;
  final bytes = utf8.encode(String.fromCharCodes(visible.runes.take(80)));
  var end = bytes.length;
  if (end > 140) {
    end = 140;
    // A byte inside a multibyte UTF-8 sequence starts with 10xxxxxx.
    while (bytes[end] & 0xc0 == 0x80) {
      end--;
    }
  }
  final stem = utf8.decoder
      .convert(bytes, 0, end)
      .replaceFirst(RegExp(r'[.\s]+$'), '');
  return stem.isEmpty ? tr('漫画笔记') : stem;
}

/// All staging files live on the same volume as the published snapshot.
/// Recheck the destination after writing in case a name was taken while
/// waiting for source pages or a remote document provider.
Future<T> publishNoteExportDirectory<T>({
  required String destination,
  required String directoryName,
  required String stagingPrefix,
  required Future<T> Function(Directory staging, String outputPath) write,
}) async {
  final parent = Directory(destination).absolute;
  final target = p.join(parent.path, directoryName);
  if (!p.equals(p.dirname(target), parent.path) ||
      directoryName == '.' ||
      directoryName == '..') {
    throw ArgumentError.value(directoryName, 'directoryName');
  }

  Future<void> ensureAvailable() async {
    final kind = await FileSystemEntity.type(target, followLinks: false);
    if (kind != FileSystemEntityType.notFound) {
      throw FileSystemException('Snapshot name is already in use', target);
    }
  }

  await ensureAvailable();
  final workspace = await parent.createTemp(stagingPrefix);
  var published = false;
  try {
    final receipt = await write(workspace, target);
    await ensureAvailable();
    await workspace.rename(target);
    published = true;
    return receipt;
  } finally {
    if (!published && await workspace.exists()) {
      await workspace.delete(recursive: true);
    }
  }
}
