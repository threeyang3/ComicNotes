import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'note_export_directory.dart';
import 'note_export_image.dart';
import 'note_source_link.dart';
import 'note_sources.dart';

export 'note_export_image.dart';

final class AnnotationExportCancelled implements Exception {
  const AnnotationExportCancelled();

  static void check(bool Function()? cancelled) {
    if (cancelled?.call() == true) throw const AnnotationExportCancelled();
  }
}

class AnnotationExportResult {
  final String directory;
  final String markdownPath;
  final List<String> warnings;
  final int annotationCount;

  const AnnotationExportResult({
    required this.annotationCount,
    required this.directory,
    required this.warnings,
    required this.markdownPath,
  });
}

class IncrementalAnnotationExportResult {
  const IncrementalAnnotationExportResult({
    required this.added,
    required this.alreadyPresent,
  });

  final AnnotationExportResult? added;
  final int alreadyPresent;
}

// Snapshot IDs and annotation IDs also occur in relative paths and markers.
final _unsupportedCharacter = RegExp('[^a-zA-Z0-9_-]');

void _checkId(String value, int maxLength) {
  if (value.isEmpty ||
      value.length > maxLength ||
      value.contains(_unsupportedCharacter)) {
    throw ArgumentError.value(value, 'id', 'Invalid snapshot or note ID');
  }
}

List<Annotation> _freeze(List<Annotation> items) {
  if (items.isEmpty) throw StateError(tr('没有可导出的批注'));
  final seen = <AnnotationId>{};
  for (final item in items) {
    _checkId(item.id.value, 128);
    if (!seen.add(item.id)) throw ArgumentError('Repeated note ID');
  }
  return List.unmodifiable(items);
}

class AnnotationExportService {
  final ResolveAnnotationImage resolveImage;
  final String Function() _nextId;
  static final _activeDestinations = <String>{};

  AnnotationExportService({
    String Function()? newId,
    required this.resolveImage,
  }) : _nextId = newId ?? generateUuidV4;

  static String filename(String title) => noteFilenameStem(title);

  Future<IncrementalAnnotationExportResult> exportIncrementally({
    required String destination,
    required String title,
    required List<Annotation> annotations,
    Map<String, String> sourceTitles = const {},
    bool Function()? isCancelled,
  }) async {
    void check() => AnnotationExportCancelled.check(isCancelled);
    check();
    final notes = _freeze(annotations);
    final titles = Map<String, String>.unmodifiable(sourceTitles);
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
                sourceTitles: titles,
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
      // Decode explicitly so malformed UTF-8 is a format error, while real
      // filesystem failures still abort the scan instead of duplicating notes.
      data = jsonDecode(utf8.decode(await manifest.readAsBytes()));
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

  /// Publish the Manjian v2 snapshot only after the contents are complete.
  Future<AnnotationExportResult> export({
    required List<Annotation> annotations,
    required String title,
    required String destination,
    bool Function()? isCancelled,
    Map<String, String> sourceTitles = const {},
  }) async {
    AnnotationExportCancelled.check(isCancelled);
    final notes = _freeze(annotations);
    final batch = _nextId();
    _checkId(batch, 64);
    final stem = filename(title);
    final snapshot = _MarkdownSnapshot(
      exportId: batch,
      title: title,
      notes: notes,
      sources: Map.unmodifiable(sourceTitles),
      resolve: resolveImage,
      check: () => AnnotationExportCancelled.check(isCancelled),
      filename: '$stem.md',
    );
    return publishNoteExportDirectory(
      destination: destination,
      directoryName: '$stem-$batch',
      stagingPrefix: '.comicnotes-export-',
      write: snapshot.write,
    );
  }
}

// Keep lightweight receipts only. The source pages, encoded PNGs and rendered
// Markdown blocks can be released before the next note is resolved.
typedef _Asset = ({
  String path,
  int length,
  int? page,
  String? warning,
  Map<String, Object?> metadata,
});

final class _MarkdownSnapshot {
  _MarkdownSnapshot({
    required this.exportId,
    required this.title,
    required this.filename,
    required this.notes,
    required this.sources,
    required this.resolve,
    required this.check,
  });

  final String exportId;
  final String title;
  final String filename;
  final List<Annotation> notes;
  final Map<String, String> sources;
  final ResolveAnnotationImage resolve;
  final void Function() check;

  final _assets = <String, _Asset>{};
  final _fileKeys = <String>{};
  final _hashes = <String, String>{};

  Future<_Asset> _saveImage(Directory folder, Annotation item) async {
    final (:source, :png, :digest) = await prepareNoteAsset(
      item,
      resolve,
      check,
    );
    final key = item.id.value;
    // Keep the usual ID-based filename. A dot inside the fallback stem
    // disambiguates reserved device names and case-insensitive collisions.
    final normal = !isReservedNoteName(key) && _fileKeys.add(key.toLowerCase());
    final name = normal ? '$key.png' : 'note.${_assets.length}.png';
    await File(p.join(folder.path, name)).writeAsBytes(png, flush: true);
    final warning =
        source.warning ??
        switch (source.quality) {
          AnnotationImageQuality.original => null,
          AnnotationImageQuality.displayCache => tr('来源为导入或渲染缓存，尚未关联原始文件'),
        };
    final relative = 'assets/$name';
    return (
      path: relative,
      length: png.length,
      page: source.sourcePageIndex,
      warning: warning,
      metadata: {
        'path': relative,
        'quality': source.quality.name,
        'sha256': digest,
        'warning': ?warning,
        'source': ?source.provenance,
      },
    );
  }

  Future<void> _append(
    RandomAccessFile file,
    Annotation item,
    _Asset? asset,
  ) async {
    final text = annotationMarkdownBody(
      item,
      pageIndex: asset?.page ?? item.pageIndex,
      assetPath: asset?.path,
      warning: asset?.warning,
      sourceTitle: sources[item.documentId.value],
    );
    final block = utf8.encode(
      [
        annotationMarkdownMarker(item.id, start: true),
        // The shared renderer terminates its last paragraph with a newline.
        text + annotationMarkdownMarker(item.id, start: false),
        '',
      ].join('\n'),
    );
    _hashes[item.id.value] = sha256.convert(block).toString();
    await file.writeFrom(block);
    await file.writeByte(10);
  }

  Map<String, Object?> _manifest() => {
    'format': 'manjian-notes-export',
    'schemaVersion': 2,
    'exportId': exportId,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'title': title,
    'annotations': notes,
    'sourceLinks': {
      for (final item in notes)
        item.id.value: NoteSourceLink.fromAnnotation(item).uri.toString(),
    },
    'managedBlockHashes': _hashes,
    'assets': _assets.map((key, asset) => MapEntry(key, asset.metadata)),
  };

  Future<AnnotationExportResult> write(
    Directory workspace,
    String target,
  ) async {
    check();
    final folder = await Directory(p.join(workspace.path, 'assets')).create();
    final file = await File(
      p.join(workspace.path, filename),
    ).open(mode: FileMode.write);
    try {
      await file.writeString('# ${escapeAnnotationMarkdownInline(title)}\n\n');
      for (final item in notes) {
        check();
        if (item.kind != AnnotationKind.bookmark) {
          _assets[item.id.value] = await _saveImage(folder, item);
        }
        await _append(file, item, _assets[item.id.value]);
      }
      await file.flush();
    } finally {
      await file.close();
    }
    check();
    final manifest = File(p.join(workspace.path, 'manifest.json'));
    await manifest.writeAsString(
      const JsonEncoder.withIndent('  ').convert(_manifest()),
      flush: true,
    );
    final warnings = <String>{};
    for (final asset in _assets.values) {
      check();
      final png = File(p.join(workspace.path, asset.path));
      if (await png.length() != asset.length) {
        throw StateError('Incomplete note PNG');
      }
      if (asset.warning case final message?) warnings.add(message);
    }
    check();
    return AnnotationExportResult(
      annotationCount: notes.length,
      directory: target,
      warnings: List.unmodifiable(warnings),
      markdownPath: p.join(target, filename),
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

/// Only the title, labels and other single-line metadata need escaping.
/// A note's body can contain Markdown written by the reader.
String escapeAnnotationMarkdownInline(String value) {
  const markup = r'\`*_[]<>#';
  final plain = StringBuffer();
  for (final scalar in value.runes) {
    final character = String.fromCharCode(scalar);
    if (character == '\r' || character == '\n') {
      plain.write(' ');
    } else {
      if (markup.contains(character)) plain.write(r'\');
      plain.write(character);
    }
  }
  return plain.toString();
}
