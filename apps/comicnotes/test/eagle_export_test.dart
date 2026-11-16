import 'dart:async';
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
      expect(item['folders'], ['child']);
      expect(item['tags'], ['心动', '表情']);
      expect(item['annotation'], contains('想保留这个画面'));
      expect(item['annotation'], contains('文档 ID：document'));
      expect(item['annotation'], contains('页面 ID：stable-page'));
      expect(item['annotation'], contains('选区：'));
      expect(item['annotation'], contains('[manjian-note:'));
      final link = Uri.parse(item['website'] as String);
      expect(link.scheme, 'manjian');
      expect(link.host, 'note');
      expect(link.queryParameters, {
        'v': '1',
        'document': 'document',
        'annotation': 'one',
        'page': 'stable-page',
      });
      expect(item['annotation'], contains('回到原作：$link'));
      expect(server.items.single['url'], link.toString());
      expect(server.dimensions.single, [50, 80]);
      expect(item['path'], isNull, reason: 'No sandbox file path is shared');
      expect(item['base64'], startsWith('data:image/png;base64,'));
      expect(server.confirmationReads, 1);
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
    'recognizes a retained Source link when the Eagle caption was replaced',
    () async {
      final target = await service.connect();
      await service.export(annotations: [_note('one')], target: target);
      final previous = server.items.single..['annotation'] = '在 Eagle 重写的注释';
      final repeated = await service.export(
        annotations: [_note('one'), _note('two')],
        target: target,
      );
      expect(repeated.alreadyPresent, 1);
      expect(repeated.imported, 1);
      expect(server.added, hasLength(2));
      expect(previous['annotation'], '在 Eagle 重写的注释');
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
        expect(item['path'], isNull);
        expect(item['base64'], startsWith('data:image/png;base64,'));
      }
      server.failOnAdd = null;
      final retried = await service.export(
        annotations: [_note('first'), _note('second'), _note('third')],
        target: target,
      );
      expect(retried.alreadyPresent, 1);
      expect(retried.imported, 2);
      expect(retried.complete, isTrue);
      expect(server.items, hasLength(3));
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
      expect(server.requestPaths, contains('/api/item/addFromURL'));
      expect(server.requestPaths, isNot(contains('/api/v2/item/add')));
      expect(server.added.single['url'], startsWith('data:image/png;base64,'));
      final link = Uri.parse(server.added.single['website'] as String);
      expect(link.queryParameters['document'], 'document');
      expect(link.queryParameters['annotation'], 'one');
      expect(link.queryParameters['page'], 'stable-page');
      expect(server.confirmationReads, 1);
    },
  );

  for (final modern in [true, false]) {
    test(
      'new exports follow the current library and deduplicate only within it (modern: $modern)',
      () async {
        server.modern = modern;
        final libraryA = server.libraryPath;
        final foldersA = server.folders.toList();
        final targetA = await service.connect();
        final first = await service.export(
          annotations: [_note('shared-note')],
          target: targetA,
          folderId: 'child',
        );
        expect(first.imported, 1);
        final itemA = Map<String, dynamic>.from(server.items.single);

        // Match the UI: a later export creates a new service, connects to the
        // library now open in Eagle, and offers only that library's folders.
        service.close();
        server.libraryPath = '/tmp/Other.library';
        server.libraryName = 'Other Library';
        server.folders
          ..clear()
          ..add({'id': 'other-folder', 'name': '另一资料库', 'children': []});
        service = EagleExportService(
          resolveImage: _resolveImage,
          client: EagleClient(
            baseUri: Uri.parse('http://127.0.0.1:${server.server.port}'),
          ),
        );
        final targetB = await service.connect();
        expect(targetB.folders.map((folder) => folder.id), ['other-folder']);
        if (modern) {
          expect(targetB.libraryPath, '/tmp/Other.library');
          expect(targetB.libraryName, 'Other Library');
        }
        final second = await service.export(
          annotations: [_note('shared-note')],
          target: targetB,
          folderId: 'other-folder',
        );
        expect(second.imported, 1);
        expect(second.alreadyPresent, 0);
        expect(second.complete, isTrue);
        expect(server.items, hasLength(1));
        expect(server.items.single['annotation'], itemA['annotation']);
        expect(
          modern
              ? server.added.last['folders']
              : [server.added.last['folderId']],
          ['other-folder'],
        );

        final repeatedB = await service.export(
          annotations: [_note('shared-note')],
          target: targetB,
        );
        expect(repeatedB.imported, 0);
        expect(repeatedB.alreadyPresent, 1);

        service.close();
        server.libraryPath = libraryA;
        server.libraryName = 'Test Library';
        server.folders
          ..clear()
          ..addAll(foldersA);
        service = EagleExportService(
          resolveImage: _resolveImage,
          client: EagleClient(
            baseUri: Uri.parse('http://127.0.0.1:${server.server.port}'),
          ),
        );
        final returnTarget = await service.connect();
        expect(returnTarget.folders.map((folder) => folder.id), [
          'parent',
          'child',
        ]);
        final returned = await service.export(
          annotations: [_note('shared-note')],
          target: returnTarget,
          folderId: 'child',
        );
        expect(returned.imported, 0);
        expect(returned.alreadyPresent, 1);
        expect(returned.complete, isTrue);
        expect(server.items.single, itemA);
        expect(server.added, hasLength(2));
      },
    );
  }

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

  for (final modern in [true, false]) {
    test(
      'waits for the accepted PNG to become visible (modern: $modern)',
      () async {
        server.modern = modern;
        server.visibilityDelayReads = 2;
        service.close();
        service = _shortConfirmationService(server);
        final target = await service.connect();
        final result = await service.export(
          annotations: [_note('delayed')],
          target: target,
          onProgress: (done, _) {
            if (done == 1) expect(server.confirmationReads, 3);
          },
        );
        expect(result.imported, 1);
        expect(result.complete, isTrue);
        expect(server.confirmationReads, 3);
        expect(server.added, hasLength(1));
        expect(server.dimensions.single, [50, 80]);
        expect(
          modern
              ? server.confirmationQueries.last['id']
              : server.confirmationQueries.last['keyword'],
          modern ? 'eagle-1' : 'document · 第 5 页',
        );
      },
    );

    test(
      'acceptance without a persisted item never counts as imported (modern: $modern)',
      () async {
        server.modern = modern;
        server.acknowledgeWithoutImport = true;
        service.close();
        service = _shortConfirmationService(server);
        final target = await service.connect();
        final result = await service.export(
          annotations: [_note('unconfirmed'), _note('later')],
          target: target,
        );
        expect(result.imported, 0);
        expect(result.complete, isFalse);
        expect(result.failures.single.annotationId, 'unconfirmed');
        expect(result.failures.single.message, contains('尚未确认'));
        expect(result.remaining, 1);
        expect(server.confirmationReads, greaterThan(1));
        expect(server.added, hasLength(1));
        expect(server.items, isEmpty);
      },
    );
  }

  for (final modern in [true, false]) {
    test(
      'cancel confirms the accepted item before retry (modern: $modern)',
      () async {
        server.modern = modern;
        server.visibilityDelayReads = 2;
        service.close();
        service = _shortConfirmationService(server);
        var cancelled = false;
        server.onConfirmationRead = () => cancelled = true;
        final target = await service.connect();
        final notes = [_note('queued'), _note('later')];
        final result = await service.export(
          annotations: notes,
          target: target,
          isCancelled: () => cancelled,
        );
        expect(result.cancelled, isTrue);
        expect(result.imported, 1);
        expect(result.remaining, 1);
        expect(result.failures, isEmpty);
        expect(result.complete, isFalse);
        expect(server.added, hasLength(1));
        expect(server.items, hasLength(1));

        final retried = await service.export(
          annotations: notes,
          target: target,
        );
        expect(retried.alreadyPresent, 1);
        expect(retried.imported, 1);
        expect(server.added, hasLength(2));
      },
    );
  }

  test(
    'overlapping clients for the same Eagle library cannot both import',
    () async {
      final started = Completer<void>();
      final resume = Completer<void>();
      service.close();
      service = EagleExportService(
        resolveImage: (note) async {
          started.complete();
          await resume.future;
          return _resolveImage(note);
        },
        client: EagleClient(
          baseUri: Uri.parse('http://127.0.0.1:${server.server.port}'),
        ),
      );
      final other = _shortConfirmationService(server);
      addTearDown(other.close);
      final target = await service.connect();
      final otherTarget = await other.connect();
      final notes = [_note('one')];
      final original = service.export(annotations: notes, target: target);
      try {
        await started.future;
        await expectLater(
          other.export(annotations: notes, target: otherTarget),
          throwsA(isA<EagleApiException>()),
        );
      } finally {
        resume.complete();
        expect((await original).imported, 1);
      }
      final retried = await other.export(
        annotations: notes,
        target: otherTarget,
      );
      expect(retried.alreadyPresent, 1);
      expect(server.added, hasLength(1));
    },
  );

  for (final mismatch in ['width', 'annotation', 'ext']) {
    test('confirmation rejects a mismatched $mismatch', () async {
      server.alterImportedItem = (item) {
        switch (mismatch) {
          case 'width':
            item['width'] = 1;
          case 'annotation':
            item['annotation'] = 'No matching source marker';
          case 'ext':
            item['ext'] = 'jpg';
        }
      };
      service.close();
      service = _shortConfirmationService(server);
      final target = await service.connect();
      final result = await service.export(
        annotations: [_note('mismatch')],
        target: target,
      );
      expect(result.imported, 0);
      expect(result.complete, isFalse);
      expect(result.failures.single.message, contains('尚未确认'));
      expect(server.added, hasLength(1));
    });
  }

  test(
    'legacy pagination uses page indexes for confirmation and deduplication',
    () async {
      server.modern = false;
      server.items.addAll([
        for (var i = 0; i < 200; i++)
          {
            'id': 'unrelated-$i',
            'name': 'document · 第 5 页',
            'annotation': 'Other note',
            'ext': 'png',
            'isDeleted': false,
          },
      ]);
      final target = await service.connect();
      final first = await service.export(
        annotations: [_note('legacy-page')],
        target: target,
      );
      expect(first.imported, 1);
      expect(first.complete, isTrue);
      expect(server.confirmationQueries.map((query) => query['offset']), [
        '0',
        '1',
      ]);
      final repeated = await service.export(
        annotations: [_note('legacy-page')],
        target: target,
      );
      expect(repeated.imported, 0);
      expect(repeated.alreadyPresent, 1);
      expect(server.offsets, contains(1));
      expect(server.offsets, isNot(contains(200)));
      expect(server.added, hasLength(1));
    },
  );
}

EagleExportService _shortConfirmationService(_EagleServer server) =>
    EagleExportService(
      resolveImage: _resolveImage,
      client: EagleClient(
        baseUri: Uri.parse('http://127.0.0.1:${server.server.port}'),
      ),
      confirmationTimeout: const Duration(milliseconds: 100),
      confirmationInterval: const Duration(milliseconds: 2),
    );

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
  final _libraryItems = <String, List<Map<String, dynamic>>>{};
  List<Map<String, dynamic>> get items =>
      _libraryItems.putIfAbsent(libraryPath, () => []);
  final dimensions = <List<int>>[];
  final offsets = <int>[];
  final requestPaths = <String>[];
  final _pending = <_PendingImport>[];
  bool modern = true;
  int? failOnAdd;
  bool acknowledgeWithoutImport = false;
  int visibilityDelayReads = 0;
  int confirmationReads = 0;
  final confirmationQueries = <Map<String, String>>[];
  void Function()? onConfirmationRead;
  void Function(Map<String, dynamic>)? alterImportedItem;
  String libraryPath = '/tmp/Test.library';
  String libraryName = 'Test Library';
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
              'name': libraryName,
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
      case '/api/v2/item/get':
        final modernRequest = request.uri.path == '/api/v2/item/get';
        expect(request.uri.queryParameters['ext'], 'png');
        final offset = int.parse(request.uri.queryParameters['offset']!);
        offsets.add(offset);
        final id = request.uri.queryParameters['id'];
        final annotation = request.uri.queryParameters['annotation'];
        final keyword = request.uri.queryParameters['keyword'];
        if (id != null || annotation != null || keyword != null) {
          confirmationReads++;
          confirmationQueries.add(request.uri.queryParameters);
          for (final pending in _pending.toList()) {
            if (pending.libraryPath != libraryPath) continue;
            if (pending.remainingReads == 0) {
              items.add(pending.item);
              _pending.remove(pending);
            } else {
              pending.remainingReads--;
            }
          }
          onConfirmationRead?.call();
        }
        final matching = items.where((item) {
          // Eagle's V2 handler returns an ID lookup before other filters.
          if (id != null) return item['id'] == id && item['isDeleted'] != true;
          if (annotation != null &&
              !(item['annotation'] as String).contains(annotation)) {
            return false;
          }
          if (keyword != null &&
              !keyword
                  .split(',')
                  .every((value) => (item['name'] as String).contains(value))) {
            return false;
          }
          return item['isDeleted'] != true;
        }).toList();
        final page = matching
            .skip(modernRequest ? offset : offset * 200)
            .take(200)
            .toList();
        response = {
          'status': 'success',
          'data': modernRequest
              ? {
                  'data': page,
                  'total': matching.length,
                  'offset': offset,
                  'limit': 200,
                }
              : page,
        };
      case '/api/item/addFromURL':
      case '/api/v2/item/add':
        expect(request.method, 'POST');
        expect(request.headers.contentType?.mimeType, 'application/json');
        final data = Map<String, dynamic>.from(
          jsonDecode(await utf8.decoder.bind(request).join()) as Map,
        );
        added.add(data);
        expect(
          data['path'],
          isNull,
          reason: 'Eagle must receive the PNG itself',
        );
        final uri = (data['base64'] ?? data['url']) as String;
        expect(uri, startsWith('data:image/png;base64,'));
        final decoded = image.decodePng(
          base64Decode(uri.substring(uri.indexOf(',') + 1)),
        )!;
        dimensions.add([decoded.width, decoded.height]);
        final id = 'eagle-${added.length}';
        if (added.length == failOnAdd) {
          response = {'status': 'error', 'message': 'test rejection'};
        } else {
          final item = <String, dynamic>{
            ...data,
            // Eagle exposes the imported website as the item's source URL.
            'url': data['website'] ?? '',
            'id': id,
            'ext': 'png',
            'width': decoded.width,
            'height': decoded.height,
            'isDeleted': false,
          };
          alterImportedItem?.call(item);
          if (!acknowledgeWithoutImport) {
            if (visibilityDelayReads == 0) {
              items.add(item);
            } else {
              _pending.add(
                _PendingImport(libraryPath, item, visibilityDelayReads),
              );
            }
          }
          response = {
            'status': 'success',
            if (request.uri.path == '/api/v2/item/add') 'data': {'id': id},
          };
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

class _PendingImport {
  _PendingImport(this.libraryPath, this.item, this.remainingReads);
  final String libraryPath;
  final Map<String, dynamic> item;
  int remainingReads;
}
