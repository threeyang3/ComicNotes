import 'dart:convert';
import 'dart:io';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'note_export_service.dart';

/// Durable crops, separate from evictable reading/cover caches.
/// Source anchors remain authoritative; edits to body/tags do not change them.
class NoteAttachments {
  const NoteAttachments(this.directory);
  final String directory;

  String _anchor(Annotation note) => jsonEncode({
    'documentId': note.documentId.value,
    'pageId': note.pageId.value,
    'region': note.toJson()['region'],
    'coordinateSpaceVersion': note.coordinateSpaceVersion,
  });
  String _path(Annotation note) =>
      p.join(directory, sha256.convert(utf8.encode(note.id.value)).toString());

  Future<ResolvedAnnotationImage?> read(Annotation note) async {
    final root = _path(note);
    final metadata = File(p.join(root, 'source.json'));
    if (!await metadata.exists()) return null;
    final json =
        jsonDecode(await metadata.readAsString()) as Map<String, dynamic>;
    if (json['anchor'] != _anchor(note)) return null;
    final bytes = await File(p.join(root, 'image.png')).readAsBytes();
    if (sha256.convert(bytes).toString() != json['sha256']) {
      throw const FormatException('笔记图片校验失败');
    }
    return ResolvedAnnotationImage(
      bytes: bytes,
      alreadyCropped: true,
      quality: AnnotationImageQuality.values.byName(json['quality'] as String),
      warning: json['warning'] as String?,
      provenance: Map<String, Object?>.from(json['source'] as Map),
    );
  }

  Future<ResolvedAnnotationImage> save(
    Annotation note,
    ResolvedAnnotationImage image,
  ) async {
    final existing = await read(note);
    if (existing != null) return existing;
    final bytes = await cropAnnotationImage(note, image);
    final parent = await Directory(directory).create(recursive: true);
    final staging = await parent.createTemp('.pending-');
    try {
      await File(
        p.join(staging.path, 'image.png'),
      ).writeAsBytes(bytes, flush: true);
      await File(p.join(staging.path, 'source.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'annotationId': note.id.value,
          'anchor': _anchor(note),
          'sha256': sha256.convert(bytes).toString(),
          'quality': image.quality.name,
          'warning': image.warning,
          'source': {
            ...?image.provenance,
            'documentId': note.documentId.value,
            'pageId': note.pageId.value,
            'publicationId': note.publicationId?.value,
            'pageIndex': image.provenance?['pageIndex'] ?? note.pageIndex,
            'region': note.toJson()['region'],
          },
        }),
        flush: true,
      );
      final target = Directory(_path(note));
      if (await target.exists()) {
        final concurrent = await read(note);
        if (concurrent == null) throw StateError('笔记选区已改变');
        return concurrent;
      }
      await staging.rename(target.path);
      return (await read(note))!;
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
}
