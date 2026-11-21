import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/sources/source_errors.dart';
import 'package:comicnotes/platform/ipad_original_files.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicInfoAccess, mangaTagSidecarSuffix;
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('comicnotes/file-access');
  const files = IPadOriginalFiles(channel: channel);
  const storage = IPadReferencedLocalSource(originals: files);
  final reference = SourceLocator(
    'ios-bookmark:d2e127f2-ce4c-4d4c-a05d-d3f6374fc192',
  );

  test(
    'an original is read through its native grant until it closes',
    () async {
      final dir = await Directory.systemTemp.createTemp('manjian-original-');
      addTearDown(() => dir.delete(recursive: true));
      final file = await File(
        '${dir.path}/original.mobi',
      ).writeAsBytes([1, 2, 3]);
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'createOriginalReference' => reference.value,
          'openOriginalReference' => {
            'path': file.path,
            'lease': 'open-lease',
            'size': 3,
          },
          'readOriginalReference' => await _readRange(file, call),
          'closeOriginalReference' || 'forgetOriginalReference' => null,
          _ => throw MissingPluginException(call.method),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      expect(storage.id, const SourceId('local'));
      expect(
        await files.createReference(file.path, 'selection-lease'),
        reference.value,
      );
      expect(calls.single.arguments, {
        'path': file.path,
        'lease': 'selection-lease',
      });

      final ordinary = await storage.openRandomAccess(SourceLocator(file.path));
      await ordinary.close();
      expect(calls, hasLength(1));

      final stat = await storage.stat(reference);
      expect(stat.locator, reference);
      expect(stat.size, 3);
      expect(calls.last.method, 'closeOriginalReference');

      calls.clear();
      final source = await storage.openRandomAccess(reference);
      addTearDown(source.close);
      expect(source, isA<IPadOriginalDataSource>());
      expect(await source.read(1, 2), [2, 3]);
      expect(calls.first.method, 'openOriginalReference');
      expect(calls.first.arguments, reference.value);
      expect(calls.last.method, 'readOriginalReference');
      expect(calls.last.arguments, {
        'lease': 'open-lease',
        'offset': 1,
        'length': 2,
      });
      await source.close();
      await source.close();
      expect(calls, hasLength(3));
      expect(calls.last.method, 'closeOriginalReference');
      expect(calls.last.arguments, 'open-lease');

      await files.forgetReference(reference.value);
      expect(calls.last.method, 'forgetOriginalReference');
      expect(calls.last.arguments, reference.value);
      expect(await file.readAsBytes(), [1, 2, 3]);
    },
  );

  test(
    'an authorized original supplies MangaTag metadata and chapter versions',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'manjian-original-toc-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final archive = Archive()..addFile(ArchiveFile.bytes('1.png', [1]));
      final comic = await File(
        '${dir.path}/volume.cbz',
      ).writeAsBytes(ZipEncoder().encode(archive));
      final sidecar = File('${comic.path}$mangaTagSidecarSuffix');
      Future<void> writeChapter(String title) => sidecar.writeAsString(
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'metadata': {'author': 'MangaTag author'},
          'chapters': [
            {
              'title': title,
              'start': {'index': 0},
            },
          ],
        }),
      );
      await writeChapter('First chapter');
      final leases = <String>{};
      var opens = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openOriginalReference') {
          expect(call.arguments, reference.value);
          final lease = 'lease-${++opens}';
          leases.add(lease);
          return {
            'path': comic.path,
            'lease': lease,
            'size': await comic.length(),
          };
        }
        if (call.method == 'readOriginalReference') {
          expect(leases, contains((call.arguments as Map)['lease']));
          return _readRange(comic, call);
        }
        expect(call.method, 'closeOriginalReference');
        expect(leases.remove(call.arguments), isTrue);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const id = DocumentId('volume');
      final documents = MemoryDocumentStore(
        documents: [Document(id: id, format: DocumentFormat.cbz, pageCount: 1)],
        replicas: [
          DocumentReplica(
            id: const DocumentReplicaId('original'),
            documentId: id,
            sourceId: storage.id,
            locator: reference,
            kind: DocumentReplicaKind.local,
          ),
        ],
      );
      final opener = OpenDocumentUseCase(
        documents: documents,
        replicas: documents,
        pageMaps: MemoryLibraryCatalog(),
        sources: SourceRegistry([storage]),
      );

      expect(
        (await opener.readMangaTagMetadata(id))?.writer,
        'MangaTag author',
      );
      expect(leases, isEmpty);
      final opened = await opener.execute(id);
      try {
        expect(
          opened.embeddedComicInfo?.chapters.single.title,
          'First chapter',
        );
        expect(leases, hasLength(1));
      } finally {
        await opened.close();
      }
      expect(leases, isEmpty);

      final first = await opener.readChapterSnapshot(id);
      expect(first.chapters.single.title, 'First chapter');
      expect(first.sourceVersion, isNotNull);
      expect(first.sourceVersion, await opener.chapterSourceVersion(id));
      await writeChapter('Revised MangaTag chapter');
      final revised = await opener.readChapterSnapshot(id);
      expect(revised.sourceVersion, isNot(first.sourceVersion));
      expect(revised.chapters.single.title, 'Revised MangaTag chapter');
      expect(leases, isEmpty);
    },
  );

  for (final inPlace in [false, true]) {
    test(
      'a cancelled original open releases the lease (in-place: $inPlace)',
      () async {
        final cancellation = CancellationController();
        final calls = <MethodCall>[];
        final method = inPlace
            ? 'openOriginalSelection'
            : 'openOriginalReference';
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == method) {
            cancellation.cancel();
            return {
              'path': '/not-opened',
              'lease': 'cancelled-lease',
              'size': 1,
            };
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        await expectLater(
          inPlace
              ? files.openSelection(
                  '/volume.cbz',
                  'picker-lease',
                  cancellation: cancellation.token,
                )
              : storage.openRandomAccess(
                  reference,
                  cancellation: cancellation.token,
                ),
          throwsA(
            isA<SourceException>().having(
              (error) => error.kind,
              'kind',
              SourceErrorKind.cancelled,
            ),
          ),
        );
        expect(calls.map((call) => call.method), [
          method,
          'closeOriginalReference',
        ]);
        expect(
          calls.first.arguments,
          inPlace
              ? {'path': '/volume.cbz', 'lease': 'picker-lease'}
              : reference.value,
        );
        expect(calls.last.arguments, 'cancelled-lease');
      },
    );
  }

  test('an inaccessible original returns a retryable file error', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openOriginalReference');
      throw PlatformException(code: 'original_unavailable');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await expectLater(
      storage.openRandomAccess(reference),
      throwsA(
        isA<SourceException>()
            .having((error) => error.kind, 'kind', SourceErrorKind.unavailable)
            .having((error) => error.retryable, 'retryable', true)
            .having(
              (error) => error.cause,
              'cause',
              isA<IPadOriginalFileException>(),
            )
            .having(sourceMessage, 'message', contains('重新选择')),
      ),
    );
    expect(await files.isReadable(reference.value), isFalse);
  });
}

Future<Uint8List> _readRange(File file, MethodCall call) async {
  final request = call.arguments as Map;
  final handle = await file.open();
  try {
    await handle.setPosition(request['offset'] as int);
    return await handle.read(request['length'] as int);
  } finally {
    await handle.close();
  }
}
