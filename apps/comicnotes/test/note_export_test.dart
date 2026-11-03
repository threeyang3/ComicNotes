import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';

void main() {
  late Directory root;
  late Annotation note;
  setUp(() {
    root = Directory.systemTemp.createTempSync('manjian-export-test-');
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
  tearDown(() => root.deleteSync(recursive: true));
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
}
