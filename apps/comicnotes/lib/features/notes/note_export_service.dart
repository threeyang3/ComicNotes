import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

import 'note_export_directory.dart';
import 'note_source_link.dart';
import 'note_sources.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
// Adapted from fork/feat/annotation-poc annotation_export_service.dart.
// Uses independent Manjian IDs; its manifest is not the legacy restore format.

enum AnnotationImageQuality { original, displayCache }

class ResolvedAnnotationImage {
  const ResolvedAnnotationImage({
    required this.bytes,
    required this.quality,
    this.warning,
    this.alreadyCropped = false,
    this.provenance,
  });
  final Uint8List bytes;
  final AnnotationImageQuality quality;
  final String? warning;
  final bool alreadyCropped;
  final Map<String, Object?>? provenance;
}

typedef ResolveAnnotationImage =
    Future<ResolvedAnnotationImage> Function(Annotation note);

class AnnotationExportCancelled implements Exception {
  const AnnotationExportCancelled();
}

class AnnotationExportResult {
  const AnnotationExportResult({
    required this.directory,
    required this.markdownPath,
    required this.annotationCount,
    required this.warnings,
  });
  final String directory, markdownPath;
  final int annotationCount;
  final List<String> warnings;
}

class IncrementalAnnotationExportResult {
  const IncrementalAnnotationExportResult({
    required this.added,
    required this.alreadyPresent,
  });

  final AnnotationExportResult? added;
  final int alreadyPresent;
}

/// Exports publish complete directories. Existing Markdown and assets are
/// left intact in both the full snapshot and incremental export modes.
class AnnotationExportService {
  AnnotationExportService({
    required this.resolveImage,
    String Function()? newId,
  }) : _newId = newId ?? generateUuidV4;
  final ResolveAnnotationImage resolveImage;
  final String Function() _newId;

  static final _safeId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static final _activeDestinations = <String>{};

  static String filename(String title) {
    var value = title.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
    value = value.replaceAll(RegExp(r'[. ]+$'), '');
    if (value.isEmpty || value == '.' || value == '..') value = tr('漫画笔记');
    if (RegExp(
      r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
      caseSensitive: false,
    ).hasMatch(value)) {
      value = '_$value';
    }
    final runes = <int>[];
    var bytes = 0;
    for (final rune in value.runes.take(80)) {
      final count = utf8.encode(String.fromCharCode(rune)).length;
      if (bytes + count > 140) break;
      bytes += count;
      runes.add(rune);
    }
    return String.fromCharCodes(runes);
  }

  Future<IncrementalAnnotationExportResult> exportIncrementally({
    required String destination,
    required String title,
    required List<Annotation> annotations,
    Map<String, String> sourceTitles = const {},
    bool Function()? isCancelled,
  }) async {
    void check() {
      if (isCancelled?.call() ?? false) throw const AnnotationExportCancelled();
    }

    check();
    final notes = _validatedNotes(annotations);
    final root = Directory(await Directory(destination).resolveSymbolicLinks());
    if (_activeDestinations.any(
      (path) =>
          path == root.path || FileSystemEntity.identicalSync(path, root.path),
    )) {
      throw StateError('Another incremental export is using this directory');
    }
    _activeDestinations.add(root.path);
    try {
      // Also serialize exports from separate app processes on this device.
      final lockFile = File(p.join(root.path, '.manjian-notes-export.lock'));
      final lockType = await FileSystemEntity.type(
        lockFile.path,
        followLinks: false,
      );
      if (lockType != FileSystemEntityType.file &&
          lockType != FileSystemEntityType.notFound) {
        throw FileSystemException(
          'Export lock path is occupied',
          lockFile.path,
        );
      }
      final lock = await lockFile.open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.exclusive);
        final pending = {
          for (final note in notes)
            (note.documentId.value, note.id.value): note,
        };
        final portableNames = {
          for (final entry in pending.entries)
            portableNoteFilename(portableNoteKey(entry.value.id)): entry.key,
        };
        Future<void> readPortableFile(File file) async {
          final identity = portableNames[p.basename(file.path)];
          final note = pending[identity];
          if (note != null && await _matchesPortableNote(file, note)) {
            pending.remove(identity);
          }
        }

        check();
        await _removeExportedNotes(root, pending);
        await for (final entry in root.list(followLinks: false)) {
          check();
          if (pending.isEmpty) break;
          if (entry is File) {
            await readPortableFile(entry);
          } else if (entry is Directory &&
              !p.basename(entry.path).startsWith('.')) {
            await _removeExportedNotes(entry, pending);
            if (p.basename(entry.path) == portableNotesFolderName) {
              await for (final file in entry.list(followLinks: false)) {
                check();
                if (pending.isEmpty) break;
                if (file is File) await readPortableFile(file);
              }
            }
          }
        }
        check();
        final added = pending.isEmpty
            ? null
            : await export(
                destination: root.path,
                title: title,
                annotations: pending.values.toList(growable: false),
                sourceTitles: sourceTitles,
                isCancelled: isCancelled,
              );
        return IncrementalAnnotationExportResult(
          added: added,
          alreadyPresent: notes.length - pending.length,
        );
      } finally {
        await lock.close();
      }
    } finally {
      _activeDestinations.remove(root.path);
    }
  }

  static Future<bool> _matchesPortableNote(File file, Annotation note) async {
    bool matches(String line, String field, String expected) {
      if (!line.startsWith('$field:')) return false;
      final value = line.substring(field.length + 1).trim();
      return value == expected ||
          value == jsonEncode(expected) ||
          value == "'${expected.replaceAll("'", "''")}'";
    }

    var first = true, noteId = false, documentId = false;
    try {
      await for (final line
          in file
              .openRead()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (first) {
          if (line.trim() != '---') return false;
          first = false;
          continue;
        }
        if (line.trim() == '---') return noteId && documentId;
        noteId |= matches(line, 'manjian_note_id', note.id.value);
        documentId |= matches(
          line,
          'manjian_document_id',
          note.documentId.value,
        );
      }
    } on FormatException {
      // A manually replaced file with the same name must not suppress export.
      return false;
    }
    return false;
  }

  static Future<void> _removeExportedNotes(
    Directory directory,
    Map<(String, String), Annotation> pending,
  ) async {
    final manifest = File(p.join(directory.path, 'manifest.json'));
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    final Object? data;
    try {
      data = jsonDecode(await manifest.readAsString());
    } on FormatException {
      // The destination can contain manifests from other applications.
      return;
    }
    if (data case {
      'format': 'manjian-notes-export',
      'annotations': final List<Object?> records,
    }) {
      for (final record in records) {
        if (record case {
          'documentId': final String documentId,
          'id': final String id,
        }) {
          pending.remove((documentId, id));
        }
      }
    }
  }

  static List<Annotation> _validatedNotes(List<Annotation> annotations) {
    final notes = List<Annotation>.unmodifiable(annotations);
    if (notes.isEmpty) throw StateError(tr('没有可导出的批注'));
    final ids = <String>{};
    for (final note in notes) {
      if (!_safeId.hasMatch(note.id.value) || !ids.add(note.id.value)) {
        throw ArgumentError(
          'Invalid, duplicate or cross-document annotation identity',
        );
      }
    }
    return notes;
  }

  Future<AnnotationExportResult> export({
    required String destination,
    required String title,
    required List<Annotation> annotations,
    Map<String, String> sourceTitles = const {},
    bool Function()? isCancelled,
  }) async {
    void check() {
      if (isCancelled?.call() ?? false) throw const AnnotationExportCancelled();
    }

    check();
    final notes = _validatedNotes(annotations);
    final exportId = _newId();
    if (!_safeId.hasMatch(exportId) || exportId.length > 64) {
      throw ArgumentError('Invalid export identity');
    }
    final name = filename(title);
    return publishNoteExportDirectory(
      destination: destination,
      directoryName: '$name-$exportId',
      stagingPrefix: '.comicnotes-export-',
      write: (staging, output) async {
        final assetDir = await Directory(
          p.join(staging.path, 'assets'),
        ).create();
        final markdown = StringBuffer(
          '# ${escapeAnnotationMarkdownInline(title)}\n\n',
        );
        final assets = <String, Object?>{},
            blocks = <String, String>{},
            warnings = <String>{};
        for (final note in notes) {
          check();
          var resolvedPageIndex = note.pageIndex;
          String? assetName;
          String? warning;
          if (note.kind != AnnotationKind.bookmark) {
            final resolved = await resolveImage(note);
            check();
            if (resolved.provenance?['pageIndex'] case final int page) {
              resolvedPageIndex = page;
            }
            if (resolved.bytes.length > 256 * 1024 * 1024) {
              throw const FormatException(
                'Image exceeds the 256 MiB export read limit',
              );
            }
            warning = resolved.warning;
            if (resolved.quality == AnnotationImageQuality.displayCache) {
              warning ??= tr('来源为导入或渲染缓存，尚未关联原始文件');
            }
            if (warning != null) warnings.add(warning);
            final pixels = await cropAnnotationImage(note, resolved);
            check();
            assetName = '${note.id.value}.png';
            await File(
              p.join(assetDir.path, assetName),
            ).writeAsBytes(pixels, flush: true);
            assets[note.id.value] = {
              'path': 'assets/$assetName',
              'sha256': sha256.convert(pixels).toString(),
              'quality': resolved.quality.name,
              'source': ?resolved.provenance,
              'warning': ?warning,
            };
          }
          final value =
              '${annotationMarkdownMarker(note.id, start: true)}\n'
              '${annotationMarkdownBody(note, pageIndex: resolvedPageIndex, sourceTitle: sourceTitles[note.documentId.value], assetPath: assetName == null ? null : 'assets/$assetName', warning: warning)}'
              '${annotationMarkdownMarker(note.id, start: false)}\n';
          blocks[note.id.value] = sha256.convert(utf8.encode(value)).toString();
          markdown.writeln(value);
        }
        check();
        final mdName = '$name.md';
        await File(
          p.join(staging.path, mdName),
        ).writeAsString(markdown.toString(), flush: true);
        await File(p.join(staging.path, 'manifest.json')).writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'format': 'manjian-notes-export',
            'schemaVersion': 2,
            'exportId': exportId,
            'title': title,
            'exportedAt': DateTime.now().toUtc().toIso8601String(),
            'annotations': notes.map((n) => n.toJson()).toList(),
            'sourceLinks': {
              for (final note in notes)
                note.id.value: NoteSourceLink.fromAnnotation(
                  note,
                ).uri.toString(),
            },
            'assets': assets,
            'managedBlockHashes': blocks,
          }),
          flush: true,
        );
        check();
        for (final entry in assets.values.cast<Map<String, Object?>>()) {
          if (!await File(
            p.join(staging.path, entry['path'] as String),
          ).exists()) {
            throw StateError('Missing staged image');
          }
        }
        return AnnotationExportResult(
          directory: output,
          markdownPath: p.join(output, mdName),
          annotationCount: notes.length,
          warnings: List.unmodifiable(warnings),
        );
      },
    );
  }
}

String annotationMarkdownMarker(AnnotationId id, {required bool start}) =>
    '<!-- comicnote:annotation:${id.value}:${start ? 'start' : 'end'} -->';

/// Shared readable portion of a managed block. The surrounding document and
/// image paths belong to each export or publishing destination.
String annotationMarkdownBody(
  Annotation note, {
  required int? pageIndex,
  String? sourceTitle,
  String? assetPath,
  String? warning,
  bool includeReviewStatus = true,
}) {
  final body = StringBuffer();
  final spread = note.spread;
  final pageLabel = spread == null
      ? trf('第 {page} 张原图', {
          'page': pageIndex == null ? '?' : '${pageIndex + 1}',
        })
      : capturedSpreadLabel(spread);
  body.writeln(
    '### ${note.title.trim().isEmpty ? _kind(note) : escapeAnnotationMarkdownInline(note.title)} · $pageLabel',
  );
  if (assetPath != null) {
    body.writeln('![${noteExportImageLabel(note)}]($assetPath)\n');
  }
  if (note.body.isNotEmpty) {
    final content = note.body.replaceAllMapped(
      RegExp(r'<!--\s*(?:comicnote|manjian):'),
      (match) => '&lt;${match[0]!.substring(1)}',
    );
    body.writeln('$content\n');
  }
  if (note.tags.isNotEmpty) {
    final tagsLine = trf('标签：{tags}', {
      'tags': note.tags.map(escapeAnnotationMarkdownInline).join('、'),
    });
    body.writeln('$tagsLine\n');
  }
  if (includeReviewStatus) {
    final statusLine = trf('整理状态：{status}', {
      'status': note.reviewStatus == AnnotationReviewStatus.organized
          ? tr('已整理')
          : tr('待整理'),
    });
    body.writeln('$statusLine\n');
  }
  final sourceLine = trf('来源：{source}，页面 ID {pageIds}', {
    'source': escapeAnnotationMarkdownInline(
      sourceTitle ?? note.documentId.value,
    ),
    'pageIds': escapeAnnotationMarkdownInline(notePageIds(note)),
  });
  body.writeln('$sourceLine  ');
  if (note.point case final point?) {
    final pointLine = trf('点批注（页面归一化坐标）：{coordinates}', {
      'coordinates': notePointCoordinates(point),
    });
    body.writeln('$pointLine  ');
  }
  final backToSource = tr('回到原作');
  body.writeln(
    '[$backToSource](<${NoteSourceLink.fromAnnotation(note).uri}>)\n',
  );
  if (warning != null) {
    body.writeln('> ${escapeAnnotationMarkdownInline(warning)}\n');
  }
  return body.toString();
}

String notePageIds(Annotation note) => switch (note.spread) {
  final spread? => '${spread.left.pageId.value}、${spread.right.pageId.value}',
  null => note.pageId.value,
};

String noteExportImageLabel(Annotation note) => switch (note.kind) {
  AnnotationKind.region => note.spread == null ? tr('选区截图') : tr('跨页截图'),
  _ => note.spread == null ? tr('页面截图') : tr('双页截图'),
};

String _kind(Annotation note) => switch ((note.kind, note.spread, note.point)) {
  (AnnotationKind.region, null, _) => tr('区域批注'),
  (AnnotationKind.region, _, _) => tr('跨页截图'),
  (AnnotationKind.pageNote, _, NormalizedPoint()) => tr('点批注'),
  (AnnotationKind.pageNote, null, null) => tr('整页笔记'),
  (AnnotationKind.pageNote, _, null) => tr('双页笔记'),
  (AnnotationKind.bookmark, _, _) => tr('书签'),
};
String escapeAnnotationMarkdownInline(String value) => value
    .replaceAll(RegExp(r'[\r\n]'), ' ')
    .replaceAllMapped(RegExp(r'[\\`*_[\]<>#]'), (m) => '\\${m[0]}');

Future<Uint8List> cropAnnotationImage(
  Annotation note,
  ResolvedAnnotationImage resolved,
) => Isolate.run(() => _crop(note, resolved));

Uint8List _crop(Annotation note, ResolvedAnnotationImage resolved) {
  if (note.spread != null && !resolved.alreadyCropped) {
    throw FormatException(tr('双页笔记需要完整的双页截图'));
  }
  // Read dimensions before allocating the full image. Reject excessive input
  // explicitly instead of unexpectedly exhausting memory during export.
  final decoder = image.findDecoderForData(resolved.bytes);
  final info = decoder?.startDecode(resolved.bytes);
  if (decoder == null ||
      info == null ||
      info.width < 1 ||
      info.height < 1 ||
      info.width * info.height > 40000000) {
    throw FormatException(tr('图片无法解码或超过四千万像素的导出上限'));
  }
  if (info.numFrames > 1) throw FormatException(tr('暂不支持动态图页面的批注截图导出'));
  final frame = decoder.decodeFrame(0);
  if (frame == null) throw const FormatException('Image decoding failed');
  final original = image.bakeOrientation(frame);
  final rect = note.region;
  if (rect == null || resolved.alreadyCropped) return image.encodePng(original);
  final x0 = (rect.left * original.width).floor().clamp(0, original.width - 1);
  final y0 = (rect.top * original.height).floor().clamp(0, original.height - 1);
  final x1 = math.max(
    x0 + 1,
    (rect.right * original.width).ceil().clamp(1, original.width),
  );
  final y1 = math.max(
    y0 + 1,
    (rect.bottom * original.height).ceil().clamp(1, original.height),
  );
  return image.encodePng(
    image.copyCrop(original, x: x0, y: y0, width: x1 - x0, height: y1 - y0),
  );
}
