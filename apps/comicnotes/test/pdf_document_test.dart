import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/pdf');
  late Directory directory;
  late File input;
  late List<MethodCall> calls;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('manjian-pdf-test-');
    input = await File(
      '${directory.path}/sample.pdf',
    ).writeAsString('%PDF-test');
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'open' => {'handle': 'pdf-test', 'pageCount': 6},
            'render' => Uint8List.fromList([
              1,
              2,
              call.arguments['index'] as int,
            ]),
            'close' => true,
            _ => throw StateError(call.method),
          };
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  test(
    'PDF reads lazily, coalesces renders and evicts old cached pages',
    () async {
      final document = await PdfComicDocument.open(
        await LocalFileDataSource.open(input.path),
        id: const DocumentId('pdf'),
      );
      expect(calls.map((c) => c.method), ['open']);
      await Future.wait([document.readPage(0), document.readPage(0)]);
      expect(calls.where((c) => c.method == 'render').length, 1);
      for (var page = 1; page < 6; page++) {
        await document.readPage(page);
      }
      await document.readPage(0);
      expect(calls.where((c) => c.method == 'render').length, 7);
      await document.close();
      await document.close();
      expect(calls.where((c) => c.method == 'close').length, 1);
      expect(() => document.readPage(0), throwsStateError);
    },
  );

  test(
    'reopen preserves page identity and refuses changed PDF content',
    () async {
      final document = await PdfComicDocument.open(
        await LocalFileDataSource.open(input.path),
        id: const DocumentId('pdf'),
      );
      final pages = document.documentPages;
      final fingerprint = document.fingerprint;
      await document.close();
      final reopened = await PdfComicDocument.open(
        await LocalFileDataSource.open(input.path),
        id: const DocumentId('pdf'),
        pageMap: pages,
        expectedFingerprint: fingerprint,
      );
      expect(reopened.pages.map((p) => p.id), pages.map((p) => p.id));
      await reopened.close();
      await input.writeAsString('changed');
      final changedSource = await LocalFileDataSource.open(input.path);
      await expectLater(
        PdfComicDocument.open(
          changedSource,
          id: const DocumentId('pdf'),
          pageMap: pages,
          expectedFingerprint: fingerprint,
        ),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(() => changedSource.lengthSync, throwsStateError);
    },
  );

  test(
    'failed import removes only its own copy and retains original',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(code: 'invalid_pdf', message: '损坏的 PDF');
          });
      final managed = Directory('${directory.path}/managed');
      await expectLater(
        LocalDocumentFactory.importCopy(
          input.path,
          managed.path,
          const DocumentId('bad'),
        ),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(await input.readAsString(), '%PDF-test');
      expect(await managed.list().toList(), isEmpty);
    },
  );
}
