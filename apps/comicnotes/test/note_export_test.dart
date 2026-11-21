import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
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
