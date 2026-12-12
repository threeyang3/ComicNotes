import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_html_export_service.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late Annotation note;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-html-test-');
    addTearDown(() => root.delete(recursive: true));
    note = Annotation(
      id: 'note-1',
      documentId: 'doc-1',
      pageId: 'page-1',
      pageIndex: 4,
      kind: AnnotationKind.region,
      region: NormalizedRect(.25, 0, .75, 1),
      body: '<script>alert("unsafe")</script>\n下一行 **保留原文**',
      tags: ['<构图>', '表情'],
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026, 11, 2),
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
    'single offline HTML embeds the crop, escapes text, and retains source IDs',
    () async {
      final result = await NoteHtmlExportService(resolveImage: image).export(
        destination: root.path,
        title: '../漫画 <随记>',
        annotations: [note],
        sourceTitles: {'doc-1': '作品 <第一卷> & "版本"'},
      );
      final directory = Directory(result.directory);
      final files = directory.listSync();
      expect(files, hasLength(1));
      expect(files.single.path, result.htmlPath);
      expect(result.annotationCount, 1);
      final html = File(result.htmlPath).readAsStringSync();
      final encoded = RegExp(
        r'<img src="data:image/png;base64,([^"]+)"',
      ).firstMatch(html)!.group(1)!;
      final pixels = img.decodePng(base64Decode(encoded))!;
      expect([pixels.width, pixels.height], [50, 80]);
      expect(
        html,
        contains(
          '&lt;script&gt;alert(&quot;unsafe&quot;)&lt;/script&gt;\n下一行 **保留原文**',
        ),
      );
      expect(html, isNot(contains('<script>')));
      expect(html, contains('<li>&lt;构图&gt;</li>'));
      expect(html, contains('作品 &lt;第一卷&gt; &amp; &quot;版本&quot;'));
      expect(html, contains('data-annotation-id="note-1"'));
      expect(html, contains('<dt>文档 ID</dt><dd>doc-1</dd>'));
      expect(html, contains('<dt>页面 ID</dt><dd>page-1</dd>'));
      expect(html, contains('<dt>页面</dt><dd>第 5 页</dd>'));
      expect(html, isNot(contains('venera://')));
      final sourceLink = NoteSourceLink.parse(
        RegExp(
          r'<a href="([^"]+)">回到原作</a>',
        ).firstMatch(html)!.group(1)!.replaceAll('&amp;', '&'),
      );
      expect(sourceLink.documentId, note.documentId);
      expect(sourceLink.annotationId, note.id);
      expect(sourceLink.pageId, note.pageId);
      expect(html, contains("default-src 'none'"));
      expect(result.warnings, isEmpty);
    },
  );

  test('large embedded PNGs round-trip across Base64 chunks', () async {
    final pixels = img.Image(width: 257, height: 303);
    final random = Random(17);
    for (final pixel in pixels) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }
    final saved = ResolvedAnnotationImage(
      bytes: img.encodePng(pixels),
      quality: AnnotationImageQuality.original,
      alreadyCropped: true,
    );
    final result = await NoteHtmlExportService(
      resolveImage: (_) async => saved,
    ).export(destination: root.path, title: 'Notes', annotations: [note]);
    final html = await File(result.htmlPath).readAsString();
    final encoded = RegExp(
      r'data:image/png;base64,([^"]+)',
    ).firstMatch(html)![1]!;
    expect(encoded.length, greaterThan(2 * 128 * 1024));
    final decoded = img.decodePng(base64Decode(encoded))!;
    expect(decoded.getBytes(), pixels.getBytes());
    expect(html, endsWith('</main></body></html>\n'));
  });

  test(
    'independent title and manual review status are escaped and exported',
    () async {
      final titled = Annotation.fromJson({
        ...note.toJson(),
        'title': '<雨夜> & "告别"',
        'reviewStatus': 'organized',
      });
      final result = await NoteHtmlExportService(
        resolveImage: image,
      ).export(destination: root.path, title: '随记', annotations: [titled]);
      final html = File(result.htmlPath).readAsStringSync();
      expect(html, contains('<h2>&lt;雨夜&gt; &amp; &quot;告别&quot;</h2>'));
      expect(html, contains('<dt>整理状态</dt><dd>已整理</dd>'));
    },
  );

  test(
    'already cropped images keep full dimensions and bookmarks do not resolve images',
    () async {
      final bookmark = Annotation.fromJson({
        ...note.toJson(),
        'id': 'bookmark',
        'kind': 'bookmark',
        'body': '',
        'region': null,
      });
      final resolved = <String>[];
      final result =
          await NoteHtmlExportService(
            resolveImage: (note) async {
              resolved.add(note.id.value);
              return ResolvedAnnotationImage(
                bytes: Uint8List.fromList(
                  img.encodePng(img.Image(width: 50, height: 80)),
                ),
                alreadyCropped: true,
                quality: AnnotationImageQuality.displayCache,
                warning: 'PDF <页面>渲染',
                provenance: {'pageIndex': 8},
              );
            },
          ).export(
            destination: root.path,
            title: '随记',
            annotations: [note, bookmark],
          );
      final html = File(result.htmlPath).readAsStringSync();
      final images = RegExp(r'data:image/png;base64,([^"]+)').allMatches(html);
      expect(images, hasLength(1));
      final pixels = img.decodePng(base64Decode(images.single.group(1)!))!;
      expect([pixels.width, pixels.height], [50, 80]);
      expect(resolved, ['note-1']);
      expect(html, contains('<h2>页面书签</h2>'));
      expect(html, contains('<dt>页面</dt><dd>第 9 页</dd>'));
      expect(html, contains('PDF &lt;页面&gt;渲染'));
      expect(result.warnings, ['PDF <页面>渲染']);
      expect(result.annotationCount, 2);
    },
  );

  test(
    'cancellation after resolving an image removes the entire staged snapshot',
    () async {
      var cancelled = false;
      final service = NoteHtmlExportService(
        resolveImage: (note) async {
          final result = await image(note);
          cancelled = true;
          return result;
        },
      );
      await expectLater(
        service.export(
          destination: root.path,
          title: '随记',
          annotations: [note],
          isCancelled: () => cancelled,
        ),
        throwsA(isA<AnnotationExportCancelled>()),
      );
      expect(root.listSync(), isEmpty);
    },
  );

  test('source failure leaves existing files and no partial HTML', () async {
    final keep = File('${root.path}/keep.html')..writeAsStringSync('unchanged');
    final service = NoteHtmlExportService(
      resolveImage: (_) async => throw StateError('offline'),
    );
    await expectLater(
      service.export(destination: root.path, title: '随记', annotations: [note]),
      throwsStateError,
    );
    expect(keep.readAsStringSync(), 'unchanged');
    expect(root.listSync().map((e) => p.normalize(e.path)), [
      p.normalize(keep.path),
    ]);
  });

  test(
    'repeated exports are separate snapshots and a name collision cannot overwrite',
    () async {
      final service = NoteHtmlExportService(resolveImage: image);
      final first = await service.export(
        destination: root.path,
        title: '随记',
        annotations: [note],
      );
      final second = await service.export(
        destination: root.path,
        title: '随记',
        annotations: [note],
      );
      expect(first.directory, isNot(second.directory));
      final fixed = NoteHtmlExportService(
        resolveImage: image,
        newId: () => 'fixed',
      );
      final fixedResult = await fixed.export(
        destination: root.path,
        title: '随记',
        annotations: [note],
      );
      final before = File(fixedResult.htmlPath).readAsBytesSync();
      await expectLater(
        fixed.export(destination: root.path, title: '随记', annotations: [note]),
        throwsA(isA<FileSystemException>()),
      );
      expect(File(fixedResult.htmlPath).readAsBytesSync(), before);
      expect(root.listSync(), hasLength(3));
    },
  );
}
