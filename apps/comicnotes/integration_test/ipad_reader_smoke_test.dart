import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/ipad_comicnotes_app.dart';
import 'package:comicnotes/features/accounts/account_sheet.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/offline_actions.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

import '../test/fixtures/library_navigation.dart';
import '../test/remote_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment(
    'MANJIAN_IPAD_SMOKE_PHASE',
    defaultValue: 'cycle',
  );
  const run = String.fromEnvironment('MANJIAN_IPAD_SMOKE_RUN');
  const interrupting = phase == 'interrupt';
  const recovering = phase == 'resumeInterrupted';
  const resuming = phase == 'resume' || recovering;
  const writing = phase == 'write' || interrupting;

  testWidgets(
    'iPad downloads a browsed CBZ and resumes it offline after restart',
    (tester) async {
      expect(Platform.isIOS, isTrue);
      expect([
        'cycle',
        'write',
        'resume',
        'interrupt',
        'resumeInterrupted',
      ], contains(phase));
      if (phase != 'cycle') {
        expect(run, matches(RegExp(r'^[a-fA-F0-9-]{36}$')));
      }
      final temporary = Directory.systemTemp;
      final temporaryRun = phase == 'cycle'
          ? await temporary.createTemp('manjian-ipad-smoke.')
          : Directory(p.join(temporary.path, 'manjian-ipad-smoke.$run'));
      if (writing) {
        expect(await temporaryRun.exists(), isFalse);
        await temporaryRun.create();
      } else if (resuming) {
        expect(await temporaryRun.exists(), isTrue);
      }
      // The host runner removes the entire one-use simulator if a phase dies.
      // A successful write keeps only this run's fixture for the next process.
      var retain = false;
      addTearDown(() async {
        if (!retain) await temporaryRun.delete(recursive: true);
      });
      final root = Directory(await temporaryRun.resolveSymbolicLinks());
      const keychain = KeychainCredentialStore();
      final scope = phase == 'cycle' ? generateUuidV4() : run;
      final credentialRef = 'comicnotes/acceptance/ipad/$scope';
      addTearDown(() async {
        if (!retain) await keychain.delete(credentialRef);
      });
      final now = DateTime.utc(2026);
      final credential = CredentialBundle(
        accessToken: 'synthetic-access-1',
        refreshToken: 'synthetic-refresh-1',
        receivedAt: now,
        expiresAt: null,
        scope: 'fixture',
        accountId: 'synthetic-account',
        authProfileId: 'ipad-smoke',
        revision: 1,
      );
      final renewed = CredentialBundle(
        accessToken: 'synthetic-access-2',
        refreshToken: 'synthetic-refresh-2',
        receivedAt: now,
        expiresAt: null,
        scope: credential.scope,
        accountId: credential.accountId,
        authProfileId: credential.authProfileId,
        revision: 2,
      );

      final sample = File(p.join(root.path, 'sample.cbz'));
      final bytes = resuming
          ? await sample.readAsBytes()
          : remoteArchive(count: 3);
      if (writing) await sample.writeAsBytes(bytes, flush: true);
      final source =
          (interrupting || recovering
                ? _StreamedDownloadFixture(bytes, stall: interrupting)
                : RemoteFixture(bytes))
            ..directories[BaiduLocator.directory('/')] = [childDirectory];

      AppDependencies? opened;
      Future<void> close() async {
        final deps = opened;
        if (deps == null) return;
        opened = null;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        deps.downloadQueue.stop();
        if (deps.offline.active case final id?) {
          final stopped = deps.offline.changes.firstWhere(
            (_) => deps.offline.active == null,
          );
          deps.offline.cancel(id);
          await stopped.timeout(const Duration(seconds: 5));
        }
        deps.sources.dispose();
        deps.downloadQueue.dispose();
        deps.preparations.dispose();
        deps.readingProgressSync.dispose();
        deps.nutstoreSync.dispose();
        deps.baiduImportUpload.dispose();
        deps.accounts.dispose();
        deps.agentSettings.dispose();
        deps.readingStatistics.dispose();
        deps.personalReviews.dispose();
        deps.appPreferences.dispose();
        deps.readerPreferences.dispose();
        deps.sources.registry.unregister(source.id);
        await tester.pump();
        deps.database.dispose();
      }

      addTearDown(close);
      Future<AppDependencies> launch({required bool seed}) async {
        final deps = opened = await openAppDependencies(
          isolatedTestDirectory: root,
        );
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (deps.accounts.restoring && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(deps.accounts.restoring, isFalse);
        if (seed) {
          deps.accounts.accounts.records.save(
            SourceAccount(
              id: source.id,
              provider: 'baidu',
              accountId: credential.accountId,
              authProfileId: credential.authProfileId,
              displayName: 'iPad fixture',
              credentialRef: credentialRef,
              createdAt: now,
              updatedAt: now,
              enabled: true,
              lifecycle: SourceLifecycle.configured,
            ),
          );
        } else {
          // Restore registered the account using Keychain, without network.
          // Replace the provider only for file I/O against the synthetic CBZ.
          expect(deps.sources.registry.contains(source.id), isTrue);
          deps.sources.registry.unregister(source.id);
        }
        deps.sources.registry.register(source);
        await tester.pumpWidget(IPadComicNotesApp(dependencies: deps));
        await tester.pumpAndSettle();
        return deps;
      }

      Future<void> pumpUntil(bool Function() ready) async {
        final deadline = DateTime.now().add(const Duration(seconds: 15));
        while (!ready() && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump();
      }

      Future<void> selectDestination(String label) async {
        await tapLibraryDestination(tester, label);
        await tester.pumpAndSettle();
      }

      Future<void> goBack() async {
        final tooltip = MaterialLocalizations.of(
          tester.element(find.byType(Scaffold).last),
        ).backButtonTooltip;
        await tester.tap(find.byTooltip(tooltip).hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> showSeries(LibraryEntry entry) async {
        await selectDestination('漫画');
        final switchToSeries = find.byTooltip('切换到系列');
        if (switchToSeries.evaluate().isNotEmpty) {
          await tester.tap(switchToSeries);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.widgetWithText(CNPosterCard, entry.series.title));
        await tester.pumpAndSettle();
      }

      Finder volumeRow(LibraryEntry entry) => find.widgetWithText(
        ListTile,
        volumeDisplayName(entry, includeVolumeTitle: true),
      );

      Future<void> openVolume(LibraryEntry entry) async {
        final row = volumeRow(entry);
        await tester.ensureVisible(row);
        await tester.tap(row);
        // Opening a local or remote archive can outlive the route animation.
        final reader = find.byType(ComicReaderScreen);
        await pumpUntil(() => reader.evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        expect(reader, findsOneWidget, reason: 'Open volume failed');
      }

      Future<void> openDownloadQueue() async {
        await selectDestination('已下载');
        await tester.tap(find.byTooltip('下载队列'));
        await tester.pumpAndSettle();
      }

      DocumentReplica verifyDownload(AppDependencies deps, DocumentId id) {
        final item = deps.downloadQueue.itemFor(id);
        final status = deps.offline.status(id);
        expect(
          item?.state,
          DownloadQueueState.completed,
          reason: item?.reason ?? status?.error,
        );
        expect(status?.phase, OfflinePhase.completed);
        expect(status?.written, bytes.length);
        final replica = deps.offline.replicas
            .replicasForDocument(id)
            .singleWhere((replica) => replica.id == status!.replicaId);
        expect(replica.kind, DocumentReplicaKind.managedLocal);
        expect(replica.availability, DocumentAvailability.available);
        expect(p.isWithin(root.path, replica.locator.value), isTrue);
        return replica;
      }

      Future<DocumentReplica> finishDownload(
        AppDependencies deps,
        DocumentId id,
      ) async {
        await pumpUntil(
          () => switch (deps.downloadQueue.itemFor(id)?.state) {
            DownloadQueueState.completed ||
            DownloadQueueState.needsAttention => true,
            _ => false,
          },
        );
        final replica = verifyDownload(deps, id);
        expect(find.textContaining('下载完成'), findsOneWidget);
        expect(
          await sha256.bind(File(replica.locator.value).openRead()).first,
          sha256.convert(bytes),
        );
        return replica;
      }

      final checkpoint = File(p.join(root.path, 'reading.json'));
      final container = p.basename(p.dirname(p.dirname(root.path)));
      final saved = resuming
          ? jsonDecode(await checkpoint.readAsString()) as Map<String, Object?>
          : null;
      final String documentId;
      final String? replicaId;
      if (saved != null) {
        expect(saved['pid'], isA<int>());
        expect(saved['pid'], isNot(pid));
        debugPrint(
          'iPad test data container identity changed: ${saved['container'] != container}',
        );
        documentId = saved['documentId'] as String;
        replicaId = recovering ? null : saved['replicaId'] as String;
      } else {
        expect(await keychain.read(credentialRef), isNull);
        await keychain.write(credentialRef, credential);
        expect(
          (await keychain.read(credentialRef))?.encode(),
          credential.encode(),
        );
        await keychain.write(credentialRef, renewed);
        final first = await launch(seed: true);
        await selectDestination('网盘来源');
        await tester.tap(find.byTooltip('管理网盘账号'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AccountSheet),
            matching: find.text('iPad fixture'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(TextButton, 'iPad fixture'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Folder'));
        await tester.pumpAndSettle();
        expect(find.text('Volume.cbz'), findsOneWidget);
        expect(source.opens, 0);
        await tester.tap(find.widgetWithText(TextButton, '加入资料库'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, '新系列标题'),
          'iPad fixture series',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, '卷册标题'),
          'iPad fixture volume',
        );
        await tester.tap(find.text('加入书库'));
        await tester.pumpAndSettle();
        final imported = first.catalog.entries.single;
        await openVolume(imported);
        final entry = first.catalog.entries.single;
        expect(entry.document.pageCount, 3);
        documentId = entry.document.id.value;
        await tester.tap(find.byTooltip('下一页'));
        await tester.pumpAndSettle();
        expect(first.catalog.entries.single.progress?.pageIndex, 1);
        await tester.tap(find.byTooltip('阅读'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('从右向左'));
        await tester.tap(find.text('从右向左'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        final preferences =
            jsonDecode(
                  await File(
                    p.join(root.path, 'reader-preferences.json'),
                  ).readAsString(),
                )
                as Map<String, dynamic>;
        expect(
          preferences['series'][entry.series.id.value]['direction'],
          'rightToLeft',
        );
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();
        expect(find.byType(ComicReaderScreen), findsOneWidget);
        expect(source.listed, [
          BaiduLocator.directory('/'),
          childDirectory.locator,
        ]);
        expect(source.opens, greaterThan(0));
        await goBack();

        await showSeries(entry);
        await tester.ensureVisible(volumeRow(entry));
        await tester.tap(find.byTooltip('加入队列'));
        await tester.pumpAndSettle();
        expect(first.downloadQueue.running, isTrue);
        expect(
          first.downloadQueue.itemFor(entry.document.id)?.state,
          isIn([
            DownloadQueueState.waiting,
            DownloadQueueState.active,
            DownloadQueueState.completed,
          ]),
        );
        await goBack();
        await openDownloadQueue();
        if (interrupting) {
          final id = entry.document.id;
          await pumpUntil(() => (first.offline.status(id)?.written ?? 0) > 0);
          final transfer = first.offline.status(id)!;
          expect(first.downloadQueue.active?.documentId, id);
          expect(transfer.phase, OfflinePhase.transferring);
          expect(transfer.written, greaterThan(0));
          expect(transfer.written, lessThan(transfer.size));
          expect(transfer.ownsFinal, isFalse);
          expect(
            first.offline.replicas.replicasForDocument(id).map((r) => r.kind),
            isNot(contains(DocumentReplicaKind.managedLocal)),
          );
          expect(
            await first.offline.files.length('staging/${transfer.id}.part'),
            transfer.written,
          );
          final ready = File('${checkpoint.path}.pending');
          await ready.writeAsString(
            jsonEncode({
              'pid': pid,
              'container': container,
              'documentId': documentId,
              'operationId': transfer.id,
              'written': transfer.written,
              'size': transfer.size,
            }),
            flush: true,
          );
          await ready.rename(checkpoint.path);
          await Future<void>.delayed(const Duration(seconds: 45));
          fail('Host did not terminate Runner during the partial download.');
        }
        final replica = await finishDownload(first, entry.document.id);
        replicaId = replica.id.value;
        await close();
        if (phase == 'write') {
          await checkpoint.writeAsString(
            jsonEncode({
              'pid': pid,
              'container': container,
              'documentId': documentId,
              'replicaId': replicaId,
            }),
            flush: true,
          );
          retain = true;
          return;
        }
      }

      final restored = await launch(seed: false);
      expect((await keychain.read(credentialRef))?.encode(), renewed.encode());
      final entry = restored.catalog.entries.single;
      expect(entry.document.id.value, documentId);
      if (recovering) {
        final id = entry.document.id;
        final priorOperation = saved!['operationId'] as String;
        final interrupted = restored.offline.status(id);
        expect(interrupted?.id, priorOperation);
        expect(interrupted?.phase, OfflinePhase.interrupted);
        expect(interrupted?.written, saved['written']);
        expect(
          await restored.offline.files.length('staging/$priorOperation.part'),
          isNull,
        );
        expect(
          restored.offline.replicas.replicasForDocument(id).map((r) => r.kind),
          isNot(contains(DocumentReplicaKind.managedLocal)),
        );
        final item = restored.downloadQueue.itemFor(id);
        expect(item?.state, DownloadQueueState.waiting);
        expect(item?.reason, 'interrupted');
        expect(restored.downloadQueue.running, isFalse);
        await openDownloadQueue();
        expect(find.textContaining('上次下载中断'), findsOneWidget);
        await tester.tap(find.text('继续队列'));
        final downloaded = await finishDownload(restored, id);
        expect(downloaded.id.value, isNot('offline-$priorOperation'));
        await goBack();
      } else {
        expect(verifyDownload(restored, entry.document.id).id.value, replicaId);
      }
      expect(entry.progress?.pageIndex, 1);
      await selectDestination('网盘来源');
      await tester.tap(find.byTooltip('管理网盘账号'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('断开连接'));
      await tester.tap(find.text('断开连接'));
      await pumpUntil(
        () =>
            restored.accounts.accounts.records.all().single.lifecycle ==
            SourceLifecycle.disconnected,
      );
      expect(
        restored.accounts.accounts.records.all().single.lifecycle,
        SourceLifecycle.disconnected,
      );
      expect(restored.sources.registry.contains(source.id), isFalse);
      expect(await keychain.read(credentialRef), isNull);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await showSeries(entry);
      final position = find.descendant(
        of: volumeRow(entry),
        matching: find.text('2 / 3'),
      );
      expect(tester.widget<Text>(position).semanticsLabel, '第 2 / 3 页');
      final requests = (source.opens, source.reads, source.stats, source.lists);
      await openVolume(entry);
      final reader = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(reader.initialPage, 1);
      expect(reader.preferences.direction, 'rightToLeft');
      expect(reader.document.id, entry.document.id);
      expect(reader.document.pageAt(1).id, entry.progress?.pageId);
      await checkImage(await reader.document.readPage(1));
      expect((
        source.opens,
        source.reads,
        source.stats,
        source.lists,
      ), requests);
      await goBack();
      const pdfId = DocumentId('synced-pdf');
      final fingerprint =
          'pdf-sha256:${sha256.convert(utf8.encode('peer-pdf'))}';
      final syncedCatalog = restored.catalog as SqliteLibraryCatalog;
      expect(
        syncedCatalog.mergeLibraryEntries([
          LibraryEntry(
            series: entry.series,
            publication: Publication(
              id: const PublicationId('synced-pdf-publication'),
              seriesId: entry.series.id,
              title: '从 Mac 同步的 PDF',
            ),
            document: Document(
              id: pdfId,
              format: DocumentFormat.pdf,
              fingerprint: fingerprint,
              pageCount: 3,
            ),
            isSyncedOnly: true,
          ),
        ]),
        1,
      );
      expect(
        syncedCatalog.mergeReadingProgress({
          (format: 'pdf', fingerprint: fingerprint, pageCount: 3): (
            pageIndex: 1,
            completed: false,
            updatedAt: now,
          ),
        }),
        1,
      );
      final pdf = syncedCatalog.browseDocument(pdfId)!;
      expect(pdf.isSyncedOnly, isTrue);
      expect(pdf.replica, isNull);
      expect(pdf.progress?.pageIndex, 1);
      await showSeries(entry);
      final pdfRow = volumeRow(pdf);
      expect(pdfRow, findsOneWidget);
      expect(tester.widget<ListTile>(pdfRow).onTap, isNotNull);
      expect(
        find.descendant(of: pdfRow, matching: find.byType(OfflineActions)),
        findsNothing,
      );
      await close();
    },
  );
}

class _StreamedDownloadFixture extends RemoteFixture
    implements DownloadStorageSource {
  _StreamedDownloadFixture(super.bytes, {required this.stall});
  final bool stall;

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
    browse: true,
    stat: true,
    randomAccess: true,
    download: true,
  );

  @override
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async* {
    final midpoint = bytes.length ~/ 2;
    yield bytes.sublist(0, midpoint);
    if (stall) await cancellation!.wait(Completer<void>().future);
    yield bytes.sublist(midpoint);
  }
}
