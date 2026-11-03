import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes/features/sources/source_errors.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_lifecycle_test.dart' show driveWork;
import 'offline_replica_test.dart' show OfflineFixture;
import 'remote_fixture.dart' show checkImage;
import 'source_ui_test.dart' show pumpReal;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late OfflineFixture fixture;
  setUp(() async {
    fixture = OfflineFixture();
    await fixture.init();
  });
  tearDown(() => fixture.close());

  test(
    'completed download opens through app preparation after logout and SQLite restart',
    () async {
      await fixture.download();
      final identity = fixture.identity();
      final requests = _requests(fixture);
      _logout(fixture);
      fixture.db.dispose();
      fixture.registry = SourceRegistry([const LocalStorageSource()]);
      fixture.openDb();
      await fixture.coordinator.recover();
      final preparation = _preparation(fixture);
      try {
        final document = await preparation.open(fixture.entry.document.id);
        try {
          expect(document.id, fixture.entry.document.id);
          expect(document.pageCount, 3);
          await checkImage(await document.readPage(0));
          await checkImage(await document.readPage(2));
          expect(
            document.documentPages.map((page) => page.id),
            fixture.entry.documentPages.map((page) => page.id),
          );
          expect(fixture.identity(), identity);
          expect(_requests(fixture), requests);
        } finally {
          await document.close();
        }
      } finally {
        preparation.dispose();
      }
    },
  );

  test(
    'opened downloaded pages remain readable after remote session revocation',
    () async {
      await fixture.download();
      final identity = fixture.identity();
      final requests = _requests(fixture);
      final preparation = _preparation(fixture);
      try {
        final document = await preparation.open(fixture.entry.document.id);
        try {
          await checkImage(await document.readPage(0));
          _logout(fixture);
          await checkImage(await document.readPage(2));
          expect(_requests(fixture), requests);
          expect(fixture.identity(), identity);
        } finally {
          await document.close();
        }
      } finally {
        preparation.dispose();
      }
    },
  );

  testWidgets(
    'reader launcher uses prepared local download with saved page and annotations while logged out',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await fixture.download();
        _logout(fixture);
        fixture.db.dispose();
        fixture.registry = SourceRegistry([const LocalStorageSource()]);
        fixture.openDb();
        await fixture.coordinator.recover();
      });
      final requests = _requests(fixture);
      final pages = fixture.catalog.pagesForDocument(fixture.entry.document.id);
      final notes = SqliteAnnotationStore(fixture.db);
      final originalNote = notes.forDocument(fixture.entry.document.id).single;
      fixture.catalog.setWantToRead(fixture.entry.series.id, true);
      Future<ComicDocument>? opening;
      final preparation = _preparation(
        fixture,
        onOpening: (future) => opening = future,
      );
      final launcher = ReaderLauncher(
        catalog: fixture.catalog,
        annotationStore: notes,
        openDocument: preparation.open,
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () =>
                      launcher.open(context, fixture.entry.document.id),
                  child: const Text('打开已下载'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开已下载'));
        await tester.pump();
        expect(opening, isNotNull);
        await driveWork(tester, opening!);
        await driveWork(
          tester,
          opening!.then<void>((document) async {
            await checkImage(await document.readPage(0));
            await checkImage(await document.readPage(2));
          }),
        );
        await pumpReal(tester);
        final reader = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(reader.document.id, fixture.entry.document.id);
        expect(reader.initialPage, 1);
        expect(find.text('2 / 3'), findsOneWidget);
        expect(reader.annotations.single.id, originalNote.id);
        expect(reader.annotations.single.pageId, originalNote.pageId);
        expect(reader.annotations.single.body, 'Retain');
        await tester.tap(find.byTooltip('下一页'));
        await pumpReal(tester);
        expect(find.text('3 / 3'), findsOneWidget);
        expect(fixture.catalog.entries.single.progress!.pageId, pages[2].id);
        expect(fixture.catalog.entries.single.progress!.completed, isTrue);
        expect(fixture.catalog.wantToReadSeriesIds, {fixture.entry.series.id});
        expect(_requests(fixture), requests);
        expect(
          notes.forDocument(fixture.entry.document.id).single.toJson(),
          originalNote.toJson(),
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        await driveWork(tester, opening!.then((document) => document.close()));
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      } finally {
        preparation.dispose();
      }
      fixture.db.dispose();
      fixture.openDb();
      expect(fixture.catalog.entries.single.progress!.pageId, pages[2].id);
      expect(fixture.catalog.entries.single.progress!.completed, isTrue);
      expect(fixture.catalog.wantToReadSeriesIds, {fixture.entry.series.id});
      expect(
        SqliteAnnotationStore(
          fixture.db,
        ).forDocument(fixture.entry.document.id).single.toJson(),
        originalNote.toJson(),
      );
    },
  );

  test(
    'corrupt local download retains its integrity error while logged out',
    () async {
      final downloaded = await fixture.download();
      final requests = _requests(fixture);
      final identity = fixture.identity();
      _logout(fixture);
      await File(
        await fixture.files.path(downloaded.target),
      ).writeAsString('broken archive');
      final preparation = _preparation(fixture);
      try {
        await expectLater(
          preparation.open(fixture.entry.document.id),
          throwsA(isA<ComicDocumentException>()),
        );
        expect(_requests(fixture), requests);
        expect(fixture.identity(), identity);
        expect(
          fixture.store.summary(fixture.entry.document.id)!.phase,
          OfflinePhase.completed,
        );
        // Failed opens release their local-use lease, so the user can remove the
        // corrupt download rather than being told that a reader still owns it.
        await fixture.coordinator.remove(fixture.entry.document.id);
      } finally {
        preparation.dispose();
      }
    },
  );

  for (final missingDownload in [false, true]) {
    test(
      'logged out source without a readable download requests authorization (missing=$missingDownload)',
      () async {
        String? downloadedPath;
        if (missingDownload) {
          final downloaded = await fixture.download();
          downloadedPath = await fixture.files.path(downloaded.target);
        }
        final requests = _requests(fixture);
        final identity = fixture.identity();
        _logout(fixture);
        fixture.db.dispose();
        fixture.registry = SourceRegistry([const LocalStorageSource()]);
        fixture.openDb();
        await fixture.coordinator.recover();
        if (downloadedPath != null) {
          expect(
            fixture.store.summary(fixture.entry.document.id)!.phase,
            OfflinePhase.completed,
          );
          // The file disappears after startup recovery. Opening must mark the
          // local replica missing, then report the logged-out remote fallback.
          await File(downloadedPath).delete();
        }
        final preparation = _preparation(fixture);
        try {
          await expectLater(
            preparation.open(fixture.entry.document.id),
            throwsA(
              isA<SourceException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    SourceErrorKind.unauthorized,
                  )
                  .having(
                    (error) => sourceMessage(error),
                    'visible guidance',
                    contains('重新授权'),
                  ),
            ),
          );
          if (missingDownload) {
            expect(
              fixture.store.summary(fixture.entry.document.id)!.phase,
              OfflinePhase.missing,
            );
          }
          expect(_requests(fixture), requests);
          expect(fixture.identity(), identity);
        } finally {
          preparation.dispose();
        }
      },
    );
  }
}

void _logout(OfflineFixture fixture) {
  fixture.session.revoke();
  fixture.registry.unregister(fixture.remote.id);
}

List<int> _requests(OfflineFixture fixture) => [
  fixture.remote.opens,
  fixture.remote.stats,
  fixture.remote.reads,
  fixture.remote.transferred,
];

RemotePreparationController _preparation(
  OfflineFixture fixture, {
  void Function(Future<ComicDocument>)? onOpening,
}) {
  const factory = LocalDocumentFactory();
  final opener = OpenDocumentUseCase(
    factory: factory,
    documents: fixture.documents,
    replicas: fixture.documents,
    pageMaps: fixture.catalog,
    sources: fixture.registry,
    usage: fixture.usage,
    offline: fixture.store,
  );
  return RemotePreparationController(
    catalog: fixture.catalog,
    registry: fixture.registry,
    importer: AddRemotePublication(
      catalog: fixture.catalog,
      inspector: factory,
      validateFirstPage: checkImage,
    ),
    openRaw: (id) {
      final future = opener.execute(id);
      onOpening?.call(future);
      return future;
    },
  );
}
