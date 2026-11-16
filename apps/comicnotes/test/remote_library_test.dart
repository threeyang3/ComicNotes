import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'remote_fixture.dart';

void main() {
  late Database db;
  late SqliteLibraryCatalog catalog;
  late RemoteFixture remote;
  late SourceRegistry registry;
  late SourceSession session;
  late SourceBinding binding;
  late AddRemotePublication importer;
  final archive = remoteArchive();
  setUp(() {
    db = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(db);
    remote = RemoteFixture(archive);
    session = SourceSession();
    final runtime = SessionStorageSource(remote, session);
    registry = SourceRegistry([runtime]);
    binding = SourceBinding(registry, runtime);
    importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: checkImage,
      cacheBlockSize: 32768,
      cacheMaxBytes: 262144,
    );
  });
  tearDown(() => db.dispose());
  Future<RemoteImportResult> add({
    SourceEntry? entry,
    SeriesId? series,
    CancellationController? cancellation,
  }) => importer.execute(
    binding: binding,
    entry: entry ?? candidate,
    title: 'Volume',
    seriesId: series,
    newSeriesTitle: 'Series',
    cancellation: (cancellation ?? CancellationController()).token,
  );

  test('the inferred edition is committed before prepared metadata', () async {
    remote.bytes = remoteArchive(
      count: 1,
      comicInfo: '<ComicInfo><Publisher>集英社</Publisher></ComicInfo>',
    );
    String? beforeMetadata;
    importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: checkImage,
      onPreparedMetadata: (id, fingerprint, info) {
        beforeMetadata = catalog
            .findRemote(remote.id, candidate.locator)
            ?.edition;
        fillComicSourceMetadata(catalog, id, fingerprint, info);
      },
    );
    final result = await importer.execute(
      binding: binding,
      entry: candidate,
      title: 'Volume',
      newSeriesTitle: 'Series',
      edition: '台版 · 东立',
      cancellation: CancellationController().token,
    );
    expect(beforeMetadata?.split(' · '), unorderedEquals(['台版', '东立']));
    expect(result.entry.editionPublisher, '集英社');
    expect(editionIdentityForEntry(result.entry).publisher, '集英社');
    expect(result.entry.edition ?? '', isNot(contains('东立')));
    expect(result.entry.editionIsManual, isFalse);
  });

  test(
    'D13 inspection cleanup cannot replace the original image error',
    () async {
      const original = ComicDocumentException('synthetic invalid image');
      remote.closeError = StateError('synthetic cleanup failure');
      importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async => throw original,
      );
      await expectLater(add(), throwsA(same(original)));
      expect(remote.closes, 1);
      expect(catalog.entries, isEmpty);
    },
  );
  test('D05 unsupported entry never opens a remote stream', () async {
    await expectLater(
      add(
        entry: SourceEntry(
          locator: SourceLocator('unsupported'),
          name: 'File.txt',
          kind: SourceEntryKind.file,
        ),
      ),
      throwsA(isA<RemoteImportException>()),
    );
    expect(remote.opens, 0);
    expect(catalog.entries, isEmpty);
  });
  test(
    'D12 D13 cancel after inspection opens closes the late document without commit',
    () async {
      final ready = Completer<void>(), release = Completer<void>();
      importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
        inspector: _DelayedInspector(ready, release),
      );
      final cancel = CancellationController();
      final assertion = expectLater(
        add(cancellation: cancel),
        throwsA(isA<SourceException>()),
      );
      await ready.future;
      cancel.cancel();
      release.complete();
      await assertion;
      expect(remote.closes, 1);
      expect(catalog.entries, isEmpty);
    },
  );
  test(
    'D04 source switch and disconnect reject a late directory result',
    () async {
      final other = RemoteFixture(archive, id: const SourceId('other'));
      registry.register(other);
      final descriptors = [
        BrowseSourceInfo(
          remote.id,
          'A',
          SourceLocator('opaque-root'),
          'configured',
        ),
        BrowseSourceInfo(
          other.id,
          'B',
          SourceLocator('opaque-root'),
          'configured',
        ),
      ];
      final model = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: importer,
        describeSources: () => descriptors,
      );
      addTearDown(model.dispose);
      final pending = Completer<List<SourceEntry>>();
      remote.listOverride = (_) => pending.future;
      final selecting = model.select(descriptors.first);
      await model.select(descriptors.last);
      pending.complete([candidate]);
      await selecting;
      expect(model.selected, other.id);
      expect(model.entries.single, childDirectory);
      final second = Completer<List<SourceEntry>>();
      other.listOverride = (_) => second.future;
      final refreshing = model.refresh();
      registry.unregister(other.id);
      second.complete([candidate]);
      await refreshing;
      expect(model.selected, isNull);
      expect(model.entries, isEmpty);
    },
  );
  test(
    'D12 a committed result remains authoritative after view departure',
    () async {
      final memory = _AfterCommitCatalog();
      final model = SourcesController(
        registry: registry,
        catalog: memory,
        importer: AddRemotePublication(
          catalog: memory,
          validateFirstPage: checkImage,
        ),
        describeSources: () => [
          BrowseSourceInfo(
            remote.id,
            'A',
            SourceLocator('opaque-root'),
            'configured',
          ),
        ],
      );
      addTearDown(model.dispose);
      await model.select(model.sources.single);
      memory.afterCommit = model.leave;
      final result = await model.add(
        candidate,
        title: 'Committed',
        newSeriesTitle: 'Series',
      );
      expect(result!.created, isTrue);
      expect(memory.entries, hasLength(1));
      expect(model.selected, isNull);
    },
  );
  test(
    'D06 D07 D18 new series then second volume preserves current series metadata and bounded bytes',
    () async {
      final first = await add();
      expect(first.created, isTrue);
      expect(first.entry.document.pageCount, 12);
      expect(remote.transferred, lessThan(archive.length ~/ 2));
      debugPrint(
        'F3D synthetic import: archive=${archive.length}, bytes=${remote.transferred}, reads=${remote.reads}',
      );
      expect(remote.closes, 1);
      expect(catalog.entries.single.progress, isNull);
      final bytesBeforeOpen = remote.transferred,
          requestsBeforeOpen = remote.reads;
      final documents = SqliteDocumentStore(db);
      final opened = await OpenDocumentUseCase(
        documents: documents,
        replicas: documents,
        pageMaps: catalog,
        sources: registry,
        remoteCacheBlockSize: 32768,
        remoteCacheMaxBytes: 262144,
      ).execute(first.entry.document.id);
      await checkImage(await opened.readPage(0));
      await opened.close();
      expect(
        remote.transferred - bytesBeforeOpen,
        lessThan(archive.length ~/ 2),
      );
      debugPrint(
        'F3D synthetic first open: bytes=${remote.transferred - bytesBeforeOpen}, reads=${remote.reads - requestsBeforeOpen}',
      );
      db.execute('UPDATE series SET author=?, description=? WHERE id=?', [
        'Edited author',
        'Edited description',
        first.entry.series.id.value,
      ]);
      await add(
        entry: SourceEntry(
          locator: SourceLocator('another-file'),
          name: 'Volume.cbz',
          kind: SourceEntryKind.file,
        ),
        series: first.entry.series.id,
      );
      expect(catalog.seriesSummaries, hasLength(1));
      expect(catalog.seriesSummaries.single.publicationCount, 2);
      expect(catalog.seriesSummaries.single.series.author, 'Edited author');
      expect(
        catalog.seriesSummaries.single.series.description,
        'Edited description',
      );
    },
  );
  test(
    'D09 concurrent duplicate preserves stable IDs, progress, annotations and original series',
    () async {
      final results = await Future.wait([add(), add()]);
      expect(results.where((r) => r.created), hasLength(1));
      final first = results.first.entry;
      expect(results.last.entry.document.id, first.document.id);
      catalog.updateProgress(
        DocumentProgress(
          updatedAt: DateTime.utc(2026),
          documentId: first.document.id,
          pageId: first.documentPages[2].id,
          pageIndex: 2,
        ),
      );
      final notes = SqliteAnnotationStore(db);
      notes.save(
        Annotation(
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          id: 'note',
          documentId: first.document.id,
          pageId: first.documentPages[2].id,
          kind: AnnotationKind.region,
          body: 'Synthetic note',
          region: NormalizedRect(.1, .1, .3, .3),
        ),
      );
      final repeated = await importer.execute(
        binding: binding,
        entry: candidate,
        title: 'Different',
        newSeriesTitle: 'Different series',
        cancellation: CancellationController().token,
      );
      expect(repeated.created, isFalse);
      expect(repeated.entry.series.id, first.series.id);
      expect(catalog.entries, hasLength(1));
      expect(catalog.entries.single.progress!.pageIndex, 2);
      expect(notes.forDocument(first.document.id), hasLength(1));
      expect(
        catalog.pagesForDocument(first.document.id).map((p) => p.id),
        first.documentPages.map((p) => p.id),
      );
    },
  );
  test(
    'D10 all replicas, distinct accounts and opaque locators participate in identity',
    () async {
      final first = (await add()).entry;
      db.execute(
        "INSERT INTO document_replicas (id,document_id,source_id,location,kind,availability,updated_at) VALUES (?,?,?,?,?,?,?)",
        [
          'preferred',
          first.document.id.value,
          'local',
          '/synthetic',
          'managedLocal',
          'available',
          '2099-01-01T00:00:00Z',
        ],
      );
      expect(catalog.entries.single.replica!.sourceId, const SourceId('local'));
      expect((await add()).entry.document.id, first.document.id);
      final other = RemoteFixture(archive, id: const SourceId('account-B'));
      registry.register(other);
      await importer.execute(
        binding: SourceBinding(registry, other),
        entry: candidate,
        title: 'Same name',
        newSeriesTitle: 'Other',
        cancellation: CancellationController().token,
      );
      expect(catalog.entries, hasLength(2));
    },
  );
  for (final kind in ['zip', 'empty', 'image', 'timeout', 'changed']) {
    test(
      'D08 $kind failure creates no partial records and closes owned source',
      () async {
        if (kind == 'zip') remote.bytes = Uint8List.fromList([1, 2, 3]);
        if (kind == 'empty') {
          remote.bytes = remoteArchive(count: 1, empty: true);
        }
        if (kind == 'image') {
          remote.bytes = remoteArchive(count: 1, badImage: true);
        }
        if (kind == 'timeout') {
          remote.readError = const SourceException(
            retryable: true,
            kind: SourceErrorKind.timeout,
            message: 'synthetic',
          );
        }
        if (kind == 'changed') {
          importer = AddRemotePublication(
            catalog: catalog,
            validateFirstPage: (bytes) async {
              await checkImage(bytes);
              remote.revision = 'v2';
            },
          );
        }
        await expectLater(add(), throwsA(anything));
        expect(catalog.entries, isEmpty);
        for (final table in [
          'series',
          'publications',
          'documents',
          'document_replicas',
          'document_pages',
        ]) {
          expect(db.select('SELECT COUNT(*) AS n FROM $table').single['n'], 0);
        }
        expect(remote.closes, 1);
      },
    );
  }
  test('D11 SQL write failure rolls back new series and all records', () async {
    db.execute(
      "CREATE TRIGGER fail_page BEFORE INSERT ON document_pages BEGIN SELECT RAISE(ABORT,'synthetic'); END",
    );
    await expectLater(add(), throwsA(isA<SqliteException>()));
    for (final table in [
      'series',
      'publications',
      'documents',
      'publication_documents',
      'document_replicas',
      'document_pages',
    ]) {
      expect(db.select('SELECT COUNT(*) AS n FROM $table').single['n'], 0);
    }
  });
  test(
    'D11 ambiguous historical replicas are reported without deletion',
    () async {
      final first = (await add()).entry;
      final second = (await add(
        entry: SourceEntry(
          locator: SourceLocator('other'),
          name: 'Other.cbz',
          kind: SourceEntryKind.file,
        ),
      )).entry;
      db.execute(
        'INSERT INTO publication_documents (publication_id, document_id) VALUES (?, ?)',
        [second.publication.id.value, first.document.id.value],
      );
      expect(
        () => catalog.findRemote(remote.id, candidate.locator),
        throwsA(isA<RemoteImportException>()),
      );
      expect(catalog.entries, hasLength(3));
      expect(catalog.pagesForDocument(first.document.id), hasLength(12));
    },
  );
  for (final revoke in [false, true]) {
    test(
      'D12 D13 late source creation after ${revoke ? 'disconnect' : 'cancel'} closes without import',
      () async {
        final started = Completer<void>(), release = Completer<void>();
        remote.beforeOpen = () async {
          started.complete();
          await release.future;
        };
        final cancellation = CancellationController();
        final assertion = expectLater(
          add(cancellation: cancellation),
          throwsA(isA<SourceException>()),
        );
        await started.future;
        if (revoke) {
          session.revoke();
          registry.unregister(remote.id);
        } else {
          cancellation.cancel();
        }
        release.complete();
        await assertion;
        expect(catalog.entries, isEmpty);
        expect(remote.closes, 1);
      },
    );
  }
  test(
    'D12 transaction precommit cancellation rolls back, cancellation after return does not',
    () async {
      final first = (await add()).entry;
      final data = RemoteImport(
        document: first.document,
        replica: first.replica!,
        pages: first.documentPages,
        title: 'V',
        newSeriesTitle: 'S',
      );
      final other = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(other.close);
      expect(
        () => other.importRemote(
          data,
          beforeCommit: () => throw const RemoteImportException('cancelled'),
        ),
        throwsA(isA<RemoteImportException>()),
      );
      expect(other.entries, isEmpty);
      final cancellation = CancellationController();
      final committed = other.importRemote(
        data,
        beforeCommit: cancellation.token.throwIfCancelled,
      );
      cancellation.cancel();
      expect(committed.created, isTrue);
      expect(other.entries, hasLength(1));
    },
  );
  test(
    'D15 D16 actual file database reopen retains identities; disconnected cached document fails',
    () async {
      final dir = Directory.systemTemp.createTempSync('comicnotes-f3d-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/test.sqlite';
      final disk = sqlite3.open(path);
      final diskCatalog = SqliteLibraryCatalog(disk);
      final now = DateTime.utc(2026);
      final credential = CredentialBundle(
        accessToken: 'synthetic-access',
        refreshToken: 'synthetic-refresh',
        receivedAt: now,
        expiresAt: now.add(const Duration(hours: 1)),
        scope: 'fixture',
        accountId: 'synthetic-account',
        authProfileId: 'synthetic-profile',
        revision: 1,
      );
      final secure = _SyntheticCredentials(credential);
      SqliteSourceAccountStore(disk).save(
        SourceAccount(
          id: remote.id,
          provider: 'fixture',
          accountId: credential.accountId,
          authProfileId: credential.authProfileId,
          displayName: 'Synthetic',
          credentialRef: 'comicnotes/test',
          createdAt: now,
          updatedAt: now,
          lifecycle: SourceLifecycle.configured,
          enabled: true,
        ),
      );

      final result =
          await AddRemotePublication(
            catalog: diskCatalog,
            validateFirstPage: checkImage,
            cacheBlockSize: 32768,
          ).execute(
            binding: binding,
            entry: candidate,
            title: 'Volume',
            newSeriesTitle: 'Series',
            cancellation: CancellationController().token,
          );
      final entry = result.entry;
      diskCatalog.updateProgress(
        DocumentProgress(
          updatedAt: DateTime.utc(2026),
          documentId: entry.document.id,
          pageId: entry.documentPages[3].id,
          pageIndex: 3,
        ),
      );
      SqliteAnnotationStore(disk).save(
        Annotation(
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          id: 'note',
          documentId: entry.document.id,
          pageId: entry.documentPages[3].id,
          kind: AnnotationKind.region,
          body: 'Saved',
          region: NormalizedRect(.1, .1, .3, .3),
        ),
      );
      disk.dispose();
      final reopened = sqlite3.open(path);
      addTearDown(reopened.dispose);
      final restored = SqliteLibraryCatalog(reopened);
      final store = SqliteDocumentStore(reopened);
      final freshRegistry = SourceRegistry();
      final sourceAccounts = SourceAccounts(
        records: SqliteSourceAccountStore(reopened),
        credentials: secure,
        registry: freshRegistry,
        factory: (record, bundle, session, save, repair) => AccountRuntime(
          SessionStorageSource(RemoteFixture(archive, id: record.id), session),
          () {},
        ),
      );
      await sourceAccounts.restore();
      expect(freshRegistry.contains(entry.replica!.sourceId), isTrue);
      final opened = await OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: restored,
        sources: freshRegistry,
      ).execute(entry.document.id);
      await checkImage(await opened.readPage(3));
      expect(
        restored.entries.single.progress!.pageId,
        entry.documentPages[3].id,
      );
      expect(opened.documentPages[3].id, entry.documentPages[3].id);
      expect(
        SqliteAnnotationStore(
          reopened,
        ).forDocument(entry.document.id).single.body,
        'Saved',
      );
      await sourceAccounts.disconnect(remote.id);
      await expectLater(opened.readPage(3), throwsA(isA<SourceException>()));
      await opened.close();
      expect(restored.entries, hasLength(1));
      final repeated =
          await AddRemotePublication(
            catalog: restored,
            validateFirstPage: checkImage,
          ).execute(
            binding: binding,
            entry: candidate,
            title: 'Again',
            newSeriesTitle: 'Again',
            cancellation: CancellationController().token,
          );
      expect(repeated.created, isFalse);
      expect(repeated.entry.document.id, entry.document.id);
    },
  );
  test(
    'D09 changed content duplicate never overwrites original fingerprint',
    () async {
      final first = (await add()).entry;
      remote.bytes = remoteArchive(count: 2);
      await expectLater(
        add(),
        throwsA(isA<ComicDocumentFingerprintMismatch>()),
      );
      expect(
        catalog.entries.single.document.fingerprint,
        first.document.fingerprint,
      );
      expect(catalog.pagesForDocument(first.document.id), hasLength(12));
    },
  );
  test(
    'D02 D03 D04 D05 controller navigation, large directory, stale result, error and browse-only',
    () async {
      final model = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: importer,
        describeSources: () => [
          BrowseSourceInfo(
            remote.id,
            'Synthetic',
            SourceLocator('opaque-root'),
            'configured',
          ),
        ],
      );
      addTearDown(model.dispose);
      await model.select(model.sources.single);
      await model.enter(childDirectory);
      expect(model.path.map((p) => p.locator), [
        SourceLocator('opaque-root'),
        childDirectory.locator,
      ]);
      await model.goTo(0);
      expect(remote.listed.last, SourceLocator('opaque-root'));
      final late = Completer<List<SourceEntry>>();
      remote.listOverride = (_) => late.future;
      final slow = model.refresh();
      remote.listOverride = (_) async => List.generate(
        2000,
        (i) => SourceEntry(
          locator: SourceLocator('id-$i'),
          name: '$i.cbz',
          kind: SourceEntryKind.file,
        ),
      );
      await model.refresh();
      late.complete([]);
      await slow;
      expect(model.entries, hasLength(2000));
      remote.listOverride = (_) async => throw const SourceException(
        retryable: true,
        kind: SourceErrorKind.offline,
        message: 'secret URL must not be displayed',
      );
      await model.refresh();
      expect(model.state, DirectoryState.error);
      expect(model.error, isNot(contains('secret')));
      remote.listOverride = (_) async => [];
      await model.refresh();
      expect(model.state, DirectoryState.empty);
      expect(remote.opens, 0);
      expect(catalog.entries, isEmpty);
      final pending = Completer<List<SourceEntry>>();
      remote.listOverride = (_) => pending.future;
      final loading = model.refresh();
      model.leave();
      pending.complete([candidate]);
      await loading;
      expect(model.entries, isEmpty);
      expect(model.selected, isNull);
    },
  );
}

class _DelayedInspector implements DocumentInspector {
  _DelayedInspector(this.ready, this.release);
  final Completer<void> ready, release;
  @override
  Future<ComicDocument> inspect({
    required DocumentId id,
    required DocumentFormat format,
    required RandomAccessDataSource source,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    final document = await const DefaultDocumentFactory().inspect(
      id: id,
      format: format,
      source: source,
      pageMap: pageMap,
      expectedFingerprint: expectedFingerprint,
    );
    ready.complete();
    await release.future;
    return document;
  }
}

class _AfterCommitCatalog extends MemoryLibraryCatalog {
  void Function()? afterCommit;
  @override
  RemoteImportResult importRemote(
    RemoteImport data, {
    required void Function() beforeCommit,
  }) {
    final result = super.importRemote(data, beforeCommit: beforeCommit);
    afterCommit?.call();
    return result;
  }
}

class _SyntheticCredentials implements CredentialStore {
  _SyntheticCredentials(this.value);
  CredentialBundle? value;
  @override
  Future<CredentialBundle?> read(String reference) async => value;
  @override
  Future<void> write(String reference, CredentialBundle bundle) async {
    value = bundle;
  }

  @override
  Future<void> delete(String reference) async {
    value = null;
  }
}
