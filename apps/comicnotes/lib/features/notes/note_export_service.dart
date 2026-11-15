import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

import 'note_source_link.dart';
import 'note_sources.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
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

/// Every export is a new complete directory. Existing Markdown is never merged
/// or overwritten; source images are read only and crops are generated on demand.
class AnnotationExportService {
  AnnotationExportService({
    required this.resolveImage,
    String Function()? newId,
  }) : _newId = newId ?? generateUuidV4;
  final ResolveAnnotationImage resolveImage;
  final String Function() _newId;

  static final _safeId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static String filename(String title) {
    var value = title.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
    value = value.replaceAll(RegExp(r'[. ]+$'), '');
    if (value.isEmpty || value == '.' || value == '..') value = '漫画笔记';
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
    final notes = List<Annotation>.unmodifiable(annotations);
    if (notes.isEmpty) throw StateError('没有可导出的批注');
    final ids = <String>{};
    for (final note in notes) {
      if (!_safeId.hasMatch(note.id.value) || !ids.add(note.id.value)) {
        throw ArgumentError(
          'Invalid, duplicate or cross-document annotation identity',
        );
      }
    }
    final exportId = _newId();
    if (!_safeId.hasMatch(exportId) || exportId.length > 64) {
      throw ArgumentError('Invalid export identity');
    }
    final root = Directory(destination).absolute;
    if (!await root.exists()) {
      throw FileSystemException(
        'Export destination does not exist',
        destination,
      );
    }
    final name = filename(title);
    final output = p.join(root.path, '$name-$exportId');
    if (await FileSystemEntity.type(output, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException(
        'Export destination is already occupied',
        output,
      );
    }
    final staging = await root.createTemp('.comicnotes-export-');
    var committed = false;
    try {
      final assetDir = await Directory(p.join(staging.path, 'assets')).create();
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
            warning ??= '来源为导入或渲染缓存，尚未关联原始文件';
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
              note.id.value: NoteSourceLink.fromAnnotation(note).uri.toString(),
          },
          'assets': assets,
          'managedBlockHashes': blocks,
        }),
        flush: true,
      );
      check();
      // The rename publishes the verified complete set, on the same filesystem.
      for (final entry in assets.values.cast<Map<String, Object?>>()) {
        if (!await File(
          p.join(staging.path, entry['path'] as String),
        ).exists()) {
          throw StateError('Missing staged image');
        }
      }
      await staging.rename(output);
      committed = true;
      return AnnotationExportResult(
        directory: output,
        markdownPath: p.join(output, mdName),
        annotationCount: notes.length,
        warnings: List.unmodifiable(warnings),
      );
    } finally {
      if (!committed && await staging.exists()) {
        await staging.delete(recursive: true);
      }
    }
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
      ? '第 ${pageIndex == null ? '?' : '${pageIndex + 1}'} 张原图'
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
    body.writeln(
      '标签：${note.tags.map(escapeAnnotationMarkdownInline).join('、')}\n',
    );
  }
  if (includeReviewStatus) {
    body.writeln(
      '整理状态：${note.reviewStatus == AnnotationReviewStatus.organized ? '已整理' : '待整理'}\n',
    );
  }
  body.writeln(
    '来源：${escapeAnnotationMarkdownInline(sourceTitle ?? note.documentId.value)}，页面 ID ${escapeAnnotationMarkdownInline(notePageIds(note))}  ',
  );
  body.writeln('[回到原作](<${NoteSourceLink.fromAnnotation(note).uri}>)\n');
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
  AnnotationKind.region => note.spread == null ? '选区截图' : '跨页截图',
  _ => note.spread == null ? '页面截图' : '双页截图',
};

String _kind(Annotation note) => switch (note.kind) {
  AnnotationKind.region => note.spread == null ? '区域批注' : '跨页截图',
  AnnotationKind.pageNote => note.spread == null ? '整页笔记' : '双页笔记',
  AnnotationKind.bookmark => '书签',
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
    throw const FormatException('双页笔记需要完整的双页截图');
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
    throw const FormatException('图片无法解码或超过四千万像素的导出上限');
  }
  if (info.numFrames > 1) throw const FormatException('暂不支持动态图页面的批注截图导出');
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
