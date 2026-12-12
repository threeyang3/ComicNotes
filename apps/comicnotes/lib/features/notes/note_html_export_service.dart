import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:path/path.dart' as p;

import 'note_export_directory.dart';
import 'note_export_service.dart';
import 'note_source_link.dart';
import 'note_sources.dart';

class NoteHtmlExportResult {
  const NoteHtmlExportResult({
    required this.directory,
    required this.htmlPath,
    required this.annotationCount,
    required this.warnings,
  });

  final String directory, htmlPath;
  final int annotationCount;
  final List<String> warnings;
}

/// A complete offline-readable HTML snapshot with embedded original crops.
/// Each invocation publishes a new directory; existing exports are untouched.
class NoteHtmlExportService {
  NoteHtmlExportService({required this.resolveImage, String Function()? newId})
    : _newId = newId ?? generateUuidV4;

  final ResolveAnnotationImage resolveImage;
  final String Function() _newId;
  static const _escape = HtmlEscape(HtmlEscapeMode.attribute);
  static final _safeExportId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  Future<NoteHtmlExportResult> export({
    required String destination,
    required String title,
    required List<Annotation> annotations,
    Map<String, String> sourceTitles = const {},
    bool Function()? isCancelled,
  }) async {
    void check() => AnnotationExportCancelled.check(isCancelled);

    check();
    final notes = List<Annotation>.unmodifiable(annotations);
    final titles = Map<String, String>.unmodifiable(sourceTitles);
    if (notes.isEmpty) throw StateError(tr('没有可导出的笔记'));
    final ids = <AnnotationId>{};
    if (notes.any((note) => !ids.add(note.id))) {
      throw ArgumentError('Duplicate annotation identity');
    }
    final exportId = _newId();
    if (!_safeExportId.hasMatch(exportId)) {
      throw ArgumentError('Invalid export identity');
    }
    final name = AnnotationExportService.filename(title);
    return publishNoteExportDirectory(
      destination: destination,
      directoryName: '$name-html-$exportId',
      stagingPrefix: '.comicnotes-html-export-',
      write: (staging, output) async {
        final warnings = <String>{};
        final htmlName = '$name.html';
        final file = File(p.join(staging.path, htmlName));
        final writer = await file.open(mode: FileMode.write);
        try {
          await writer.writeString(_header(title, notes.length));
          for (final note in notes) {
            check();
            final source =
                titles[note.documentId.value] ?? note.documentId.value;
            final warning = await _writeArticle(writer, note, source, check);
            if (warning != null) warnings.add(warning);
          }
          check();
          await writer.writeString('</main></body></html>\n');
          await writer.flush();
        } finally {
          await writer.close();
        }
        check();
        return NoteHtmlExportResult(
          directory: output,
          htmlPath: p.join(output, htmlName),
          annotationCount: notes.length,
          warnings: List.unmodifiable(warnings),
        );
      },
    );
  }

  Future<String?> _writeArticle(
    RandomAccessFile writer,
    Annotation note,
    String source,
    void Function() check,
  ) async {
    final block = StringBuffer();
    final identity = _escape.convert(note.id.value);
    block.writeln(
      '<article id="note-$identity" data-annotation-id="$identity">',
    );
    final heading = note.title.trim().isEmpty ? _kind(note) : note.title;
    block.writeln('<h2>${_escape.convert(heading)}</h2>');
    var pageIndex = note.pageIndex;
    String? warning;
    if (note.kind != AnnotationKind.bookmark) {
      final image = await resolveImage(note);
      check();
      final png = await cropAnnotationImage(note, image);
      check();
      pageIndex = image.sourcePageIndex ?? pageIndex;
      warning = image.warning;
      if (image.quality == AnnotationImageQuality.displayCache) {
        warning ??= tr('图片来自导入或渲染缓存');
      }
      block.write('<figure><img src="data:image/png;base64,');
      await writer.writeString(block.toString());
      block.clear();
      await _writeBase64(writer, png, check);
      block.writeln('" alt="${noteExportImageLabel(note)}"></figure>');
    }
    if (note.body.isNotEmpty) {
      block.writeln('<p class="body">${_escape.convert(note.body)}</p>');
    }
    if (note.tags.isNotEmpty) {
      final tagsLabel = tr('标签');
      block.writeln('<ul class="tags" aria-label="$tagsLabel">');
      for (final tag in note.tags) {
        block.writeln('<li>${_escape.convert(tag)}</li>');
      }
      block.writeln('</ul>');
    }
    final sourceLabel = tr('出处');
    final pageHeading = tr('页面');
    final documentIdLabel = tr('文档 ID');
    final pageIdLabel = tr('页面 ID');
    final noteIdLabel = tr('笔记 ID');
    final reviewStatusLabel = tr('整理状态');
    final reviewStatusValue =
        note.reviewStatus == AnnotationReviewStatus.organized
        ? tr('已整理')
        : tr('待整理');
    final updatedAtLabel = tr('更新时间');
    final backToSourceLabel = tr('回到原作');
    block.writeln('<dl>');
    block.writeln('<dt>$sourceLabel</dt><dd>${_escape.convert(source)}</dd>');
    if (note.spread case final spread?) {
      block.writeln(
        '<dt>$pageHeading</dt><dd>${capturedSpreadLabel(spread)}</dd>',
      );
    } else if (pageIndex != null) {
      final pageLabel = trf('第 {page} 页', {'page': pageIndex + 1});
      block.writeln('<dt>$pageHeading</dt><dd>$pageLabel</dd>');
    }
    if (note.point case final point?) {
      final pointLabel = tr('点批注（页面归一化坐标）');
      block.writeln(
        '<dt>$pointLabel</dt><dd>${notePointCoordinates(point)}</dd>',
      );
    }
    block.writeln(
      '<dt>$documentIdLabel</dt><dd>${_escape.convert(note.documentId.value)}</dd>',
    );
    block.writeln(
      '<dt>$pageIdLabel</dt><dd>${_escape.convert(notePageIds(note))}</dd>',
    );
    block.writeln('<dt>$noteIdLabel</dt><dd>$identity</dd>');
    block.writeln('<dt>$reviewStatusLabel</dt><dd>$reviewStatusValue</dd>');
    block.writeln(
      '<dt>$updatedAtLabel</dt><dd><time datetime="${note.updatedAt.toUtc().toIso8601String()}">'
      '${note.updatedAt.toUtc().toIso8601String()}</time></dd>',
    );
    block.writeln('</dl>');
    block.writeln(
      '<p><a href="${_escape.convert(NoteSourceLink.fromAnnotation(note).uri.toString())}">$backToSourceLabel</a></p>',
    );
    if (warning != null) {
      block.writeln('<p class="warning">${_escape.convert(warning)}</p>');
    }
    block.writeln('</article>');
    await writer.writeString(block.toString());
    return warning;
  }

  // Keep only one encoded chunk in memory and wait for disk writes between
  // chunks. Every non-final chunk ends on a complete Base64 triplet.
  static Future<void> _writeBase64(
    RandomAccessFile writer,
    Uint8List png,
    void Function() check,
  ) async {
    const chunkSize = 3 * 32 * 1024;
    for (var offset = 0; offset < png.length; offset += chunkSize) {
      check();
      final end = (offset + chunkSize).clamp(0, png.length);
      await writer.writeString(
        base64Encode(Uint8List.sublistView(png, offset, end)),
      );
    }
  }

  static String _kind(Annotation note) => switch (note.kind) {
    AnnotationKind.region => tr('画面摘录'),
    AnnotationKind.pageNote => note.point == null ? tr('整页笔记') : tr('点批注'),
    AnnotationKind.bookmark => tr('页面书签'),
  };

  static String _header(String title, int count) {
    final summary = trf('{count} 则笔记 · 漫笺快照', {'count': count});
    final lang = AppLocale.current == AppLanguage.ja ? 'ja' : 'zh-CN';
    return '''<!doctype html>
<html lang="$lang"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
<title>${_escape.convert(title)}</title>
<style>
:root { color-scheme: light dark; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; line-height: 1.6; }
body { margin: 0; color: #202024; background: #f5f5f7; }
main { max-width: 880px; margin: auto; padding: 32px 24px 64px; }
h1 { margin: 0; font-size: 28px; line-height: 1.3; }
header p { color: #64646b; margin: 8px 0 32px; }
article { background: #fff; border: 1px solid #dedee3; border-radius: 12px; padding: 24px; margin: 24px 0; overflow-wrap: anywhere; }
h2 { margin: 0 0 20px; font-size: 17px; }
figure { margin: 0 0 20px; text-align: center; }
img { max-width: 100%; height: auto; }
.body { white-space: pre-wrap; }
.tags { display: flex; flex-wrap: wrap; gap: 8px; list-style: none; padding: 0; }
.tags li { background: #f0f0f3; border-radius: 6px; padding: 2px 8px; font-size: 13px; }
dl { display: grid; grid-template-columns: max-content minmax(0, 1fr); column-gap: 16px; row-gap: 4px; font-size: 13px; }
dt { color: #64646b; } dd { margin: 0; }
.warning { color: #805b19; font-size: 13px; }
@media (prefers-color-scheme: dark) { body { background: #1e1e1e; color: #f2f2f7; } article { background: #282828; border-color: #484848; } .tags li { background: #343434; } header p, dt { color: #b5b5bc; } .warning { color: #d8b775; } }
@media (max-width: 480px) { main { padding: 20px 12px; } article { padding: 16px; } dl { grid-template-columns: 1fr; row-gap: 0; } dd { margin-bottom: 8px; } }
@media print { :root { color-scheme: light; } body { background: #fff; color: #000; } main { max-width: none; padding: 0; } article { background: #fff; border: 0; border-radius: 0; border-top: 1px solid #ccc; padding: 20px 0; } img { max-height: 230mm; object-fit: contain; } figure, h2, dl { break-inside: avoid; } h2 { break-after: avoid; } .tags li { background: #eee; } header p, dt { color: #444; } }
</style></head><body><main><header><h1>${_escape.convert(title)}</h1><p>$summary</p></header>
''';
  }
}
