import 'dart:io';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'remote_fixture.dart';
import 'remote_format_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final format in [DocumentFormat.epub, DocumentFormat.mobi]) {
    test(
      'remote ${format.name} registers without reads, prepares and reopens with stable pages',
      () async {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final catalog = SqliteLibraryCatalog(db);
        final remote = RemoteFixture(
          Uint8List.fromList(
            format == DocumentFormat.epub ? epubFixture() : mobiFixture(),
          ),
        );
        final registry = SourceRegistry([remote, const LocalStorageSource()]);
        final importer = AddRemotePublication(
          catalog: catalog,
          validateFirstPage: (_) async {},
          inspector: const LocalDocumentFactory(),
        );
        final entry = SourceEntry(
          locator: SourceLocator('book'),
          name: 'Book.${format.name.toUpperCase()}',
          kind: SourceEntryKind.file,
        );
        final binding = SourceBinding(registry, remote);
        final registered = await importer.register(
          binding: binding,
          entry: entry,
          title: 'Book',
          newSeriesTitle: 'Series',
          cancellation: CancellationController().token,
        );
        expect(remote.reads, 0);
        expect(registered.entry.document.format, format);
        final prepared = await importer.execute(
          binding: binding,
          entry: entry,
          title: 'Book',
          seriesId: registered.entry.series.id,
          cancellation: CancellationController().token,
        );
        expect(prepared.entry.document.pageCount, 2);
        expect(prepared.entry.document.id, registered.entry.document.id);
        final store = SqliteDocumentStore(db);
        final opener = OpenDocumentUseCase(
          documents: store,
          replicas: store,
          pageMaps: catalog,
          sources: registry,
          factory: const LocalDocumentFactory(),
        );
        final book = await opener.execute(registered.entry.document.id);
        expect(await book.readPage(0), isNot(await book.readPage(1)));
        expect(
          book.documentPages.map((p) => p.id),
          prepared.entry.documentPages.map((p) => p.id),
        );
        await book.close();
        expect(remote.opens, remote.closes);
        if (format == DocumentFormat.epub) {
          expect(remote.transferred, lessThan(remote.bytes.length));
        }
        final directory = await Directory.systemTemp.createTemp(
          'remote-offline-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final offline = OfflineCoordinator(
          store: SqliteOfflineStore(db),
          documents: store,
          replicas: store,
          registry: registry,
          files: OfflineFiles(await directory.resolveSymbolicLinks()),
          usage: ReplicaUsage(),
          validateImage: (_) async {},
          inspector: const LocalDocumentFactory(),
        );
        final downloaded = await offline.download(registered.entry.document.id);
        expect(
          downloaded.phase,
          OfflinePhase.completed,
          reason: downloaded.error,
        );
        final reads = remote.reads;
        remote.readError = StateError('network unavailable');
        final local = await opener.execute(registered.entry.document.id);
        expect(await local.readPage(0), isNot(await local.readPage(1)));
        expect(remote.reads, reads);
        await local.close();
      },
    );
  }

  test(
    'remote PDF caches atomically, reopens without body transfer and removes failed staging',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'remote-pdf-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      const channel = MethodChannel('comicnotes/pdf');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'open' => {'handle': 'test', 'pageCount': 2},
          'render' => Uint8List.fromList([call.arguments['index'] as int]),
          'close' => null,
          _ => throw StateError(call.method),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final remote = RemoteFixture(
        Uint8List.fromList(List.generate(1200000, (i) => i % 256)),
      );
      final factory = LocalDocumentFactory(pdfCacheDirectory: directory.path);
      Future<ComicDocument> open([String? fingerprint]) async =>
          factory.inspect(
            id: const DocumentId('pdf'),
            format: DocumentFormat.pdf,
            source: await remote.openRandomAccess(SourceLocator('pdf')),
            expectedFingerprint: fingerprint,
          );
      final first = await open();
      expect(await first.readPage(0), [0]);
      expect(await first.readPage(1), [1]);
      final fingerprint = first.fingerprint;
      await first.close();
      expect(remote.transferred, remote.bytes.length);
      final transferred = remote.transferred;
      final second = await open(fingerprint);
      expect(remote.transferred, transferred);
      await second.close();
      expect(await directory.list().length, 1);
      remote.readError = StateError('interrupted');
      await expectLater(open(), throwsStateError);
      expect(await directory.list().length, 1);
      expect(remote.opens, remote.closes);
      remote.readError = null;
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final registry = SourceRegistry([remote, const LocalStorageSource()]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
        inspector: factory,
      );
      final added = await importer.execute(
        binding: SourceBinding(registry, remote),
        entry: SourceEntry(
          locator: SourceLocator('pdf'),
          name: 'Book.pdf',
          kind: SourceEntryKind.file,
        ),
        title: 'PDF',
        newSeriesTitle: 'Series',
        cancellation: CancellationController().token,
      );
      final store = SqliteDocumentStore(db);
      final offline = OfflineCoordinator(
        store: SqliteOfflineStore(db),
        documents: store,
        replicas: store,
        registry: registry,
        files: OfflineFiles(
          '${await directory.resolveSymbolicLinks()}/offline',
        ),
        usage: ReplicaUsage(),
        validateImage: (_) async {},
        inspector: factory,
      );
      final downloaded = await offline.download(added.entry.document.id);
      expect(
        downloaded.phase,
        OfflinePhase.completed,
        reason: downloaded.error,
      );
      remote.readError = StateError('offline');
      final reads = remote.reads;
      final book = await OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
        factory: factory,
      ).execute(added.entry.document.id);
      expect(await book.readPage(1), [1]);
      expect(remote.reads, reads);
      await book.close();
    },
  );
}
