import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/eagle_export_service.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:integration_test/integration_test.dart';

/// Manual, explicitly authorized acceptance against whichever Eagle library is
/// currently open. Leaves one clearly tagged synthetic image for inspection.
/// No daily Manjian catalog, library path, or folder ID is used or persisted.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('real Eagle receives a durable crop and skips a repeated import', (
    tester,
  ) async {
    expect(
      const bool.fromEnvironment('EAGLE_REAL_TEST'),
      isTrue,
      reason:
          'This writes one synthetic item to the currently open Eagle library. Run only with explicit authorization and --dart-define=EAGLE_REAL_TEST=true.',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('漫笺 → Eagle 实机导入验收'))),
      ),
    );

    final root = await Directory.systemTemp.createTemp('manjian-eagle-live-');
    addTearDown(() => root.delete(recursive: true));
    final runId = generateUuidV4();
    final now = DateTime.now().toUtc();
    final note = Annotation(
      id: 'eagle-smoke-$runId',
      documentId: 'eagle-smoke-document-$runId',
      pageId: 'eagle-smoke-stable-page',
      publicationId: 'eagle-smoke-volume',
      pageIndex: 1,
      kind: AnnotationKind.region,
      region: NormalizedRect(.1, .125, .9, .875),
      body: '这是漫笺到 Eagle 的实机导入验收素材，可删除。\n检查完整裁图、感想、标签、出处和重复导入。',
      tags: ['漫笺导入验收', '构图'],
      createdAt: now,
      updatedAt: now,
    );
    final sourceTitle = '漫笺 Eagle 导入验收 ${runId.substring(0, 8)} · 测试卷';
    debugPrint('EAGLE_SMOKE_NOTE=${note.id.value}');

    final pixels = image.Image(width: 1000, height: 800);
    image.fill(pixels, color: image.ColorRgb8(27, 53, 89));
    image.fillRect(
      pixels,
      x1: 100,
      y1: 100,
      x2: 899,
      y2: 699,
      color: image.ColorRgb8(49, 98, 156),
    );
    image.fillRect(
      pixels,
      x1: 100,
      y1: 560,
      x2: 899,
      y2: 699,
      color: image.ColorRgb8(223, 170, 64),
    );
    image.drawString(
      pixels,
      'MANJIAN -> EAGLE',
      font: image.arial48,
      x: 150,
      y: 200,
      color: image.ColorRgb8(255, 255, 255),
    );
    image.drawString(
      pixels,
      'LIVE IMPORT ACCEPTANCE',
      font: image.arial24,
      x: 150,
      y: 300,
      color: image.ColorRgb8(255, 255, 255),
    );
    image.drawString(
      pixels,
      runId,
      font: image.arial24,
      x: 150,
      y: 390,
      color: image.ColorRgb8(255, 255, 255),
    );
    final attachments = NoteAttachments('${root.path}/attachments');
    await attachments.save(
      note,
      ResolvedAnnotationImage(
        bytes: Uint8List.fromList(image.encodePng(pixels)),
        quality: AnnotationImageQuality.original,
        provenance: {'pageIndex': 1},
      ),
    );
    // Reopen the durable attachment; the original source is no longer needed.
    final reopened = NoteAttachments(attachments.directory);
    final service = EagleExportService(
      resolveImage: (note) async => (await reopened.read(note))!,
    );
    addTearDown(service.close);
    final target = await service.connect();
    expect(target.libraryName, isNotEmpty);
    final first = await service.export(
      annotations: [note],
      target: target,
      sourceTitles: {note.documentId.value: sourceTitle},
    );
    debugPrint(
      'EAGLE_SMOKE_FIRST=${jsonEncode({'imported': first.imported, 'alreadyPresent': first.alreadyPresent, 'remaining': first.remaining, 'failures': first.failures.map((failure) => failure.message).toList()})}',
    );
    expect(first.complete, isTrue);
    expect(first.imported, 1);
    expect(first.failures, isEmpty);

    final http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => http.close(force: true));
    Future<dynamic> get(String path, Map<String, String> query) async {
      final request = await http.getUrl(
        Uri.http('127.0.0.1:41595', path, query),
      );
      final response = await request.close();
      expect(response.statusCode, HttpStatus.ok);
      final value = jsonDecode(await utf8.decoder.bind(response).join()) as Map;
      expect(value['status'], 'success');
      return value['data'];
    }

    Future<List<Map<String, dynamic>>> matches() async {
      final items = await get('/api/item/list', {
        'ext': 'png',
        'tags': '漫笺导入验收',
        'limit': '200',
      });
      return (items as List)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .where(
            (item) =>
                item['isDeleted'] != true &&
                (item['annotation'] as String? ?? '').contains(note.id.value),
          )
          .toList();
    }

    var imported = await matches();
    for (var attempt = 0; imported.isEmpty && attempt < 10; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      imported = await matches();
    }
    expect(imported, hasLength(1));
    final item = Map<String, dynamic>.from(
      await get('/api/item/info', {'id': imported.single['id'] as String})
          as Map,
    );
    expect(item['width'], 800);
    expect(item['height'], 600);
    expect(item['tags'], containsAll(note.tags));
    expect(item['annotation'], contains(note.body));
    expect(item['annotation'], contains(sourceTitle));
    expect(item['annotation'], contains('第 2 页'));
    expect(item['annotation'], contains(note.documentId.value));
    expect(item['annotation'], contains(note.pageId.value));
    expect(item['annotation'], contains('[manjian-note:'));
    final sourceLink = NoteSourceLink.parse(item['url'] as String);
    expect(sourceLink.documentId, note.documentId);
    expect(sourceLink.pageId, note.pageId);
    expect(sourceLink.annotationId, note.id);
    expect(item['annotation'], contains(sourceLink.uri.toString()));

    // A new operation reconnects instead of remembering a library/folder.
    final repeatService = EagleExportService(
      resolveImage: (_) async =>
          throw StateError('duplicate must not reread its image'),
    );
    addTearDown(repeatService.close);
    final current = await repeatService.connect();
    final second = await repeatService.export(
      annotations: [note],
      target: current,
      sourceTitles: {note.documentId.value: sourceTitle},
    );
    expect(second.complete, isTrue);
    expect(second.imported, 0);
    expect(second.alreadyPresent, 1);
    expect(await matches(), hasLength(1));
    final reread =
        await get('/api/item/info', {'id': item['id'] as String}) as Map;
    expect(reread['annotation'], item['annotation']);
    expect(reread['tags'], item['tags']);
    debugPrint(
      'EAGLE_SMOKE_RESULT=${jsonEncode({'libraryName': current.libraryName, 'itemId': item['id'], 'name': item['name'], 'width': item['width'], 'height': item['height'], 'tags': item['tags'], 'firstImported': first.imported, 'repeatImported': second.imported, 'repeatSkipped': second.alreadyPresent, 'noteId': note.id.value, 'sourceUrl': item['url']})}',
    );
  });
}
