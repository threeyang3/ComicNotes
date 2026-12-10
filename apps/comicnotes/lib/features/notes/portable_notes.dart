import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';

import 'note_attachments.dart';
import 'note_export_directory.dart';
import 'note_export_service.dart';

typedef PortableNoteReplace =
    Future<bool> Function(
      List<String> path,
      Uint8List expected,
      Uint8List replacement,
    );

enum PortableNoteWriteStatus {
  created,
  updated,
  unchanged,
  externalChange,
  superseded,
  awaitingAttachment,
  deletedPreserved,
}

final class PortableNoteWriteResult {
  const PortableNoteWriteResult(this.status, this.markdownPath);

  final PortableNoteWriteStatus status;
  final List<String> markdownPath;
}

/// Materializes a readable projection of the local note store. The receipt
/// protects the entire Markdown file, including hand edits outside any block.
final class PortableNotesWriter {
  PortableNotesWriter({
    required this.folder,
    required this.attachments,
    required this.replaceIfMatches,
    List<String> directory = const [portableNotesFolderName],
  }) : directory = List.unmodifiable(directory) {
    if (directory.any(
      (segment) =>
          segment.isEmpty ||
          segment == '.' ||
          segment == '..' ||
          _invalidPathComponent.hasMatch(segment),
    )) {
      throw ArgumentError.value(directory, 'directory', 'Invalid folder path');
    }
  }

  final SyncFolderAccess folder;
  final NoteAttachments attachments;

  /// The adapter must check and replace inside the same coordinated write.
  final PortableNoteReplace replaceIfMatches;
  final List<String> directory;

  static const _maxMarkdownBytes = 8 * 1024 * 1024;
  static const _maxImageBytes = 256 * 1024 * 1024;
  static final _invalidPathComponent = RegExp(r'[/\\\x00-\x1f\x7f]');

  Future<PortableNoteWriteResult> write(
    Annotation note, {
    String? edition,
    String? fingerprint,
  }) async {
    final key = portableNoteKey(note.id);
    final path = List<String>.unmodifiable([
      ...directory,
      portableNoteFilename(key),
    ]);
    PortableNoteWriteResult result(PortableNoteWriteStatus status) =>
        PortableNoteWriteResult(status, path);
    if (note.deletedAt != null) {
      return result(PortableNoteWriteStatus.deletedPreserved);
    }

    final noteHash = _sha(utf8.encode(jsonEncode(note.toJson())));
    final updated = note.updatedAt.toUtc().microsecondsSinceEpoch;
    ResolvedAnnotationImage? image;
    Uint8List? markdown;
    String? assetHash;
    var metadataFlags = 0;
    var resolved = false;
    var assetPublished = false;
    for (var attempt = 0; attempt < 4; attempt++) {
      final existing = await folder.read(path, maxBytes: _maxMarkdownBytes);
      final previous = existing == null ? null : _NoteReceipt.read(existing);
      if (existing != null && (previous == null || previous.key != key)) {
        return result(PortableNoteWriteStatus.externalChange);
      }
      if (previous != null &&
          (previous.updated > updated ||
              (previous.updated == updated && previous.noteHash != noteHash))) {
        return result(PortableNoteWriteStatus.superseded);
      }

      if (!resolved) {
        image = note.kind == AnnotationKind.bookmark
            ? null
            : await attachments.read(note);
        final bytes = image?.bytes;
        if (bytes != null) {
          if (bytes.length > _maxImageBytes || !_isPng(bytes)) {
            throw const FormatException('Invalid portable note PNG');
          }
          assetHash = _sha(bytes);
        }
        final captured =
            note.source?.fingerprint ?? image?.provenance?['fingerprint'];
        final version = captured is String ? captured : fingerprint;
        metadataFlags =
            (edition?.isNotEmpty == true ? 1 : 0) |
            (version?.isNotEmpty == true ? 2 : 0);
        markdown = _render(
          note,
          key: key,
          noteHash: noteHash,
          updated: updated,
          edition: edition,
          fingerprint: version,
          metadataFlags: metadataFlags,
          image: image,
          assetHash: assetHash,
        );
        if (markdown.length > _maxMarkdownBytes) {
          throw const FormatException('Portable note exceeds the size limit');
        }
        resolved = true;
      }
      if (image == null &&
          (note.kind == AnnotationKind.region ||
              note.spread != null ||
              previous?.assetHash != null)) {
        return result(PortableNoteWriteStatus.awaitingAttachment);
      }
      final rendered = markdown!;
      final unchanged = existing != null && _sameBytes(existing, rendered);
      if (!unchanged &&
          previous != null &&
          previous.updated == updated &&
          ((previous.assetHash != null && previous.assetHash != assetHash) ||
              (previous.metadataFlags & metadataFlags) !=
                  previous.metadataFlags ||
              (previous.assetHash == assetHash &&
                  previous.metadataFlags == metadataFlags))) {
        // For the same note revision, another device may know less about the
        // source or still have an older asset. Allow only added information.
        return result(PortableNoteWriteStatus.superseded);
      }
      if (!assetPublished && assetHash != null) {
        final assetPath = [...directory, 'assets', '$assetHash.png'];
        final bytes = image!.bytes;
        var existingAsset = await folder.read(
          assetPath,
          maxBytes: _maxImageBytes,
        );
        if (existingAsset == null) {
          await _ensureDirectories(assetPath.sublist(0, assetPath.length - 1));
          if (!await folder.write(assetPath, bytes, createOnly: true)) {
            existingAsset = await folder.read(
              assetPath,
              maxBytes: _maxImageBytes,
            );
            if (existingAsset == null) continue;
          }
        }
        if (existingAsset != null && !_sameBytes(existingAsset, bytes)) {
          return result(PortableNoteWriteStatus.externalChange);
        }
        assetPublished = true;
      }
      if (unchanged) return result(PortableNoteWriteStatus.unchanged);
      if (existing == null) {
        if (!assetPublished) await _ensureDirectories(directory);
        if (await folder.write(path, rendered, createOnly: true)) {
          return result(PortableNoteWriteStatus.created);
        }
      } else if (await replaceIfMatches(path, existing, rendered)) {
        return result(PortableNoteWriteStatus.updated);
      }
      // The folder changed between the read and the conditional commit.
      // Re-evaluate the new file, including externally edited contents.
    }
    return result(PortableNoteWriteStatus.externalChange);
  }

  Future<void> _ensureDirectories(List<String> path) async {
    for (var end = 1; end <= path.length; end++) {
      await folder.createDirectory(path.sublist(0, end));
    }
  }
}

Uint8List _render(
  Annotation note, {
  required String key,
  required String noteHash,
  required int updated,
  required String? edition,
  required String? fingerprint,
  required int metadataFlags,
  required ResolvedAnnotationImage? image,
  required String? assetHash,
}) {
  final source = note.source;
  final capturedPage = image?.provenance?['pageIndex'];
  final pageIndex = capturedPage is int && capturedPage >= 0
      ? capturedPage
      : note.pageIndex;
  final title = note.title.trim().isEmpty
      ? source?.publicationTitle ?? tr('漫画笔记')
      : note.title;
  final provenanceFormat = image?.provenance?['format'];
  final properties = <String, Object?>{
    'title': title,
    'created': note.createdAt.toUtc().toIso8601String(),
    'updated': note.updatedAt.toUtc().toIso8601String(),
    'tags': note.tags,
    'manjian_note_id': note.id.value,
    'manjian_document_id': note.documentId.value,
    'manjian_publication_id': note.publicationId?.value,
    'manjian_series_id': source?.seriesId?.value,
    'manjian_series': source?.seriesTitle,
    'manjian_publication': source?.publicationTitle,
    'manjian_edition': edition,
    'manjian_fingerprint': fingerprint,
    'manjian_format':
        source?.format ??
        (provenanceFormat is String ? provenanceFormat : null),
    'manjian_page_id': note.pageId.value,
    'manjian_page_index': pageIndex,
    'manjian_region': note.region?.toJson().values.toList(),
    'manjian_point': note.point?.toJson(),
    'manjian_spread': note.spread == null
        ? null
        : jsonEncode(note.spread!.toJson()),
    'manjian_coordinate_space': note.coordinateSpaceVersion,
    'manjian_image_quality': image?.quality.name,
    'manjian_image_sha256': assetHash,
  };
  final frontmatter = StringBuffer('---\n');
  for (final entry in properties.entries) {
    if (entry.value != null) {
      frontmatter.writeln('${entry.key}: ${jsonEncode(entry.value)}');
    }
  }
  frontmatter.write('---\n\n');
  final sourceTitle = [
    if (source?.seriesTitle case final title? when title.isNotEmpty) title,
    if (source?.publicationTitle case final title? when title.isNotEmpty) title,
  ].join(' · ');
  final body = annotationMarkdownBody(
    note,
    pageIndex: pageIndex,
    sourceTitle: sourceTitle.isEmpty ? null : sourceTitle,
    assetPath: assetHash == null ? null : 'assets/$assetHash.png',
    warning: image?.warning,
  );
  final content =
      '$frontmatter$body\n<!-- manjian:portable-note:v1:$key:$updated:$noteHash:'
      '${assetHash ?? '-'}:$metadataFlags:';
  final contentHash = _sha(utf8.encode(content));
  return Uint8List.fromList(utf8.encode('$content$contentHash -->\n'));
}

final class _NoteReceipt {
  const _NoteReceipt(
    this.key,
    this.updated,
    this.noteHash,
    this.assetHash,
    this.metadataFlags,
  );

  final String key;
  final int updated;
  final String noteHash;
  final String? assetHash;
  final int metadataFlags;

  static final _suffix = RegExp(
    r'(<!-- manjian:portable-note:v1:([0-9a-f]{64}):(-?[0-9]+):'
    r'([0-9a-f]{64}):([0-9a-f]{64}|-):([0-3]):)([0-9a-f]{64}) -->\n$',
  );

  static _NoteReceipt? read(Uint8List bytes) {
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      return null;
    }
    final match = _suffix.firstMatch(text);
    if (match == null ||
        match.end != text.length ||
        _sha(utf8.encode(text.substring(0, match.start + match[1]!.length))) !=
            match[7]) {
      return null;
    }
    final updated = int.tryParse(match[3]!);
    if (updated == null) return null;
    return _NoteReceipt(
      match[2]!,
      updated,
      match[4]!,
      match[5] == '-' ? null : match[5],
      int.parse(match[6]!),
    );
  }
}

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

bool _isPng(Uint8List bytes) {
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  return bytes.length > signature.length &&
      _sameBytes(bytes.sublist(0, signature.length), signature);
}
