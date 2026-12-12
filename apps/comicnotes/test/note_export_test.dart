import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/notes/portable_notes.dart';
import 'package:comicnotes/features/sync/portable_file_folder.dart';

void main() {
  late Directory root;
  late Annotation note;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-export-test-');
    addTearDown(() => root.delete(recursive: true));
    note = Annotation(
      id: 'note-1',
      documentId: 'doc-1',
      pageId: 'page-1',
      pageIndex: 0,
      kind: AnnotationKind.region,
      title: '雨夜 <告别>',
      reviewStatus: AnnotationReviewStatus.organized,
      body: '构图 **观察**',
      tags: ['构图'],
      region: NormalizedRect(.25, 0, .75, 1),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
  });
  Future<ResolvedAnnotationImage> image(Annotation _) async =>
      ResolvedAnnotationImage(
        bytes: Uint8List.fromList(
          img.encodePng(img.Image(width: 100, height: 80)),
        ),
        quality: AnnotationImageQuality.original,
      );
  test(
    'exports source crop, Markdown, stable metadata; repeated exports are distinct',
    () async {
      final service = AnnotationExportService(resolveImage: image);
      final first = await service.export(
        destination: root.path,
        title: '../漫笺',
        annotations: [note],
        sourceTitles: {'doc-1': '漫画 · 第一卷'},
      );
      final second = await service.export(
        destination: root.path,
        title: '../漫笺',
        annotations: [note],
      );
      expect(first.directory, isNot(second.directory));
      final pixels = img.decodePng(
        File('${first.directory}/assets/note-1.png').readAsBytesSync(),
      )!;
      expect(pixels.width, 50);
      expect(pixels.height, 80);
      final markdown = File(first.markdownPath).readAsStringSync();
      expect(markdown, contains('漫画 · 第一卷'));
      expect(markdown, contains('assets/note-1.png'));
      expect(markdown, contains('### 雨夜 \\<告别\\>'));
      expect(markdown, contains('整理状态：已整理'));
      final sourceLink = NoteSourceLink.parse(
        RegExp(r'\[回到原作\]\(<([^>]+)>\)').firstMatch(markdown)!.group(1)!,
      );
      expect(sourceLink.documentId, note.documentId);
      expect(sourceLink.annotationId, note.id);
      expect(sourceLink.pageId, note.pageId);
      expect(markdown, isNot(contains('venera://')));
      final manifest = jsonDecode(
        File('${first.directory}/manifest.json').readAsStringSync(),
      );
      expect(manifest['format'], 'manjian-notes-export');
      expect(manifest['annotations'][0]['pageId'], 'page-1');
      expect(manifest['assets']['note-1']['sha256'], hasLength(64));
      expect(
        manifest['sourceLinks']['note-1'],
        NoteSourceLink.fromAnnotation(note).uri.toString(),
      );
      expect(root.listSync(), hasLength(2));
    },
  );
  test('inline labels escape syntax and preserve Unicode and spacing', () {
    expect(
      escapeAnnotationMarkdownInline('🫧\n# [A_B] <`*> \\\r漫画'),
      r'🫧 \# \[A\_B\] \<\`\*\> \\ 漫画',
    );
    expect(annotationMarkdownBody(note, pageIndex: 0), contains('构图 **观察**'));
  });

  test('v2 hashes the exact published blocks and PNG bytes', () async {
    final bookmark = Annotation.fromJson({
      ...note.toJson(),
      'id': 'bookmark',
      'kind': 'bookmark',
      'region': null,
    });
    final notes = [note, bookmark];
    final titles = {'doc-1': '原始书名'};
    final service = AnnotationExportService(
      resolveImage: (item) async {
        expect(item.id, note.id);
        titles.clear();
        return ResolvedAnnotationImage(
          bytes: (await image(item)).bytes,
          quality: AnnotationImageQuality.displayCache,
          alreadyCropped: true,
          provenance: {'pageIndex': 8},
        );
      },
      newId: () => 'inspect',
    );
    final result = await service.export(
      destination: root.path,
      title: '摘录',
      annotations: notes,
      sourceTitles: titles,
    );
    final md = await File(result.markdownPath).readAsString();
    final manifest = jsonDecode(
      await File('${result.directory}/manifest.json').readAsString(),
    );
    expect(manifest['schemaVersion'], 2);
    expect(manifest['exportId'], 'inspect');
    expect(manifest['annotations'], [for (final item in notes) item.toJson()]);
    expect(md, contains('来源：原始书名'));
    expect(md, contains('第 9 张原图'));
    expect(manifest['assets'].keys, ['note-1']);
    final asset = manifest['assets']['note-1'];
    final png = await File(
      '${result.directory}/${asset['path']}',
    ).readAsBytes();
    expect(img.decodePng(png)!.width, 100);
    expect(asset['sha256'], sha256.convert(png).toString());
    expect(asset['quality'], 'displayCache');
    expect(asset['source'], {'pageIndex': 8});
    expect(result.warnings.single, asset['warning']);
    for (final item in notes) {
      final prefix = '<!-- comicnote:annotation:${item.id.value}:';
      final begin = md.indexOf('${prefix}start -->');
      final end = '${prefix}end -->\n';
      final block = md.substring(begin, md.indexOf(end, begin) + end.length);
      expect(
        manifest['managedBlockHashes'][item.id.value],
        sha256.convert(utf8.encode(block)).toString(),
      );
    }
  });

  test(
    'portable names do not hide or overwrite snapshots and images',
    () async {
      final stem = AnnotationExportService.filename;
      expect(stem('..'), '漫画笔记');
      expect(stem('  Nul.report... '), '_Nul.report');
      expect(stem('../私有/目录'), isNot(startsWith('.')));
      expect(stem('图' * 45 + '📖📖'), '图' * 45 + '📖');
      final notes = [
        for (final id in ['x', 'X', 'CON'])
          Annotation.fromJson({...note.toJson(), 'id': id}),
      ];
      final service = AnnotationExportService(resolveImage: image);
      final first = await service.export(
        destination: root.path,
        title: '../私有/目录',
        annotations: notes,
      );
      final files = await Directory(
        '${first.directory}/assets',
      ).list().toList();
      expect(
        files.map((file) => file.path.toLowerCase()).toSet(),
        hasLength(3),
      );
      final again = await service.exportIncrementally(
        destination: root.path,
        title: '随记',
        annotations: notes,
      );
      expect(again.alreadyPresent, 3);
      expect(again.added, isNull);
    },
  );

  test('a folder claimed while resolving an image is left alone', () async {
    final claimed = Directory('${root.path}/notes-fixed');
    final service = AnnotationExportService(
      newId: () => 'fixed',
      resolveImage: (item) async {
        await claimed.create();
        return image(item);
      },
    );
    await expectLater(
      service.export(
        destination: root.path,
        title: 'notes',
        annotations: [note],
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await claimed.list().isEmpty, isTrue);
    expect(await root.list().length, 1);
  });

  test('malformed or duplicate identities never reach the resolver', () async {
    final service = AnnotationExportService(
      resolveImage: (_) => fail('checked before resolving images'),
    );
    for (final batch in [
      [note, note],
      [
        Annotation.fromJson({...note.toJson(), 'id': '../outside'}),
      ],
    ]) {
      await expectLater(
        service.export(
          destination: root.path,
          title: 'notes',
          annotations: batch,
        ),
        throwsArgumentError,
      );
    }
    expect(await root.list().isEmpty, isTrue);
  });

  test('a fractional selection includes the last pixel', () async {
    final tiny = Annotation.fromJson({
      ...note.toJson(),
      'region': NormalizedRect(.99, .99, 1, 1).toJson(),
    });
    final page = img.Image(width: 4, height: 7)..setPixelRgb(3, 6, 82, 50, 90);
    final bytes = await cropAnnotationImage(
      tiny,
      ResolvedAnnotationImage(
        bytes: img.encodePng(page),
        quality: AnnotationImageQuality.original,
      ),
    );
    final excerpt = img.decodePng(bytes)!;
    expect([excerpt.width, excerpt.height], [1, 1]);
    expect(excerpt.getPixel(0, 0).r, 82);
  });

  test(
    'broken and animated sources cannot publish a partial snapshot',
    () async {
      final frames = img.Image(width: 10, height: 8);
      frames.addFrame().setPixelRgb(1, 2, 255, 0, 0);
      final broken = img.encodePng(img.Image(width: 3, height: 2));
      broken[latin1.decode(broken).indexOf('IDAT') + 4] ^= 1;
      for (final bytes in [
        Uint8List.fromList([3, 1, 4]),
        broken,
        img.encodeGif(frames),
      ]) {
        final service = AnnotationExportService(
          resolveImage: (_) async => ResolvedAnnotationImage(
            bytes: bytes,
            quality: AnnotationImageQuality.original,
          ),
        );
        await expectLater(
          service.export(
            destination: root.path,
            title: 'notes',
            annotations: [note],
          ),
          throwsFormatException,
        );
        expect(await root.list().isEmpty, isTrue);
      }
    },
  );

  test('cancel after resolving source leaves no half export', () async {
    var cancelled = false;
    final service = AnnotationExportService(
      resolveImage: (note) async {
        final result = await image(note);
        cancelled = true;
        return result;
      },
    );
    await expectLater(
      service.export(
        destination: root.path,
        title: 'Notes',
        annotations: [note],
        isCancelled: () => cancelled,
      ),
      throwsA(isA<AnnotationExportCancelled>()),
    );
    expect(root.listSync(), isEmpty);
  });
  test('unavailable source leaves existing destination files intact', () async {
    final existing = File('${root.path}/keep.md')..writeAsStringSync('keep');
    final service = AnnotationExportService(
      resolveImage: (_) async => throw StateError('offline'),
    );
    await expectLater(
      service.export(
        destination: root.path,
        title: 'Notes',
        annotations: [note],
      ),
      throwsStateError,
    );
    expect(existing.readAsStringSync(), 'keep');
    expect(root.listSync(), hasLength(1));
  });

  test('incremental export skips unrelated non-UTF8 manifests', () async {
    final unrelated = File('${root.path}/manifest.json');
    await unrelated.writeAsBytes([0xff, 0xfe]);
    final result = await AnnotationExportService(resolveImage: image)
        .exportIncrementally(
          destination: root.path,
          title: 'Notes',
          annotations: [note],
        );
    expect(result.added?.annotationCount, 1);
    expect(await unrelated.readAsBytes(), [0xff, 0xfe]);
  });

  test(
    'incremental export finds old snapshots and adds only new notes',
    () async {
      final first = await AnnotationExportService(
        resolveImage: image,
      ).export(destination: root.path, title: '漫笺笔记', annotations: [note]);
      final existing = File(first.markdownPath)
        ..writeAsStringSync('Obsidian 中改写后的正文');
      final existingAsset = File('${first.directory}/assets/note-1.png')
        ..writeAsBytesSync([1, 2, 3]);
      final newNote = Annotation.fromJson({...note.toJson(), 'id': 'note-2'});
      final service = AnnotationExportService(
        resolveImage: (annotation) async {
          expect(annotation.id, newNote.id, reason: 'Only new images are read');
          return image(annotation);
        },
      );
      final result = await service.exportIncrementally(
        destination: root.path,
        title: '漫笺笔记',
        annotations: [note, newNote],
      );
      expect(result.alreadyPresent, 1);
      expect(result.added?.annotationCount, 1);
      expect(
        File(result.added!.markdownPath).readAsStringSync(),
        contains('assets/note-2.png'),
      );
      expect(existing.readAsStringSync(), 'Obsidian 中改写后的正文');
      expect(existingAsset.readAsBytesSync(), [1, 2, 3]);

      final repeated = await service.exportIncrementally(
        destination: root.path,
        title: '漫笺笔记',
        annotations: [note, newNote],
      );
      expect(repeated.alreadyPresent, 2);
      expect(repeated.added, isNull);
      expect(root.listSync().whereType<Directory>(), hasLength(2));
    },
  );

  test(
    'incremental export retries a failed batch without duplicating notes',
    () async {
      final second = Annotation.fromJson({...note.toJson(), 'id': 'note-2'});
      final third = Annotation.fromJson({...note.toJson(), 'id': 'note-3'});
      final working = AnnotationExportService(resolveImage: image);
      await working.exportIncrementally(
        destination: root.path,
        title: 'Notes',
        annotations: [note],
      );
      final failing = AnnotationExportService(
        resolveImage: (annotation) async {
          if (annotation.id == third.id) {
            throw StateError('temporarily offline');
          }
          return image(annotation);
        },
      );
      await expectLater(
        failing.exportIncrementally(
          destination: root.path,
          title: 'Notes',
          annotations: [note, second, third],
        ),
        throwsStateError,
      );
      expect(root.listSync().whereType<Directory>(), hasLength(1));
      final retried = await working.exportIncrementally(
        destination: root.path,
        title: 'Notes',
        annotations: [note, second, third],
      );
      expect(retried.alreadyPresent, 1);
      expect(retried.added?.annotationCount, 2);
      expect(root.listSync().whereType<Directory>(), hasLength(2));
    },
  );

  for (final directory in [
    const <String>[],
    const ['漫笺笔记'],
  ]) {
    test(
      'incremental export recognizes portable notes at $directory',
      () async {
        final folder = PortableFileFolder(root.path);
        final writer = PortableNotesWriter(
          folder: folder,
          attachments: NoteAttachments(root.path),
          replaceIfMatches: folder.replaceIfMatches,
          directory: directory,
        );
        final portable = Annotation.fromJson({
          ...note.toJson(),
          'kind': 'pageNote',
          'region': null,
        });
        final previous = await writer.write(portable);
        expect(previous.status, PortableNoteWriteStatus.created);
        final file = File('${root.path}/${previous.markdownPath.join('/')}');
        final edited = '${await file.readAsString()}\n在 Obsidian 添加的正文\n'
            .replaceFirst(
              'manjian_note_id: "note-1"',
              'manjian_note_id: note-1',
            );
        await file.writeAsString(edited);

        final newNote = Annotation.fromJson({...note.toJson(), 'id': 'note-2'});
        await writer.write(
          Annotation.fromJson({
            ...portable.toJson(),
            'id': newNote.id.value,
            'documentId': 'another-document',
          }),
        );
        final service = AnnotationExportService(
          resolveImage: (annotation) async {
            expect(annotation.id, newNote.id);
            return image(annotation);
          },
        );
        final result = await service.exportIncrementally(
          destination: root.path,
          title: '漫笺笔记',
          annotations: [portable, newNote],
        );
        expect(result.alreadyPresent, 1);
        expect(result.added?.annotationCount, 1);
        expect(await file.readAsString(), edited);
      },
    );
  }

  test(
    'overlapping incremental exports cannot both publish the same note',
    () async {
      final started = Completer<void>();
      final resume = Completer<void>();
      final service = AnnotationExportService(
        resolveImage: (annotation) async {
          started.complete();
          await resume.future;
          return image(annotation);
        },
      );
      final first = service.exportIncrementally(
        destination: root.path,
        title: 'Notes',
        annotations: [note],
      );
      await started.future;
      final otherService = AnnotationExportService(resolveImage: image);
      final alias = Link('${root.path}/alias');
      try {
        if (Platform.isWindows) {
          final result = await Process.run(
            'powershell.exe',
            [
              '-NoProfile',
              '-NonInteractive',
              '-Command',
              r'$ErrorActionPreference = "Stop"; '
                  r'New-Item -ItemType Junction -Path $env:MANJIAN_TEST_EXPORT_ALIAS '
                  r'-Target $env:MANJIAN_TEST_EXPORT_DIRECTORY | Out-Null',
            ],
            environment: {
              'MANJIAN_TEST_EXPORT_ALIAS': alias.path,
              'MANJIAN_TEST_EXPORT_DIRECTORY': root.path,
            },
          );
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
        } else {
          await alias.create(root.path);
        }
        expect(await alias.exists(), isTrue);
        await expectLater(
          otherService.exportIncrementally(
            destination: alias.path,
            title: 'Notes',
            annotations: [note],
          ),
          throwsStateError,
        );
      } finally {
        resume.complete();
        try {
          await first;
        } finally {
          if (await alias.exists()) await alias.delete();
        }
      }
      final result = await otherService.exportIncrementally(
        destination: root.path,
        title: 'Notes',
        annotations: [note],
      );
      expect(result.added, isNull);
      expect(result.alreadyPresent, 1);
    },
  );
}
