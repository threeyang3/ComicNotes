import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'editorial_session.dart';
import 'mangatag_export.dart' show mangaTagFields;

typedef BatchWithSession =
    Future<void> Function(
      DocumentId id,
      Future<void> Function(EditorialSession session) action,
    );

const batchPlanByteLimit = 8 * 1024 * 1024;
// Shared bibliographic data only. Never broadcast a per-volume ISBN or number.
const batchCopyFields = {
  EditorialField.publisher,
  EditorialField.language,
  EditorialField.writer,
  EditorialField.penciller,
  EditorialField.translator,
  EditorialField.imprint,
  EditorialField.genres,
  EditorialField.tags,
};
final _invalidName = RegExp(
  r'[/\\:*?"<>|\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]',
);
final _token = RegExp(
  r'\{(series|title|volume|edition|filename|author|publisher|isbn|volume:0[1-6])\}',
);
final _hash = RegExp(r'^[0-9a-f]{64}$');

void _validateName(String name) {
  if (name.startsWith('.') ||
      name != name.trim() ||
      name.contains(_invalidName) ||
      utf8.encode(name).length > 235 ||
      !const {'.cbz', '.epub', '.pdf'}.contains(p.extension(name))) {
    throw FormatException(tr('副本文件名无效或过长，请缩短模板并去掉路径字符。'));
  }
}

void checkBatchNameTemplate(String template) {
  final literal = template.replaceAll(_token, '');
  if (template.trim().isEmpty ||
      template.length > 180 ||
      literal.contains(RegExp(r'[{}]')) ||
      literal.contains(_invalidName)) {
    throw FormatException(tr('模板包含未知字段或路径字符。'));
  }
}

String batchCopyName(
  String template,
  Map<String, String?> values,
  String format,
) {
  checkBatchNameTemplate(template);
  final stem = template.replaceAllMapped(_token, (match) {
    final parts = match[1]!.split(':');
    var value = values[parts.first]?.trim().replaceAll(_invalidName, '_') ?? '';
    if (parts.length == 2 && int.tryParse(value) != null) {
      value = value.padLeft(int.parse(parts.last), '0');
    }
    return value;
  }).trim();
  final name = '$stem.$format';
  _validateName(name);
  return name;
}

String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();
Future<FileSystemEntityType> _type(String path) =>
    FileSystemEntity.type(path, followLinks: false);

Future<Uint8List> _bytes(String path, int limit) async {
  if (await _type(path) != FileSystemEntityType.file) {
    throw FormatException(tr('计划、日志和侧车必须是普通文件。'));
  }
  final input = await File(path).open();
  try {
    final length = await input.length();
    if (length > limit) throw FormatException(tr('文件过大，请分批整理。'));
    final bytes = await input.read(length + 1);
    if (bytes.length != length) throw StateError(tr('文件在读取期间发生变化。'));
    return bytes;
  } finally {
    await input.close();
  }
}

Future<String> _read(String path, int limit) async =>
    utf8.decode(await _bytes(path, limit));

typedef _Stamp = ({int size, DateTime modified, DateTime changed});

_Stamp? _stamp(String path) {
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return null;
  if (type != FileSystemEntityType.file) throw StateError(tr('仅支持普通本地文件。'));
  final s = FileStat.statSync(path);
  return (size: s.size, modified: s.modified, changed: s.changed);
}

/// All source paths come from the open catalog. Only a digest is persisted.
Future<({String identity, bool Function() unchanged})> _snapshot(
  EditorialSession session,
) async {
  final source = session.localPath!;
  final entry = session.initialEntry;
  if (session.state.hasConflicts ||
      session.catalog.editorialDraft(session.id) != null) {
    throw StateError(tr('请先处理这卷的草稿或修订冲突。'));
  }
  final files = <String, _Stamp?>{source: _stamp(source)};
  final companions = <String?>[];
  for (final base in localMangaTagCompanionBases(
    source,
    format: entry.document.format.name,
    origins: entry.originLocations,
  )) {
    final path = '$base$mangaTagSidecarSuffix';
    final stamp = files[path] = _stamp(path);
    if (stamp != null && stamp.size > mangaTagSidecarMaxBytes) {
      throw FormatException(tr('兼容侧车超过 1 MiB，请使用完整章节 JSON。'));
    }
    companions.add(
      stamp == null ? null : await session.native.fileDigest(path),
    );
  }
  final digest = await session.native.fileDigest(source);
  bool unchanged() => files.entries.every((f) => _stamp(f.key) == f.value);
  if (!unchanged()) throw StateError(tr('文件在读取期间发生变化。'));
  final fields = session.displayedFields;
  return (
    identity: _digest([
      session.id.value,
      entry.series.id.value,
      entry.publication.id.value,
      entry.document.format.name,
      session.document.fingerprint,
      session.document.pageCount,
      session.state.revision,
      digest,
      companions,
      for (final field in EditorialField.values)
        if (fields.containsKey(field)) [field.name, fields[field]],
    ]),
    unchanged: unchanged,
  );
}

bool _missing(EditorialSession session, EditorialField field) {
  final sidecar = session.document.embeddedComicInfo?.mangaTag?['metadata'];
  // An explicit empty value in a verified companion is an authored removal.
  if (sidecar is Map && sidecar.containsKey(mangaTagFields[field])) {
    return false;
  }
  return !session.history.current.metadata.containsKey(field) &&
      (documentEditorialFields(session.document)[field]?.trim().isEmpty ??
          true) &&
      (session.displayedFields[field]?.trim().isEmpty ?? true) &&
      (field != EditorialField.publisher ||
          (session.initialEntry.editionPublisher?.trim().isEmpty ?? true));
}

final class BatchCopyItem {
  BatchCopyItem._(
    this.id,
    this.name,
    this.identity,
    this.additions,
    this.chapters,
  ) {
    _validateName(name);
    if (!_hash.hasMatch(identity) ||
        !batchCopyFields.containsAll(additions.keys)) {
      throw FormatException(tr('整理计划无效。'));
    }
  }

  final DocumentId id;
  final String name, identity;
  final Map<EditorialField, String> additions;
  // Null retains the catalog's reviewed chapters and native navigation.
  final List<EditorialChapter>? chapters;

  int get encodedSize => utf8.encode(jsonEncode(toJson())).length;

  Future<bool> occupied(String directory) async {
    final path = p.join(directory, name);
    return await _type(path) != FileSystemEntityType.notFound ||
        await _type('$path$mangaTagSidecarSuffix') !=
            FileSystemEntityType.notFound;
  }

  static Future<BatchCopyItem> prepare(
    EditorialSession session, {
    required String template,
    Map<EditorialField, String> fillMissing = const {},
  }) async {
    final entry = session.initialEntry;
    final fields = session.displayedFields;
    final additions = {
      for (final patch in fillMissing.entries)
        if (_missing(session, patch.key))
          patch.key: ?normalizeEditorialValue(patch.key, patch.value),
    };
    final content = session.history.current;
    if (entry.document.format != DocumentFormat.cbz &&
        !content.overridesChapters &&
        !additions.keys.any(session.writesNativeField) &&
        session.nativeFields(content).isEmpty) {
      throw StateError(tr('导出需要本机文件和已核对的目录或可写资料。'));
    }
    final name = batchCopyName(template, {
      'series': fields[EditorialField.seriesTitle],
      'title': fields[EditorialField.title],
      'volume': fields[EditorialField.number],
      'edition': fields[EditorialField.edition],
      'author':
          additions[EditorialField.writer] ?? fields[EditorialField.writer],
      'publisher':
          additions[EditorialField.publisher] ??
          fields[EditorialField.publisher] ??
          entry.editionPublisher,
      'isbn': fields[EditorialField.isbn],
      'filename': p.basenameWithoutExtension(
        entry.document.originalFilename ??
            entry.originLocations.firstOrNull ??
            session.localPath!,
      ),
    }, entry.document.format.name);
    final resolver = EditorialPageResolver(session.document.documentPages);
    EditorialChapter resolve(EditorialChapter chapter) {
      final index = resolver.resolve(chapter);
      if (index == null) throw StateError(tr('目录起始页已变化，请重新核对。'));
      final page = session.document.pageAt(index);
      return chapter.copyWith(
        pageIndex: index,
        pageId: page.id.value,
        resource: page.sourceName,
      );
    }

    return BatchCopyItem._(
      session.id,
      name,
      (await _snapshot(session)).identity,
      Map.unmodifiable(additions),
      content.overridesChapters
          ? List.unmodifiable(content.chapters.map(resolve))
          : null,
    );
  }

  Map<String, Object> toJson() => {
    'id': id.value,
    'name': name,
    'identity': identity,
    'fill': {
      for (final field in additions.entries) field.key.name: field.value,
    },
    if (chapters != null)
      'chapters': [for (final chapter in chapters!) chapter.toJson()],
  };

  factory BatchCopyItem._fromJson(Map<String, dynamic> data) {
    final id = data['id'] as String;
    if (id.isEmpty) throw FormatException(tr('整理计划无效。'));
    final additions = {
      for (final item in (data['fill'] as Map<String, dynamic>).entries)
        EditorialField.values.byName(item.key): item.value as String,
    };
    return BatchCopyItem._(
      DocumentId(id),
      data['name'] as String,
      data['identity'] as String,
      Map.unmodifiable(additions),
      data.containsKey('chapters')
          ? EditorialContent(
              overridesChapters: true,
              chapters: (data['chapters'] as List).map(
                EditorialChapter.fromJson,
              ),
            ).chapters
          : null,
    );
  }

  void _stage(EditorialSession session) {
    for (final item in additions.entries) {
      if (!_missing(session, item.key) ||
          normalizeEditorialValue(item.key, item.value) != item.value) {
        throw StateError(tr('待补全字段已变化，请重新打开并核对。'));
      }
      session.setField(item.key, item.value);
    }
    if (chapters case final rows?) {
      final resolver = EditorialPageResolver(session.document.documentPages);
      for (final row in rows) {
        if (row.pageId == null ||
            resolver.resolve(row) != row.pageIndex ||
            session.document.pageAt(row.pageIndex).id.value != row.pageId) {
          throw StateError(tr('目录起始页已变化，请重新核对。'));
        }
      }
      session.replaceChapters(rows);
    }
  }
}

typedef _Pair = ({String book, String companion});
typedef BatchCopyResult = ({BatchCopyItem item, bool skipped, String? error});

/// Read back both files, never trust an output name or a journal alone.
Future<_Pair> _verifyPair(EditorialSession session, String path) async {
  if (await _type(path) != FileSystemEntityType.file) {
    throw StateError(tr('未能确认新文件和侧车已写入。'));
  }
  final bytes = await _bytes(
    '$path$mangaTagSidecarSuffix',
    mangaTagSidecarMaxBytes,
  );
  final book = await session.native.fileDigest(path);
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map ||
      data['version'] != 1 ||
      data['format'] != session.initialEntry.document.format.name ||
      data['sha256'] != book) {
    throw StateError(tr('成品与侧车不匹配，已保留现有文件。'));
  }
  return (book: book, companion: sha256.convert(bytes).toString());
}

final class BatchCopyPlan {
  BatchCopyPlan(this.template, Iterable<BatchCopyItem> rows)
    : items = List.unmodifiable(rows) {
    checkBatchNameTemplate(template);
    if (items.isEmpty || items.length > 1024) {
      throw FormatException(tr('每份整理计划请选择 1 至 1024 卷。'));
    }
    if (items.map((i) => i.id).toSet().length != items.length ||
        items.map((i) => unicode.nfc(i.name.toLowerCase())).toSet().length !=
            items.length) {
      throw FormatException(tr('计划中有重复卷册或同名文件，请调整选择或命名模板。'));
    }
    if (utf8.encode(_json).length > batchPlanByteLimit) {
      throw FormatException(tr('文件过大，请分批整理。'));
    }
  }

  final String template;
  final List<BatchCopyItem> items;
  late final String _json = jsonEncode({
    'kind': 'manjian-copy-plan',
    'version': 1,
    'template': template,
    'volumes': [for (final item in items) item.toJson()],
  });
  late final String _key = sha256.convert(utf8.encode(_json)).toString();
  String get fileName => 'manjian-${_key.substring(0, 16)}.plan.json';
  static final _filePattern = RegExp(r'^manjian-[a-f0-9]{16}\.plan\.json$');

  static Future<List<String>> available(String directory) async => [
    await for (final entity in Directory(directory).list(followLinks: false))
      if (entity is File && _filePattern.hasMatch(p.basename(entity.path)))
        p.basename(entity.path),
  ];

  static Future<BatchCopyPlan> load(
    String directory,
    String fileName,
    Set<DocumentId> selected,
  ) async {
    if (!_filePattern.hasMatch(fileName)) throw FormatException(tr('整理计划无效。'));
    final text = await _read(p.join(directory, fileName), batchPlanByteLimit);
    try {
      final data = jsonDecode(text) as Map<String, dynamic>;
      final volumes = data['volumes'] as List;
      if (volumes.length > 1024) {
        throw FormatException(tr('每份整理计划请选择 1 至 1024 卷。'));
      }
      final plan = BatchCopyPlan(
        data['template'] as String,
        volumes.map((e) => BatchCopyItem._fromJson(e as Map<String, dynamic>)),
      );
      if (plan.fileName != fileName || plan._json != text) {
        throw FormatException(tr('整理计划已改变，请重新预览。'));
      }
      if (!selected.containsAll(plan.items.map((i) => i.id))) {
        throw StateError(tr('请先选中计划中的全部卷册。'));
      }
      return plan;
    } on TypeError {
      throw FormatException(tr('整理计划无效。'));
    } on ArgumentError {
      throw FormatException(tr('整理计划无效。'));
    }
  }

  Future<void> save(String directory) async {
    final path = p.join(directory, fileName);
    if (await _type(path) == FileSystemEntityType.notFound) {
      final temp = await Directory(directory).createTemp('.manjian-plan-');
      try {
        final pending = await File(
          p.join(temp.path, 'plan.json'),
        ).writeAsString(_json, flush: true);
        // Reserve the final name only after a complete, flushed write.
        await File(path).create(exclusive: true);
        await pending.rename(path);
      } finally {
        await temp.delete(recursive: true);
      }
    }
    if (await _read(path, batchPlanByteLimit) != _json) {
      throw StateError(tr('整理计划已改变，请重新预览。'));
    }
  }

  Future<Map<int, Set<_Pair>>> _completed(String directory) async {
    final prior = <int, Set<_Pair>>{};
    await for (final entity in Directory(directory).list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is! File ||
          !name.startsWith('$fileName.') ||
          !name.endsWith('.jsonl')) {
        continue;
      }
      final text = utf8.decode(
        await _bytes(entity.path, 1024 * 1024),
        allowMalformed: true,
      );
      for (final line in const LineSplitter().convert(text)) {
        try {
          if (jsonDecode(line)
              case {
                'plan': String plan,
                'index': int index,
                'status': 'ok',
                'book': String book,
                'companion': String companion,
              }
              when plan == _key &&
                  index >= 0 &&
                  index < items.length &&
                  _hash.hasMatch(book) &&
                  _hash.hasMatch(companion)) {
            (prior[index] ??= {}).add((book: book, companion: companion));
          }
        } on FormatException {
          // A crash can leave a final, incomplete line. Never infer success.
        }
      }
    }
    return prior;
  }

  Stream<BatchCopyResult> run(
    String directory,
    BatchWithSession withSession, {
    bool Function()? stop,
  }) async* {
    await save(directory);
    final prior = await _completed(directory);
    // A fresh log for each run never appends to a user-supplied file or link.
    final log = await File(
      p.join(directory, '$fileName.${generateUuidV4()}.jsonl'),
    ).create(exclusive: true);
    final journal = await log.open(mode: FileMode.append);
    try {
      for (final (index, item) in items.indexed) {
        if (stop?.call() == true) break;
        final path = p.join(directory, item.name);
        _Pair? pair;
        String? failure;
        var phase = 'source';
        var skipped = false;
        try {
          await withSession(item.id, (session) async {
            final snapshot = await _snapshot(session);
            if (session.id != item.id ||
                snapshot.identity != item.identity ||
                p.extension(item.name) !=
                    '.${session.initialEntry.document.format.name}') {
              throw StateError(tr('文件、侧车或书库资料已变化，请重新预览。'));
            }
            item._stage(session);
            if (await item.occupied(directory)) {
              phase = 'existing';
              final existing = prior[index] == null
                  ? null
                  : await _verifyPair(session, path);
              if (existing == null ||
                  !prior[index]!.contains(existing) ||
                  !snapshot.unchanged()) {
                throw StateError(tr('同名成品已存在或已改变，未覆盖。'));
              }
              skipped = true;
              pair = existing;
              return;
            }
            phase = 'publish';
            final output = await session.publishCopyPair(
              directory,
              name: item.name,
              isCurrent: snapshot.unchanged,
            );
            phase = 'verify';
            if (!p.equals(output, path)) throw StateError(tr('未能确认新文件和侧车已写入。'));
            pair = await _verifyPair(session, output);
          });
          if (pair == null) throw StateError(tr('未能确认新文件和侧车已写入。'));
        } catch (error) {
          failure = batchCopyError(error);
        }
        await journal.writeString(
          '${jsonEncode({
            'plan': _key,
            'index': index,
            'name': item.name,
            'time': DateTime.now().toUtc().toIso8601String(),
            if (failure != null) 'phase': phase,
            'status': failure != null
                ? 'failed'
                : skipped
                ? 'skipped'
                : 'ok',
            if (pair != null) ...{'book': pair!.book, 'companion': pair!.companion},
          })}\n',
        );
        await journal.flush();
        yield (item: item, skipped: skipped, error: failure);
      }
    } finally {
      await journal.close();
    }
  }
}

String batchCopyError(Object error) => switch (error) {
  StateError() => error.message,
  FormatException() => error.message,
  FileSystemException() => tr('请检查文件位置、同名文件和读写权限。'),
  _ => tr('导出失败，请检查文件后重试。'),
};
