import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/eagle_export_service.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

void main() {
  late _EagleServer server;
  late EagleExportService service;
  setUp(() async {
    server = await _EagleServer.start();
    service = EagleExportService(
      resolveImage: _resolveImage,
      client: EagleClient(
        baseUri: Uri.parse('http://127.0.0.1:${server.server.port}'),
      ),
    );
  });
  tearDown(() async {
    service.close();
    await server.server.close(force: true);
  });

  test(
    'imports the full source crop with tags, thoughts, source and chosen folder',
    () async {
      final target = await service.connect();
      expect(target.libraryName, 'Test Library');
      expect(target.folders.map((folder) => folder.path), ['漫画', '漫画 / 表情']);
      final result = await service.export(
        annotations: [_note('one')],
        target: target,
        folderId: 'child',
        sourceTitles: {'document': '作品 · 第一卷'},
      );
      expect(result.imported, 1);
      expect(result.complete, isTrue);
      final item = server.added.single;
      expect(item['name'], '作品 · 第一卷 · 第 5 页');
      expect(item['folderId'], 'child');
      expect(item['tags'], ['心动', '表情']);
      expect(item['annotation'], contains('想保留这个画面'));
      expect(item['annotation'], contains('文档 ID：document'));
      expect(item['annotation'], contains('页面 ID：stable-page'));
      expect(item['annotation'], contains('选区：'));
      expect(item['annotation'], contains('[manjian-note:'));
      expect(
        item['website'],
        isNull,
        reason: 'No non-functional external return URI is invented',
      );
      expect(server.dimensions.single, [50, 80]);
      expect(await File(item['path'] as String).exists(), isFalse);
    },
  );

  test(
    'repeated export skips stable IDs without overwriting external work',
    () async {
      final target = await service.connect();
      await service.export(annotations: [_note('one')], target: target);
      final eagleText = '${server.items.single['annotation']}\n在 Eagle 中人工整理';
      server.items.single['annotation'] = eagleText;
      server.items.single['tags'] = ['Eagle 标签'];
      final edited = Annotation.fromJson({
        ..._note('one').toJson(),
        'body': '应用中的新感想',
        'tags': ['新标签'],
      });
      final result = await service.export(
        annotations: [edited],
        target: target,
      );
      expect(result.imported, 0);
      expect(result.alreadyPresent, 1);
      expect(result.complete, isTrue);
      expect(server.added, hasLength(1));
      expect(server.items.single['annotation'], eagleText);
      expect(server.items.single['tags'], ['Eagle 标签']);
    },
  );

  test(
    'source failures and screenshot-free bookmarks are reported separately',
    () async {
      service.close();
      service = EagleExportService(
        client: EagleClient(
          baseUri: Uri.parse('http://127.0.0.1:${server.server.port}'),
        ),
        resolveImage: (note) async {
          if (note.id.value == 'bad') throw StateError('source offline');
          return _resolveImage(note);
        },
      );
      final target = await service.connect();
      final bookmark = Annotation.fromJson({
        ..._note('bookmark').toJson(),
        'kind': 'bookmark',
        'region': null,
      });
      final result = await service.export(
        annotations: [_note('bad'), bookmark, _note('good')],
        target: target,
      );
      expect(result.imported, 1);
      expect(result.skippedBookmarks, 1);
      expect(result.failures.single.annotationId, 'bad');
      expect(result.remaining, 0);
      expect(result.complete, isFalse);
      expect(server.added, hasLength(1));
    },
  );

  test(
    'API rejection stops further writes and reports partial progress',
    () async {
      server.failOnAdd = 2;
      final target = await service.connect();
      final result = await service.export(
        annotations: [_note('first'), _note('second'), _note('third')],
        target: target,
      );
      expect(result.imported, 1);
      expect(result.failures.single.annotationId, 'second');
      expect(result.remaining, 1);
      expect(result.complete, isFalse);
      expect(server.added, hasLength(2));
      expect(server.items, hasLength(1));
      for (final item in server.added) {
        expect(await File(item['path'] as String).exists(), isFalse);
      }
    },
  );

  test(
    'cancel finishes the active import and does not start later writes',
    () async {
      var cancelled = false;
      final target = await service.connect();
      final result = await service.export(
        annotations: [_note('first'), _note('second'), _note('third')],
        target: target,
        isCancelled: () => cancelled,
        onProgress: (done, total) {
          expect(total, 3);
          if (done == 1) cancelled = true;
        },
      );
      expect(result.imported, 1);
      expect(result.cancelled, isTrue);
      expect(result.remaining, 2);
      expect(server.added, hasLength(1));
    },
  );

  test(
    'switching the active library after selection prevents imports',
    () async {
      final target = await service.connect();
      server.libraryPath = '/tmp/Another.library';
      await expectLater(
        service.export(annotations: [_note('one')], target: target),
        throwsA(
          isA<EagleApiException>().having(
            (e) => e.message,
            'message',
            contains('资料库已变化'),
          ),
        ),
      );
      expect(server.added, isEmpty);
    },
  );

  test(
    'legacy Web API works without a plugin or invented library path',
    () async {
      server.modern = false;
      final target = await service.connect();
      expect(target.libraryPath, isNull);
      expect(target.libraryName, '当前 Eagle 资料库');
      final result = await service.export(
        annotations: [_note('one')],
        target: target,
        folderId: 'child',
      );
      expect(result.imported, 1);
      expect(server.requestPaths, contains('/api/library/info'));
      expect(server.requestPaths, isNot(contains('/api/v2/item/add')));
    },
  );

  test(
    'deduplication reads every page and duplicate input never writes',
    () async {
      final target = await service.connect();
      await service.export(annotations: [_note('one')], target: target);
      server.items.insertAll(0, [
        for (var i = 0; i < 200; i++)
          {'id': 'unrelated-$i', 'annotation': 'other', 'ext': 'png'},
      ]);
      final result = await service.export(
        annotations: [_note('one')],
        target: target,
      );
      expect(result.alreadyPresent, 1);
      expect(server.offsets, contains(200));
      await expectLater(
        service.export(
          annotations: [_note('one'), _note('one')],
          target: target,
        ),
        throwsArgumentError,
      );
      expect(server.added, hasLength(1));
    },
  );
}

Annotation _note(String id) => Annotation(
  id: id,
  documentId: 'document',
  pageId: 'stable-page',
  pageIndex: 4,
  kind: AnnotationKind.region,
  body: '想保留这个画面',
  tags: ['表情', '心动'],
  region: NormalizedRect(.25, 0, .75, 1),
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

Future<ResolvedAnnotationImage> _resolveImage(Annotation _) async =>
    ResolvedAnnotationImage(
      bytes: Uint8List.fromList(
        image.encodePng(image.Image(width: 100, height: 80)),
      ),
      quality: AnnotationImageQuality.original,
    );

class _EagleServer {
  _EagleServer(this.server);
  final HttpServer server;
  final added = <Map<String, dynamic>>[];
  final items = <Map<String, dynamic>>[];
  final dimensions = <List<int>>[];
  final offsets = <int>[];
  final requestPaths = <String>[];
  bool modern = true;
  int? failOnAdd;
  String libraryPath = '/tmp/Test.library';
  final folders = [
    {
      'id': 'parent',
      'name': '漫画',
      'children': [
        {'id': 'child', 'name': '表情', 'children': []},
      ],
    },
  ];

  static Future<_EagleServer> start() async {
    final fake = _EagleServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fake.server.listen(fake._handle);
    return fake;
  }

  Future<void> _handle(HttpRequest request) async {
    requestPaths.add(request.uri.path);
    Map<String, Object?> response;
    switch (request.uri.path) {
      case '/api/application/info':
        response = {
          'status': 'success',
          'data': {'version': '4.0.0'},
        };
      case '/api/v2/library/info':
        if (!modern) {
          request.response.statusCode = 404;
          response = {'status': 'error'};
        } else {
          response = {
            'status': 'success',
            'data': {
              'name': 'Test Library',
              'path': libraryPath,
              'folders': folders,
            },
          };
        }
      case '/api/library/info':
        response = {
          'status': 'success',
          'data': {'folders': folders},
        };
      case '/api/item/list':
        expect(request.uri.queryParameters['ext'], 'png');
        final offset = int.parse(request.uri.queryParameters['offset']!);
        offsets.add(offset);
        response = {
          'status': 'success',
          'data': items.skip(offset).take(200).toList(),
        };
      case '/api/item/addFromPath':
        expect(request.method, 'POST');
        expect(request.headers.contentType?.mimeType, 'application/json');
        final data = Map<String, dynamic>.from(
          jsonDecode(await utf8.decoder.bind(request).join()) as Map,
        );
        added.add(data);
        final decoded = image.decodePng(
          await File(data['path'] as String).readAsBytes(),
        )!;
        dimensions.add([decoded.width, decoded.height]);
        if (added.length == failOnAdd) {
          response = {'status': 'error', 'message': 'test rejection'};
        } else {
          items.add({
            ...data,
            'id': 'eagle-${added.length}',
            'ext': 'png',
            'isDeleted': false,
          });
          response = {'status': 'success'};
        }
      default:
        request.response.statusCode = 404;
        response = {'status': 'error'};
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(response));
    await request.response.close();
  }
}
