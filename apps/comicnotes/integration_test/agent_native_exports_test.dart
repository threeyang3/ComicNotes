import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/features/automation/agent_server.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

import '../test/remote_fixture.dart';
import 'support/acceptance_workspace.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Agent preserves native comic pages, navigation and sidecar hashes on macOS',
    (tester) async {
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-agent-native-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final data = await Directory(p.join(workspace.path, 'data')).create();
      final dependencies = await openAppDependencies(
        isolatedTestDirectory: data,
      );
      addTearDown(() async {
        await dependencies.agentSettings.setEnabled(false);
        dependencies.agentSettings.dispose();
        dependencies.downloadQueue.dispose();
        dependencies.sources.dispose();
        dependencies.preparations.dispose();
        dependencies.accounts.dispose();
        dependencies.nutstoreSync.dispose();
        dependencies.readingProgressSync.dispose();
        dependencies.baiduImportUpload.dispose();
        dependencies.appPreferences.dispose();
        dependencies.readerPreferences.dispose();
        dependencies.readingStatistics.dispose();
        dependencies.personalReviews.dispose();
        (dependencies.catalog as SqliteLibraryCatalog).close();
      });

      final token = generateUuidV4();
      final bridge = AgentServer(dependencies.agent.call, port: 0);
      await bridge.start(token);
      addTearDown(bridge.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      Future<Map<String, dynamic>> call(
        String name,
        Map<String, Object?> args,
      ) async {
        final request = await client.postUrl(
          bridge.endpoint!.resolve('/v1/tools/$name'),
        );
        request.headers.contentType = ContentType.json;
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        request.write(jsonEncode(args));
        final response = await request.close();
        final payload =
            jsonDecode(await utf8.decoder.bind(response).join()) as Map;
        expect(response.statusCode, 200, reason: payload.toString());
        return Map<String, dynamic>.from(payload['result'] as Map);
      }

      Future<Map<String, dynamic>> run(
        String name,
        Map<String, Object?> args,
      ) async {
        final started = await call(name, args);
        final until = DateTime.now().add(const Duration(seconds: 45));
        while (DateTime.now().isBefore(until)) {
          final job = await call('get_job', {'jobId': started['jobId']});
          if (job['state'] != 'running') {
            expect(job['state'], 'finished', reason: job.toString());
            return Map<String, dynamic>.from(job['result'] as Map);
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail('$name did not finish');
      }

      final inbox = await call('get_local_import_inbox', {});
      final inboxPath = inbox['directory'] as String;
      Future<String> importVolume(String name) async {
        final imported = await run('import_local_files', {
          'fileNames': [name],
        });
        final item = (imported['items'] as List).single as Map;
        expect(item['state'], 'registered');
        return item['documentId'] as String;
      }

      Future<Map<String, dynamic>> exportReviewed(String id) async {
        final pages = await call('list_document_pages', {'documentId': id});
        final second = (pages['items'] as List)[1] as Map;
        final base = await call('get_editorial', {'documentId': id});
        final saved = await call('save_editorial', {
          'documentId': id,
          'expectedRevision': base['revision'],
          'content': {
            'overridesChapters': true,
            'metadata': <String, Object?>{},
            'chapters': [
              EditorialChapter.manual(
                title: 'Chapter 2',
                pageIndex: 1,
                pageId: second['pageId'] as String,
              ).toJson(),
            ],
          },
        });
        return run('export_volume', {
          'documentId': id,
          'format': 'nativeCopy',
          'expectedRevision': saved['revision'],
        });
      }

      if (acceptanceWorkspacePath.isNotEmpty) {
        final inputs = await acceptanceWorkspace();
        for (final format in ['pdf', 'epub']) {
          final sample = File(p.join(inputs.path, 'sample.$format'));
          if (!await sample.exists()) continue;
          final name = '验收样本 第 1 卷.$format';
          final source = await sample.copy(p.join(inboxPath, name));
          final id = await importVolume(name);
          final copy = await exportReviewed(id);
          final exported = File(copy['path'] as String);
          final sidecar =
              jsonDecode(
                    await File(copy['sidecarPath'] as String).readAsString(),
                  )
                  as Map;
          expect(sidecar['format'], format);
          expect(
            sidecar['sha256'],
            (await sha256.bind(exported.openRead()).first).toString(),
          );
          expect(
            ((sidecar['chapters'] as List).single as Map)['start']['index'],
            1,
          );

          Future<ComicDocument> open(String path) async {
            final reader = await LocalFileDataSource.open(path);
            return switch (format) {
              'pdf' => PdfComicDocument.open(reader, id: DocumentId(id)),
              _ => EpubComicDocument.openSource(reader, id: DocumentId(id)),
            };
          }

          final original = await open(source.path);
          try {
            final document = await open(exported.path);
            try {
              expect(document.pageCount, original.pageCount);
              expect(
                document.embeddedComicInfo?.chapters.single.title,
                'Chapter 2',
              );
              expect(document.embeddedComicInfo?.chapters.single.pageIndex, 1);
              for (var i = 0; i < document.pageCount; i++) {
                expect(
                  sha256.convert(await document.readPage(i)),
                  sha256.convert(await original.readPage(i)),
                  reason: '$format page ${i + 1}',
                );
              }
            } finally {
              await document.close();
            }
          } finally {
            await original.close();
          }
          expect(
            await sha256.bind(source.openRead()).first,
            await sha256.bind(sample.openRead()).first,
          );
        }
      }

      const name = '验收漫画 第 4 卷.cbz';
      final source = File(p.join(inboxPath, name));
      final bytes = remoteArchive(count: 2);
      await source.writeAsBytes(bytes);
      final id = await importVolume(name);
      final copy = await exportReviewed(id);
      final exported = File(copy['path'] as String);
      final sidecar =
          jsonDecode(await File(copy['sidecarPath'] as String).readAsString())
              as Map;
      expect(
        sidecar['sha256'],
        (await sha256.bind(exported.openRead()).first).toString(),
      );
      final original = await CbzDocument.open(source.path, id: DocumentId(id));
      addTearDown(original.close);
      final document = await CbzDocument.open(
        exported.path,
        id: DocumentId(id),
      );
      addTearDown(document.close);
      expect(document.pageCount, original.pageCount);
      for (var i = 0; i < document.pageCount; i++) {
        expect(
          sha256.convert(await document.readPage(i)),
          sha256.convert(await original.readPage(i)),
        );
      }
      expect(document.embeddedComicInfo?.chapters.single.title, 'Chapter 2');
      expect(document.embeddedComicInfo?.chapters.single.pageIndex, 1);
      expect(await source.readAsBytes(), bytes);

      final kindle = await run('export_volume', {
        'documentId': id,
        'format': 'kindleEpub',
        'size': 'kindle',
        'byteLimit': 5000000,
      });
      final epub = File(kindle['path'] as String);
      expect(await epub.length(), kindle['bytes']);
      expect(await epub.length(), lessThan(5000000));
      expect(
        (await sha256.bind(epub.openRead()).first).toString(),
        kindle['sha256'],
      );
      final archive = await ZipResourceArchive.open(
        await LocalFileDataSource.open(epub.path),
      );
      addTearDown(archive.close);
      expect(
        utf8.decode(await archive.read('mimetype')),
        'application/epub+zip',
      );
    },
  );
}
