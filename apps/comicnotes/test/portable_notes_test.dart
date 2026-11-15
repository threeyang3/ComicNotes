import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/notes/portable_notes.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

void main() {
  late _Folder folder;
  late NoteAttachments attachments;
  late PortableNotesWriter writer;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('portable-note-test.');
    addTearDown(() => root.delete(recursive: true));
    folder = _Folder();
    attachments = NoteAttachments(root.path);
    writer = PortableNotesWriter(
      folder: folder,
      attachments: attachments,
      replaceIfMatches: folder.replaceIfMatches,
    );
  });

  test(
    'writes stable Obsidian Markdown and exact persistent capture PNG',
    () async {
      final note = _note(kind: AnnotationKind.region);
      final png = image.encodePng(image.Image(width: 9, height: 6));
      await attachments.restoreExact(
        note,
        ResolvedAnnotationImage(
          bytes: png,
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
          provenance: {
            'fingerprint': 'captured',
            'pageIndex': 3,
            'format': 'cbz',
            'path': '/private/user/original.cbz',
          },
        ),
      );
      final result = await writer.write(
        note,
        edition: '繁体纸本版',
        fingerprint: 'other current version',
      );
      expect(result.status, PortableNoteWriteStatus.created);
      final digest = sha256.convert(png).toString();
      final markdown = folder.contents(result.markdownPath);
      expect(markdown, startsWith('---\n'));
      expect(markdown, contains('title: "海风与 \\"桥\\""'));
      expect(markdown, contains('tags: ["临时","阅读/风景"]'));
      expect(markdown, contains('manjian_note_id: "note/with:separator"'));
      expect(markdown, contains('manjian_edition: "繁体纸本版"'));
      expect(markdown, contains('manjian_fingerprint: "captured"'));
      expect(markdown, contains('manjian_page_index: 3'));
      expect(markdown, contains('manjian_region: [0.1,0.2,0.6,0.8]'));
      expect(markdown, contains('![选区截图](assets/$digest.png)'));
      expect(markdown, isNot(contains('/private/user/original.cbz')));
      final sourceLink = NoteSourceLink.fromAnnotation(note).uri.toString();
      expect(markdown, contains('[回到原作](<$sourceLink>)'));
      expect(folder.files[['漫笺笔记', 'assets', '$digest.png'].join('/')], png);
      expect(
        (await writer.write(
          note,
          edition: '繁体纸本版',
          fingerprint: 'other current version',
        )).status,
        PortableNoteWriteStatus.unchanged,
      );
      expect(folder.files.keys, hasLength(2));
    },
  );

  test(
    'supports text-only page notes and rejects older and divergent revisions',
    () async {
      final initial = await writer.write(_note());
      expect(initial.status, PortableNoteWriteStatus.created);
      final text = folder.contents(initial.markdownPath);
      expect(text, contains('第一版正文'));
      expect(text, isNot(contains('assets/')));
      final updated = await writer.write(_note(revision: 1, body: '第二版正文'));
      expect(updated.status, PortableNoteWriteStatus.updated);
      expect(updated.markdownPath, initial.markdownPath);
      expect(
        (await writer.write(_note())).status,
        PortableNoteWriteStatus.superseded,
      );
      expect(
        (await writer.write(_note(revision: 1, body: '同一时间的冲突正文'))).status,
        PortableNoteWriteStatus.superseded,
      );
      expect(folder.contents(initial.markdownPath), contains('第二版正文'));
    },
  );

  test(
    'retains original files after Obsidian edits and compare/write races',
    () async {
      final initial = await writer.write(_note());
      var raceCalls = 0;
      final raceWriter = PortableNotesWriter(
        folder: folder,
        attachments: attachments,
        replaceIfMatches: (path, expected, replacement) async {
          raceCalls++;
          folder.files[path.join('/')] = Uint8List.fromList(
            utf8.encode('${utf8.decode(expected)}\n Obsidian 外部补充\n'),
          );
          return folder.replaceIfMatches(path, expected, replacement);
        },
      );
      final result = await raceWriter.write(_note(revision: 1, body: '待更新的正文'));
      expect(raceCalls, 1);
      expect(result.status, PortableNoteWriteStatus.externalChange);
      final actual = folder.contents(initial.markdownPath);
      expect(actual, contains('第一版正文'));
      expect(actual, contains('Obsidian 外部补充'));
      expect(actual, isNot(contains('待更新的正文')));
      expect(
        (await writer.write(_note(revision: 2))).status,
        PortableNoteWriteStatus.externalChange,
      );
      expect(folder.contents(initial.markdownPath), actual);
    },
  );

  test(
    'waits for a synced crop and safely retries a publication interruption',
    () async {
      final note = _note(kind: AnnotationKind.region);
      final pending = await writer.write(note);
      expect(pending.status, PortableNoteWriteStatus.awaitingAttachment);
      expect(folder.files, isEmpty);
      final png = image.encodePng(image.Image(width: 9, height: 6));
      await attachments.restoreExact(
        note,
        ResolvedAnnotationImage(
          bytes: png,
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
        ),
      );
      folder.interruptMarkdownCreation = true;
      await expectLater(writer.write(note), throwsStateError);
      expect(folder.files.keys.single, endsWith('.png'));
      expect(folder.files.values.single, png);
      expect(
        (await writer.write(note)).status,
        PortableNoteWriteStatus.created,
      );
      expect(folder.files.keys, hasLength(2));
      expect(folder.contents(pending.markdownPath), contains('第一版正文'));
    },
  );

  test(
    'preserves files for deleted notes and protects receipt metadata',
    () async {
      final initial = await writer.write(_note());
      final path = initial.markdownPath.join('/');
      final original = folder.contents(initial.markdownPath);
      expect(
        (await writer.write(_note(deleted: true, revision: 1))).status,
        PortableNoteWriteStatus.deletedPreserved,
      );
      expect(folder.contents(initial.markdownPath), original);

      final tampered = original.replaceFirstMapped(
        RegExp(r'(manjian:portable-note:v1:[a-f0-9]{64}:)[0-9]+:'),
        (match) => '${match[1]}1:',
      );
      expect(tampered, isNot(original));
      folder.files[path] = Uint8List.fromList(utf8.encode(tampered));
      expect(
        (await writer.write(_note(revision: 2))).status,
        PortableNoteWriteStatus.externalChange,
      );
      expect(folder.contents(initial.markdownPath), tampered);
    },
  );

  test(
    'keeps source information when another device has less metadata',
    () async {
      final initial = await writer.write(_note(), edition: '日版');
      final bytes = folder.contents(initial.markdownPath);
      expect(
        (await writer.write(_note())).status,
        PortableNoteWriteStatus.superseded,
      );
      expect(folder.contents(initial.markdownPath), bytes);
    },
  );
}

Annotation _note({
  AnnotationKind kind = AnnotationKind.pageNote,
  String body = '第一版正文',
  int revision = 0,
  bool deleted = false,
}) {
  final created = DateTime.utc(2026, 11, 16, 8);
  final updated = created.add(Duration(minutes: revision));
  return Annotation(
    id: 'note/with:separator',
    documentId: 'document-1',
    publicationId: 'publication-1',
    pageId: 'page-4',
    pageIndex: 3,
    kind: kind,
    region: kind == AnnotationKind.region
        ? NormalizedRect(.1, .2, .6, .8)
        : null,
    title: '海风与 "桥"',
    body: body,
    tags: ['阅读/风景', '临时'],
    source: const AnnotationSourceSnapshot(
      seriesTitle: '海风档案',
      publicationTitle: '第一册',
    ),
    createdAt: created,
    updatedAt: updated,
    deletedAt: deleted ? updated : null,
  );
}

final class _Folder implements SyncFolderAccess {
  final files = <String, Uint8List>{};
  final directories = <String>{''};
  bool interruptMarkdownCreation = false;

  String contents(List<String> path) => utf8.decode(files[path.join('/')]!);

  @override
  Future<List<SyncFolderEntry>?> list(List<String> path) async {
    final parent = path.join('/');
    if (!directories.contains(parent)) return null;
    final prefix = parent.isEmpty ? '' : '$parent/';
    String? direct(String path) {
      if (!path.startsWith(prefix)) return null;
      final name = path.substring(prefix.length);
      return name.isNotEmpty && !name.contains('/') ? name : null;
    }

    return [
      for (final directory in directories)
        if (direct(directory) case final name?)
          SyncFolderEntry(name, directory: true),
      for (final entry in files.entries)
        if (direct(entry.key) case final name?)
          SyncFolderEntry(name, directory: false, size: entry.value.length),
    ];
  }

  @override
  Future<Uint8List?> read(List<String> path, {required int maxBytes}) async {
    final value = files[path.join('/')];
    if (value == null) return null;
    if (value.length > maxBytes) throw const FormatException('too large');
    return Uint8List.fromList(value);
  }

  @override
  Future<bool> createDirectory(List<String> path) async {
    assert(directories.contains(path.take(path.length - 1).join('/')));
    return directories.add(path.join('/'));
  }

  @override
  Future<bool> write(
    List<String> path,
    Uint8List bytes, {
    required bool createOnly,
  }) async {
    assert(directories.contains(path.take(path.length - 1).join('/')));
    final key = path.join('/');
    if (createOnly && files.containsKey(key)) return false;
    if (interruptMarkdownCreation && key.endsWith('.md')) {
      interruptMarkdownCreation = false;
      throw StateError('interrupted before Markdown commit');
    }
    files[key] = Uint8List.fromList(bytes);
    return true;
  }

  Future<bool> replaceIfMatches(
    List<String> path,
    Uint8List expected,
    Uint8List replacement,
  ) async {
    final key = path.join('/');
    final actual = files[key];
    if (actual == null || actual.length != expected.length) return false;
    for (var index = 0; index < actual.length; index++) {
      if (actual[index] != expected[index]) return false;
    }
    files[key] = Uint8List.fromList(replacement);
    return true;
  }

  @override
  Future<bool> move(
    List<String> from,
    List<String> to, {
    required bool overwrite,
  }) => throw UnsupportedError('portable notes do not use move');

  @override
  Future<bool> delete(List<String> path) =>
      throw UnsupportedError('portable notes do not delete user files');
}
