// Explicit opt-in, real single-book download. Never included in automatic CI.
// Credentials and file selection live in private workspace input.
import 'dart:convert';
import 'dart:io';
import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'baidu_readonly_smoke_test.dart' show Meter, readBaiduSmokeInput;
import 'support/acceptance_workspace.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('F4A_REAL_PHASE');
  testWidgets(
    'authorized single CBZ download and offline restart',
    (tester) async {
      expect([
        'download',
        'resumeOffline',
        'restart',
        'cleanup',
      ], contains(phase));
      final root = await acceptanceWorkspace();
      final input = File('${root.path}/input.json');
      const secure = KeychainCredentialStore();
      final credentialRef =
          'comicnotes/acceptance/f4a/${p.basename(root.path)}';
      if (phase == 'cleanup') {
        try {
          await secure.delete(credentialRef);
        } finally {
          if (await input.exists()) await input.delete();
        }
        return;
      }
      final db = sqlite3.open(
        '${root.path}/library.sqlite',
        mode: phase == 'download'
            ? OpenMode.readWriteCreate
            : OpenMode.readWrite,
      );
      final catalog = SqliteLibraryCatalog(db);
      final documents = SqliteDocumentStore(db);
      final offline = SqliteOfflineStore(db);
      final registry = SourceRegistry([const LocalStorageSource()]);
      final usage = ReplicaUsage();
      final meter = Meter();
      addTearDown(() {
        meter.inner.dispose();
        db.dispose();
      });
      final coordinator = OfflineCoordinator(
        store: offline,
        documents: documents,
        replicas: documents,
        registry: registry,
        files: OfflineFiles('${root.path}/offline'),
        usage: usage,
        validateImage: validatePageImage,
      );
      List<Object?> identity() => [
        for (final table in [
          'series',
          'publications',
          'documents',
          'publication_documents',
          'document_pages',
          'reading_progress',
          'annotations',
        ])
          [
            for (final row in db.select('SELECT * FROM $table ORDER BY rowid'))
              Map<String, Object?>.from(row),
          ],
      ];
      final report = <String, Object?>{'phase': phase, 'pid': pid};
      if (phase == 'download') {
        expect(catalog.entries, isEmpty);
        final config = await readBaiduSmokeInput(input);
        final size = config['size'] as int;
        // Single full transfer plus bounded indexing overhead; no automatic retry.
        meter.ceiling = size + 16 * 1024 * 1024;
        final token = config['token'] as Map<String, dynamic>;
        final nowToken = DateTime.now().toUtc();
        CredentialBundle? restored;
        try {
          await secure.write(
            credentialRef,
            CredentialBundle(
              accessToken: token['access_token'] as String,
              refreshToken: token['refresh_token'] as String,
              receivedAt: nowToken,
              expiresAt: nowToken.add(const Duration(minutes: 30)),
              scope: 'existing-token-smoke',
              accountId: 'validation',
              authProfileId: 'f4a-smoke',
              revision: 1,
            ),
          );
          restored = await secure.read(credentialRef);
        } finally {
          // The offline phases never need the credential again.
          await secure.delete(credentialRef);
        }
        expect(restored, isNotNull);
        final source = BaiduNetdiskStorageSource(
          id: const SourceId('f4a-real'),
          credentials: StaticBaiduCredentialProvider(restored!.accessToken),
          transport: meter,
        );
        addTearDown(source.dispose);
        registry.register(source);
        final binding = SourceBinding(registry, source);
        final listing = await source.list(
          BaiduLocator.directory(config['directory'] as String),
          cancellation: CancellationController().token,
        );
        final candidate = listing.singleWhere(
          (e) => e.locator == BaiduLocator.file(config['fsid'] as String),
        );
        final imported =
            await AddRemotePublication(
              catalog: catalog,
              validateFirstPage: validatePageImage,
            ).execute(
              binding: binding,
              entry: candidate,
              title: 'Authorized validation volume',
              newSeriesTitle: 'F4A real validation',
              cancellation: CancellationController().token,
            );
        final entry = imported.entry;
        catalog.updateProgress(
          DocumentProgress(
            documentId: entry.document.id,
            pageId: entry.documentPages[1].id,
            pageIndex: 1,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        final now = DateTime.now().toUtc();
        SqliteAnnotationStore(db).save(
          Annotation(
            id: 'offline-validation-note',
            documentId: entry.document.id,
            pageId: entry.documentPages[1].id,
            kind: AnnotationKind.region,
            body: 'Offline validation',
            region: NormalizedRect(.1, .1, .2, .2),
            createdAt: now,
            updatedAt: now,
          ),
        );
        final before = identity();
        final beforeRanges = meter.ranges;
        final result = await coordinator.download(entry.document.id);
        expect(result.phase, OfflinePhase.completed);
        expect(identity(), before);
        expect(meter.ranges, beforeRanges);
        expect(meter.downloads, 1);
        expect(meter.downloadBytes, size);
        report.addAll({
          'archive_bytes': size,
          'download_bytes': meter.downloadBytes,
          'network': meter.snapshot(),
          'page_count': entry.document.pageCount,
          'keychain_read': true,
        });
        await File(
          '${root.path}/identity.json',
        ).writeAsString(jsonEncode(before));
        registry.unregister(source.id);
      } else {
        if (phase == 'restart') {
          final prior = jsonDecode(
            await File('${root.path}/resumeOffline.json').readAsString(),
          );
          expect(prior['pid'], isNot(pid));
        }
        // No remote source or credentials are loaded in this new process.
        await coordinator.recover();
        expect(
          identity(),
          jsonDecode(await File('${root.path}/identity.json').readAsString()),
        );
      }
      final entry = catalog.entries.single;
      final document = await OpenDocumentUseCase(
        documents: documents,
        replicas: documents,
        pageMaps: catalog,
        sources: registry,
        usage: usage,
        offline: offline,
      ).execute(entry.document.id);
      debugPrint('F4A_STAGE offline_open_ok');
      final networkBeforeRead = meter.snapshot();
      await validatePageImage(
        await document.readPage(entry.progress!.pageIndex),
      );
      debugPrint('F4A_STAGE offline_decode_ok');
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: entry.progress!.pageIndex,
          ),
        ),
      );
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 30),
      );
      expect(find.byType(Image), findsWidgets);
      for (final element in tester.elementList(find.byType(Image))) {
        Object? failure;
        await precacheImage(
          (element.widget as Image).image,
          element,
          onError: (e, _) => failure = e,
        );
        expect(failure, isNull);
      }
      expect(tester.takeException(), isNull);
      expect(meter.snapshot(), networkBeforeRead);
      if (phase != 'download') expect(meter.bytes + meter.jsonRequests, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 30),
      );
      report.addAll({
        'passed': true,
        'reader_ui': true,
        'progress_page_index': entry.progress!.pageIndex,
        'offline_network_calls': 0,
        'identities_and_note_preserved': true,
      });
      await File('${root.path}/$phase.json').writeAsString(jsonEncode(report));
      debugPrint('F4A_REAL ${jsonEncode(report)}');
    },
    skip: phase.isEmpty,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
