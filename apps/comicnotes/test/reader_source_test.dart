import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_resource_link.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_previews.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  for (final stage in ['opening document', 'rendering first page']) {
    testWidgets('cancel quietly while $stage and release the document', (
      tester,
    ) async {
      _viewport(tester);
      final fixture = _Fixture();
      final opening = Completer<ComicDocument>();
      final reading = Completer<void>();
      final document = _Document(beforeRead: () => reading.future);
      final cancel = CancellationController();
      await _launcher(
        tester,
        fixture,
        page: null,
        lookupOnly: false,
        openingCancellation: cancel,
        openDocument: () => opening.future,
      );
      await tester.tap(find.text('查阅'));
      await tester.pump();
      if (stage == 'rendering first page') {
        opening.complete(document);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(document.readPages, isNotEmpty);
      }
      await tester.tap(find.byKey(const ValueKey('reader-cancel-opening')));
      await tester.pumpAndSettle();
      expect(cancel.token.isCancelled, isTrue);
      expect(find.byType(ReaderOpeningIndicator), findsNothing);
      expect(find.byType(ComicReaderScreen), findsNothing);
      if (!opening.isCompleted) opening.complete(document);
      reading.complete();
      await tester.pumpAndSettle();
      expect(document.closed, isTrue);
      expect(
        fixture.catalog.browseDocument(document.id)?.progress?.updatedAt,
        fixture.progress.updatedAt,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final outcome in ['ready', 'page error', 'close', 'open error']) {
    testWidgets('opening feedback follows the first screen: $outcome', (
      tester,
    ) async {
      _viewport(tester);
      final fixture = _Fixture();
      final opening = Completer<ComicDocument>();
      final reading = Completer<void>();
      final document = _Document(beforeRead: () => reading.future);
      final states = <bool>[];
      final indicator = find.byType(ReaderOpeningIndicator);
      await _launcher(
        tester,
        fixture,
        page: null,
        lookupOnly: false,
        openDocument: () => opening.future,
        onLoading: states.add,
      );
      await tester.tap(find.text('查阅'));
      await tester.pump();
      expect(indicator, findsOneWidget);
      expect(states, [true]);
      expect(find.byType(ComicReaderScreen), findsNothing);

      if (outcome == 'open error') {
        opening.completeError(const FormatException('unreadable document'));
        await tester.pumpAndSettle();
        expect(indicator, findsNothing);
        expect(find.byType(ComicReaderScreen), findsNothing);
        expect(states, [true, false]);
        return;
      }
      opening.complete(document);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(indicator, findsOneWidget);
      expect(states, [true, false]);
      expect(find.byType(ComicReaderScreen), findsOneWidget);

      switch (outcome) {
        case 'ready':
          reading.complete();
          await _pumpExternalWork(tester, () => indicator.evaluate().isEmpty);
          expect(find.byType(Image), findsWidgets);
        case 'page error':
          reading.completeError(const FormatException('unreadable page'));
          await tester.pumpAndSettle();
          expect(find.text('无法读取此页，图片或漫画文件可能已损坏。'), findsWidgets);
        case 'close':
          await tester.pageBack();
          reading.complete();
          await tester.pumpAndSettle();
          expect(find.byType(ComicReaderScreen), findsNothing);
      }
      expect(indicator, findsNothing);
      expect(states, [true, false]);
    });
  }

  for (final kind in [null, ...DocumentReplicaKind.values]) {
    testWidgets(
      'first frame does not wait for stable attachment checks ($kind)',
      (tester) async {
        _viewport(tester);
        final fixture = _Fixture(listedReplicaKind: DocumentReplicaKind.remote);
        final document = fixture.document;
        final openedDocument = kind == null
            ? document
            : LeasedDocument(
                LeasedDocument(document, () {}, replicaKind: kind),
                () {},
              );
        final note = fixture.note;
        final store = MemoryAnnotationStore([note]);
        final attachments = _GatedNoteAttachments();
        fixture.catalog.updateProgress(
          DocumentProgress(
            documentId: document.id,
            pageId: document.pageAt(2).id,
            pageIndex:
                0, // The stable ID wins over an outdated numerical index.
            updatedAt: DateTime.utc(2025),
          ),
        );

        await _launcher(
          tester,
          fixture,
          page: null,
          lookupOnly: false,
          store: store,
          attachments: attachments,
          openedDocument: openedDocument,
        );
        await tester.tap(find.text('查阅'));
        try {
          await _pumpExternalWork(
            tester,
            () => find.byType(ComicReaderScreen).evaluate().isNotEmpty,
          );
          expect(attachments.finish.isCompleted, isFalse);
          await _pumpExternalWork(tester, () => attachments.started);
          expect(attachments.started, isTrue);
          expect(find.byType(ComicReaderScreen), findsOneWidget);
          expect(document.readPages.where((page) => page == 2), hasLength(1));
        } finally {
          attachments.finish.complete();
        }

        await tester.pumpAndSettle();
        final reader = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(reader.document.id, document.id);
        expect(reader.document.fingerprint, document.fingerprint);
        expect(reader.initialPage, 2);
        expect(reader.lookupOnly, isFalse);
        expect(reader.annotations, [same(note)]);
        expect(document.readPages.where((page) => page == 2), hasLength(1));
        expect(
          fixture.catalog.entries.single.progress?.pageId,
          document.pageAt(2).id,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(document.closed, isTrue);
      },
    );
  }

  testWidgets('legacy attachment anchors still wait for verification', (
    tester,
  ) async {
    _viewport(tester);
    final fixture = _Fixture();
    final legacy = _legacyNote(fixture);
    final attachments = _GatedNoteAttachments();
    await _launcher(
      tester,
      fixture,
      page: null,
      lookupOnly: false,
      store: MemoryAnnotationStore([legacy]),
      attachments: attachments,
    );
    await tester.tap(find.text('查阅'));
    await tester.pump();
    expect(attachments.started, true);
    expect(find.byType(ComicReaderScreen), findsNothing);
    attachments.finish.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsOneWidget);
    expect(
      tester
          .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
          .annotations
          .single
          .pageId,
      legacy.pageId,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  testWidgets('conflicting legacy crop never gets a guessed stable page', (
    tester,
  ) async {
    _viewport(tester);
    final temporary = Directory.systemTemp.createTempSync(
      'reader-conflicting-crop-',
    );
    addTearDown(() => temporary.deleteSync(recursive: true));
    final fixture = _Fixture();
    final legacy = _legacyNote(fixture);
    final store = MemoryAnnotationStore([legacy]);
    final attachments = NoteAttachments('${temporary.path}/attachments');
    await tester.runAsync(() async {
      await _saveLegacyImage(attachments, fixture, legacy);
      final folder = (await Directory(
        attachments.directory,
      ).list().toList()).whereType<Directory>().single;
      final file = File('${folder.path}/source.json');
      final metadata =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      (metadata['source'] as Map<String, dynamic>)['fingerprint'] =
          'a-different-comic';
      await file.writeAsString(jsonEncode(metadata));
    });
    await _launcher(
      tester,
      fixture,
      page: null,
      lookupOnly: false,
      store: store,
      attachments: attachments,
    );
    await tester.tap(find.text('查阅'));
    await _pumpExternalWork(
      tester,
      () => find.byType(ComicReaderScreen).evaluate().isNotEmpty,
    );
    final reader = tester.widget<ComicReaderScreen>(
      find.byType(ComicReaderScreen),
    );
    expect(reader.annotations.single.pageId, legacy.pageId);
    expect(store.forDocument(legacy.documentId).single.pageId, legacy.pageId);
    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'cold series link opens the renamed full work over a storage shelf',
    (tester) async {
      _viewport(tester);
      final fixture = _Fixture();
      final original = fixture.catalog.entries.single;
      final series = original.series;
      final link = SeriesResourceLink(series.id).uri.toString();
      fixture.catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('other-volume'),
            seriesId: series.id,
            title: 'Other volume',
            number: 2,
          ),
          document: Document(
            id: const DocumentId('other-document'),
            format: DocumentFormat.cbz,
            pageCount: 3,
          ),
        ),
      );
      fixture.catalog.saveSeries(Series(id: series.id, title: 'Renamed work'));
      final pending = Completer<String>();
      _sourceInbox(tester, pending: pending.future);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: fixture.catalog,
          openDocument: (_) async {
            fixture.opens++;
            return fixture.document;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '本地导入');
      await tester.pumpAndSettle();
      pending.complete(link);
      await tester.pumpAndSettle();
      expect(seriesDetailTitle('Renamed work'), findsOneWidget);
      expect(find.byKey(ValueKey(original.document.id)), findsOneWidget);
      expect(
        find.byKey(const ValueKey(DocumentId('other-document'))),
        findsOneWidget,
      );
      _sendSourceLink(tester, link);
      await tester.pumpAndSettle();
      expect(fixture.opens, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('作品详情'), findsNothing);
      expect(find.text('本地导入'), findsWidgets);
    },
  );

  testWidgets(
    'document link opens page one without writing progress and preserves reader drafts',
    (tester) async {
      _viewport(tester);
      final fixture = _Fixture();
      final entry = fixture.catalog.entries.single;
      final documentId = entry.document.id;
      final progress = DocumentProgress(
        documentId: documentId,
        pageIndex: 2,
        pageId: const PageId('stable-2'),
        updatedAt: DateTime.utc(2025),
        completed: true,
      );
      fixture.catalog.updateProgress(progress);
      final note = fixture.note;
      final openedIds = <DocumentId>[];
      _sourceInbox(tester);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: fixture.catalog,
          annotationStore: MemoryAnnotationStore([note]),
          openDocument: (id) async {
            openedIds.add(id);
            fixture.opens++;
            return _Document();
          },
        ),
      );
      await tester.pumpAndSettle();
      final documentLink = DocumentResourceLink(documentId).uri.toString();
      final seriesLink = SeriesResourceLink(entry.series.id).uri.toString();
      _sendSourceLink(
        tester,
        'manjian://document?v=1&document=bad&open=resume',
      );
      await tester.pumpAndSettle();
      expect(find.text('无法识别这个漫笺链接。请重新复制链接。'), findsOneWidget);
      expect(fixture.opens, 0);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      _sendSourceLink(tester, documentLink);
      await tester.pumpAndSettle();
      final reader = find.byType(ComicReaderScreen);
      expect(tester.widget<ComicReaderScreen>(reader).initialPage, 0);
      expect(tester.widget<ComicReaderScreen>(reader).lookupOnly, isTrue);
      _sendSourceLink(tester, documentLink);
      await tester.pumpAndSettle();
      expect(fixture.opens, 1);
      await _pumpExternalWork(
        tester,
        () => find.byType(ReaderOpeningIndicator).evaluate().isEmpty,
      );
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      _sendSourceLink(tester, documentLink);
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);
      expect(fixture.opens, 2);
      await _pumpExternalWork(
        tester,
        () => find.byType(ReaderOpeningIndicator).evaluate().isEmpty,
      );
      await tester.tap(find.byTooltip('添加笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('整页笔记'));
      await tester.pumpAndSettle();
      final body = find.byKey(const ValueKey('note-body'));
      await tester.enterText(body, '尚未保存的笔记');
      _sendSourceLink(tester, seriesLink);
      await tester.pumpAndSettle();
      await tester.tap(find.text('留在当前页'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(body).controller!.text, '尚未保存的笔记');
      expect(
        identical(fixture.catalog.entries.single.progress, progress),
        isTrue,
      );
      _sendSourceLink(tester, seriesLink);
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃并继续'));
      await tester.pumpAndSettle();
      expect(find.text('作品详情'), findsOneWidget);
      expect(fixture.opens, 2);
      _sendSourceLink(
        tester,
        NoteSourceLink.fromAnnotation(note).uri.toString(),
      );
      await tester.pumpAndSettle();
      final source = tester.widget<ComicReaderScreen>(reader);
      expect(source.initialPage, 1);
      expect(source.sourceAnnotation?.id, note.id);
      expect(source.lookupOnly, isTrue);
      expect(
        identical(fixture.catalog.entries.single.progress, progress),
        isTrue,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(reader, findsNothing);
      _sendSourceLink(tester, documentLink);
      await tester.pumpAndSettle();
      expect(fixture.opens, 4);
      expect(
        identical(fixture.catalog.entries.single.progress, progress),
        isTrue,
      );
      await tester.tap(find.text('继续阅读'));
      await tester.pumpAndSettle();
      await _pumpExternalWork(
        tester,
        () => fixture.catalog.entries.single.progress?.pageIndex == 0,
      );
      final resumedProgress = fixture.catalog.entries.single.progress;
      expect(resumedProgress?.pageIndex, 0);
      expect(find.textContaining('查阅模式'), findsNothing);
      _sendSourceLink(tester, documentLink);
      await tester.pumpAndSettle();
      expect(find.textContaining('查阅模式'), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(
        identical(fixture.catalog.entries.single.progress, resumedProgress),
        isTrue,
      );
      expect(openedIds, List.filled(5, documentId));

      await _pumpExternalWork(
        tester,
        () => find.byType(ReaderOpeningIndicator).evaluate().isEmpty,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      _sendSourceLink(tester, seriesLink);
      await tester.pumpAndSettle();
      expect(find.text('作品详情'), findsOneWidget);
    },
  );

  testWidgets(
    'newer live link supersedes both a slow open and the startup inbox',
    (tester) async {
      _viewport(tester);
      final fixture = _Fixture();
      final entry = fixture.catalog.entries.single;
      final pending = Completer<String>();
      final opening = Completer<ComicDocument>();
      _sourceInbox(tester, pending: pending.future);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: fixture.catalog,
          openDocument: (_) {
            fixture.opens++;
            return opening.future;
          },
        ),
      );
      await tester.pump();
      final document = DocumentResourceLink(entry.document.id).uri.toString();
      _sendSourceLink(tester, document);
      await tester.pump();
      expect(fixture.opens, 1);
      _sendSourceLink(
        tester,
        SeriesResourceLink(entry.series.id).uri.toString(),
      );
      await tester.pumpAndSettle();
      expect(find.text('作品详情'), findsOneWidget);
      pending.complete(document);
      opening.complete(fixture.document);
      await tester.pumpAndSettle();
      expect(fixture.document.closed, isTrue);
      expect(fixture.opens, 1);
      expect(find.byType(ComicReaderScreen), findsNothing);
      expect(find.text('作品详情'), findsOneWidget);
    },
  );

  testWidgets(
    'external link saves edits in the narrow note detail before leaving',
    (tester) async {
      _viewport(tester);
      tester.view.physicalSize = const Size(920, 900);
      final fixture = _Fixture();
      final note = Annotation.fromJson({
        ...fixture.note.toJson(),
        'kind': 'pageNote',
        'region': null,
      });
      final store = MemoryAnnotationStore([note]);
      _sourceInbox(tester);
      await tester.pumpWidget(
        ComicNotesApp(catalog: fixture.catalog, annotationStore: store),
      );
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '笔记');
      await tester.pumpAndSettle();
      await tester.tap(find.text(note.body));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      final body = find.byKey(const ValueKey('note-body'));
      await tester.enterText(body, '先保存，再打开作品');
      _sendSourceLink(
        tester,
        SeriesResourceLink(
          fixture.catalog.entries.single.series.id,
        ).uri.toString(),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存并继续'));
      await tester.pumpAndSettle();
      expect(store.query(AnnotationQuery()).single.body, '先保存，再打开作品');
      expect(find.text('作品详情'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets('reader upgrades a legacy page without changing its saved PNG', (
    tester,
  ) async {
    _viewport(tester);
    final root = Directory.systemTemp.createTempSync('reader-legacy-page-');
    addTearDown(() => root.deleteSync(recursive: true));
    final fixture = _Fixture();
    final legacy = _legacyNote(fixture);
    final attachments = NoteAttachments('${root.path}/attachments');
    final image = (await tester.runAsync(
      () => _saveLegacyImage(attachments, fixture, legacy),
    ))!;
    final path = '${root.path}/notes.sqlite';
    var database = sqlite3.open(path);
    try {
      final store = SqliteAnnotationStore(database)..save(legacy);
      await _launcher(
        tester,
        fixture,
        page: null,
        store: store,
        attachments: attachments,
        lookupOnly: false,
      );
      await tester.tap(find.text('查阅'));
      await _pumpExternalWork(
        tester,
        () =>
            store.forDocument(legacy.documentId).single.pageId != legacy.pageId,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ComicReaderScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      database.dispose();
      database = sqlite3.open(path);
      final reopened = SqliteAnnotationStore(
        database,
      ).forDocument(legacy.documentId).single;
      expect(reopened.toJson(), {...legacy.toJson(), 'pageId': 'stable-1'});
      await tester.runAsync(() async {
        final images = NoteAttachments(attachments.directory);
        final digest = sha256.convert(image.bytes);
        final stored = (await images.read(reopened))!;
        expect(stored.provenance!['pageId'], 'stable-1');
        expect(sha256.convert(stored.bytes), digest);
        final previews = NoteThumbnails(
          (_) async => throw StateError('No original file'),
          attachments: images,
        );
        try {
          final item = NoteGalleryItem(
            fixture.catalog.entries.single,
            reopened,
            sourceAvailable: false,
          );
          expect(await previews.load(item), image.bytes);
          // Copy uses the complete durable crop rather than the thumbnail.
          expect(await previews.loadFull(item), image.bytes);
        } finally {
          previews.dispose();
        }
        final export =
            await AnnotationExportService(
              resolveImage: (note) async => (await images.read(note))!,
            ).export(
              destination: root.path,
              title: 'Migrated note',
              annotations: [reopened],
            );
        final exported = File('${export.directory}/assets/source-note.png');
        expect(sha256.convert(await exported.readAsBytes()), digest);
      });
    } finally {
      database.dispose();
    }
  });

  test(
    'legacy attachment stays readable after a failed write and can retry',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'reader-migration-retry-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final fixture = _Fixture();
      final legacy = _legacyNote(fixture);
      final attachments = NoteAttachments(root.path);
      final image = await _saveLegacyImage(attachments, fixture, legacy);
      final store = _FailingLegacyStore(legacy);
      await expectLater(
        attachments.migrateLegacyPage(legacy, fixture.document, store: store),
        throwsStateError,
      );
      final reopened = NoteAttachments(root.path);
      expect(store.forDocument(legacy.documentId).single.pageId, legacy.pageId);
      final stillReadable = (await reopened.read(legacy))!;
      expect(stillReadable.bytes, image.bytes);
      expect(stillReadable.provenance!['pageId'], legacy.pageId.value);
      final changedRegion = Annotation.fromJson({
        ...legacy.toJson(),
        'region': NormalizedRect(0, 0, .5, .5).toJson(),
      });
      expect(
        (await reopened.inspect(changedRegion)).state,
        NoteAttachmentState.anchorMismatch,
      );
      store.fail = false;
      await reopened.migrateLegacyPage(
        legacy,
        _DifferentVersionDocument(),
        store: store,
      );
      expect(store.forDocument(legacy.documentId).single.pageId, legacy.pageId);
      final migrated = (await reopened.migrateLegacyPage(
        legacy,
        fixture.document,
        store: store,
      ))!;
      expect(migrated.pageId, const PageId('stable-1'));
      expect((await reopened.read(migrated))!.bytes, image.bytes);
    },
  );

  for (final alreadyMigrated in [false, true]) {
    testWidgets(
      'verified source lookup keeps the legacy image (already migrated: $alreadyMigrated)',
      (tester) async {
        _viewport(tester);
        final root = Directory.systemTemp.createTempSync(
          'reader-old-migration-',
        );
        addTearDown(() => root.deleteSync(recursive: true));
        final fixture = _Fixture();
        final legacy = _legacyNote(fixture);
        final stable = Annotation.fromJson({
          ...legacy.toJson(),
          'pageId': 'stable-1',
        });
        final attachments = NoteAttachments(root.path);
        final image = (await tester.runAsync(
          () => _saveLegacyImage(attachments, fixture, legacy),
        ))!;
        final target = alreadyMigrated ? stable : legacy;
        await _launcher(
          tester,
          fixture,
          page: target.pageId,
          note: target,
          store: MemoryAnnotationStore([target]),
          attachments: attachments,
        );
        await tester.tap(find.text('查阅'));
        await _pumpExternalWork(
          tester,
          () => find.byType(ComicReaderScreen).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);
        await _expectPaintedSourceRegion(tester);
        final read = (await tester.runAsync(() => attachments.read(stable)))!;
        expect(read.provenance!['pageId'], stable.pageId.value);
        expect(read.bytes, image.bytes);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'whole-page draft saves durable image and immutable source snapshot after paging',
    (tester) async {
      _viewport(tester);
      final root = Directory.systemTemp.createTempSync('reader-whole-page-');
      addTearDown(() => root.deleteSync(recursive: true));
      final fixture = _Fixture();
      final store = _RecordingStore();
      final attachments = NoteAttachments(root.path);
      await _launcher(
        tester,
        fixture,
        page: const PageId('stable-1'),
        store: store,
        attachments: attachments,
      );
      await tester.tap(find.text('查阅'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('整页笔记'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('note-title')),
        '一整页的回声',
      );
      await tester.enterText(
        find.byKey(const ValueKey('note-body')),
        '分镜之间的呼应',
      );
      expect(store.count(AnnotationQuery()), 0);
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await _pumpExternalWork(tester, () => store.saved.isCompleted);
      final saved = await store.saved.future;
      await tester.pumpAndSettle();
      expect(saved.kind, AnnotationKind.pageNote);
      expect(saved.region, isNull);
      expect(saved.pageId, const PageId('stable-1'));
      expect(saved.pageIndex, 1);
      expect(saved.title, '一整页的回声');
      expect(saved.body, '分镜之间的呼应');
      expect(saved.source!.seriesTitle, 'Source Series');
      expect(saved.source!.publicationTitle, 'Volume');
      expect(saved.source!.fingerprint, 'source-fingerprint');
      expect(saved.source!.format, 'cbz');
      final image = await tester.runAsync(() => attachments.read(saved));
      expect(image, isNotNull);
      expect(image!.provenance!['pageIndex'], 1);
      expect(image.provenance!['fingerprint'], saved.source!.fingerprint);
      final pixels = img.decodePng(image.bytes)!;
      expect([pixels.width, pixels.height], [400, 600]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'source lookup uses stable page and preserves progress until continue',
    (tester) async {
      _viewport(tester);
      final fixture = _Fixture();
      final note = fixture.note;
      await _launcher(tester, fixture, page: note.pageId, note: note);
      await tester.tap(find.text('查阅'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.textContaining('暂不更新阅读进度'), findsOneWidget);
      expect(fixture.catalog.entries.single.progress, same(fixture.progress));
      expect(
        fixture.catalog.entries.single.progress!.pageId,
        isNull,
        reason:
            'Lookup must not migrate legacy normal progress to the source page',
      );
      await _expectPaintedSourceRegion(tester);

      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(fixture.catalog.entries.single.progress, same(fixture.progress));
      await tester.tap(find.text('继续阅读'));
      await tester.pumpAndSettle();
      expect(find.textContaining('暂不更新阅读进度'), findsNothing);
      expect(
        fixture.catalog.entries.single.progress!.pageId,
        const PageId('stable-2'),
      );
      expect(fixture.catalog.entries.single.progress!.pageIndex, 2);
      expect(
        fixture.catalog.entries.single.progress!.updatedAt.isAfter(
          fixture.progress.updatedAt,
        ),
        isTrue,
      );
      await tester.tap(find.byTooltip('上一页'));
      await tester.pumpAndSettle();
      expect(fixture.catalog.entries.single.progress!.pageId, note.pageId);
      expect(fixture.catalog.entries.single.progress!.pageIndex, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'spread source highlights a wide image when split preference is retained',
    (tester) async {
      _viewport(tester);
      final document = _Document(wide: true);
      final note = Annotation(
        id: 'spread-source',
        documentId: document.id,
        pageId: 'stable-1',
        pageIndex: 1,
        kind: AnnotationKind.region,
        body: 'source',
        region: NormalizedRect(.6, .2, .9, .8),
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 1,
            sourceAnnotation: note,
            annotations: [note],
            lookupOnly: true,
            preferences: const ReaderPreferences(
              doublePage: true,
              splitWide: true,
              direction: 'leftToRight',
            ),
          ),
        ),
      );
      final highlight = find.byKey(const ValueKey('source-region-highlight'));
      for (var frame = 0; frame < 10; frame++) {
        await tester.runAsync(() async {
          for (final element
              in tester.elementList(find.byType(Image)).toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await tester.pump(const Duration(milliseconds: 50));
        if (highlight.evaluate().isNotEmpty &&
            tester.getRect(highlight).width > 1 &&
            tester.getRect(highlight).height > 1) {
          break;
        }
      }
      expect(find.text('2-3 / 3'), findsOneWidget);
      expect(highlight, findsOneWidget);
      expect(tester.getRect(highlight).width, greaterThan(100));
      expect(tester.getRect(highlight).height, greaterThan(100));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('matching page identity cannot bypass a changed source version', (
    tester,
  ) async {
    _viewport(tester);
    final fixture = _Fixture();
    final note = Annotation.fromJson({
      ...fixture.note.toJson(),
      'source': const AnnotationSourceSnapshot(
        seriesTitle: 'Source Series',
        publicationTitle: 'Volume',
        fingerprint: 'captured-old-version',
        format: 'cbz',
      ).toJson(),
    });
    await _launcher(tester, fixture, page: note.pageId, note: note);
    await tester.tap(find.text('查阅'));
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(find.textContaining('版本不一致，未跳转'), findsOneWidget);
    expect(fixture.document.closed, isTrue);
    expect(fixture.document.readPages, isEmpty);
    expect(fixture.catalog.entries.single.progress, same(fixture.progress));
  });

  for (final conflictingSnapshot in [false, true]) {
    testWidgets(
      'attachment original version cannot be bypassed by snapshot ($conflictingSnapshot)',
      (tester) async {
        _viewport(tester);
        final root = Directory.systemTemp.createTempSync('reader-old-version-');
        addTearDown(() => root.deleteSync(recursive: true));
        final fixture = _Fixture();
        final note = conflictingSnapshot
            ? Annotation.fromJson({
                ...fixture.note.toJson(),
                'source': const AnnotationSourceSnapshot(
                  seriesTitle: 'Source Series',
                  publicationTitle: 'Volume',
                  fingerprint: 'source-fingerprint',
                  format: 'cbz',
                ).toJson(),
              })
            : fixture.note;
        final attachments = NoteAttachments(root.path);
        await tester.runAsync(
          () => attachments.save(
            note,
            ResolvedAnnotationImage(
              bytes: _Document._normal,
              quality: AnnotationImageQuality.original,
              provenance: {'fingerprint': 'captured-old-version'},
            ),
          ),
        );
        await _launcher(
          tester,
          fixture,
          page: note.pageId,
          note: note,
          attachments: attachments,
        );
        await tester.tap(find.text('查阅'));
        await _pumpExternalWork(
          tester,
          () => find
              .textContaining(
                conflictingSnapshot ? '原始版本记录不一致，未跳转' : '版本不一致，未跳转',
              )
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.byType(ComicReaderScreen), findsNothing);
        expect(fixture.document.closed, isTrue);
        expect(fixture.document.readPages, isEmpty);
        expect(fixture.catalog.entries.single.progress, same(fixture.progress));
        expect(await tester.runAsync(() => attachments.read(note)), isNotNull);
      },
    );
  }

  testWidgets('missing stable page does not fall back to stored index', (
    tester,
  ) async {
    _viewport(tester);
    final fixture = _Fixture();
    await _launcher(tester, fixture, page: const PageId('missing'));
    await tester.tap(find.text('查阅'));
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(find.textContaining('稳定页面已不可用'), findsOneWidget);
    expect(fixture.document.closed, isTrue);
    expect(fixture.catalog.entries.single.progress, same(fixture.progress));
  });

  for (final (name, useAlias, verifiedVersion) in const [
    (
      'a verified sync alias opens the local page and preserves the note anchor',
      true,
      true,
    ),
    (
      'a synced note on the same document opens the verified local page despite a different page ID',
      false,
      true,
    ),
    (
      'a synced note with a different page ID needs a verified version before jumping',
      false,
      false,
    ),
  ]) {
    testWidgets(name, (tester) async {
      _viewport(tester);
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      final fixture = _Fixture();
      final reader = _VerifiedAliasDocument();
      final original = fixture.catalog.entries.single;
      LibraryEntry entry(DocumentId id) => LibraryEntry(
        series: original.series,
        publication: original.publication,
        document: Document(
          id: id,
          format: DocumentFormat.cbz,
          pageCount: reader.pageCount,
          fingerprint: reader.fingerprint,
        ),
      );
      catalog.add(entry(reader.id));
      catalog.updateProgress(fixture.progress);
      final peerId = useAlias
          ? const DocumentId('remote-device-document')
          : reader.id;
      if (useAlias) {
        catalog.mergeLibraryEntries([entry(peerId)]);
        expect(catalog.lookupDocumentAlias(peerId), reader.id);
      }
      final note = Annotation.fromJson({
        ...fixture.note.toJson(),
        'documentId': peerId.value,
        'pageId': 'different-device-page',
        'pageIndex': 1,
        'source': AnnotationSourceSnapshot(
          seriesTitle: original.series.title,
          publicationTitle: original.publication.title,
          fingerprint: verifiedVersion ? reader.fingerprint : null,
          format: 'cbz',
        ).toJson(),
      });
      final store = SqliteAnnotationStore(db)..save(note);
      final openedIds = <DocumentId>[];
      _sourceInbox(tester);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          annotationStore: store,
          openDocument: (id) async {
            openedIds.add(id);
            return reader;
          },
        ),
      );
      await tester.pumpAndSettle();
      _sendSourceLink(
        tester,
        NoteSourceLink.fromAnnotation(note).uri.toString(),
      );
      await tester.pumpAndSettle();

      expect(openedIds, [reader.id]);
      final open = find.byType(ComicReaderScreen);
      if (verifiedVersion) {
        final screen = tester.widget<ComicReaderScreen>(open);
        expect(screen.initialPage, 1);
        expect(screen.sourceAnnotation?.documentId, reader.id);
        expect(screen.sourceAnnotation?.pageId, const PageId('stable-1'));
        expect(
          screen.sourceAnnotation?.region?.toJson(),
          note.region!.toJson(),
        );
        expect(screen.lookupOnly, isTrue);
        await _expectPaintedSourceRegion(tester);

        await tester.pump(const Duration(seconds: 5));
        final highlight = find.byKey(const ValueKey('source-region-highlight'));
        expect(highlight, findsNothing);
        await tester.tap(find.byTooltip('导航'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('笔记 1'));
        await tester.pumpAndSettle();
        expect(find.text('本页笔记 1'), findsOneWidget);
        expect(find.text(note.body), findsOneWidget);
        await tester.tap(find.text(note.body));
        await tester.pumpAndSettle();
        await _expectPaintedSourceRegion(tester);
      } else {
        expect(open, findsNothing);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(reader.closed, isTrue);
        expect(reader.readPages, isEmpty);
      }
      expect(store.noteForSync(note.id)?.toJson(), note.toJson());
      expect(
        catalog.summaryForDocument(reader.id)?.progress?.pageIndex,
        fixture.progress.pageIndex,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('annotation from another document is rejected before opening', (
    tester,
  ) async {
    _viewport(tester);
    final fixture = _Fixture();
    final invalid = Annotation.fromJson({
      ...fixture.note.toJson(),
      'documentId': 'other-document',
    });
    await _launcher(tester, fixture, page: invalid.pageId, note: invalid);
    await tester.tap(find.text('查阅'));
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(fixture.opens, 0);
    expect(find.textContaining('文档或页面标识不匹配'), findsOneWidget);
    expect(fixture.catalog.entries.single.progress, same(fixture.progress));
  });

  testWidgets(
    'continuous lookup scrolls to a deep region of a tall source page',
    (tester) async {
      _viewport(tester);
      final document = _Document(count: 10, tall: true);
      final note = Annotation(
        id: 'deep',
        documentId: document.id,
        pageId: 'stable-7',
        pageIndex: 0,
        kind: AnnotationKind.region,
        body: 'source',
        region: NormalizedRect(.1, .72, .6, .76),
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final reported = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 7,
            sourceAnnotation: note,
            lookupOnly: true,
            annotations: [note],
            onPageChanged: reported.add,
            preferences: const ReaderPreferences(
              layout: 'continuous',
              fit: 'width',
            ),
          ),
        ),
      );
      for (var frame = 0; frame < 30; frame++) {
        await tester.runAsync(() async {
          for (final element
              in tester.elementList(find.byType(Image)).toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await tester.pump(const Duration(milliseconds: 100));
        final match = find.byKey(const ValueKey('source-region-highlight'));
        if (match.evaluate().isNotEmpty &&
            tester.getRect(match).top > 50 &&
            tester.getRect(match).top < 700 &&
            tester.getRect(match).width > 1 &&
            tester.getRect(match).height > 1) {
          break;
        }
      }
      await tester.pumpAndSettle();
      final highlight = find.byKey(const ValueKey('source-region-highlight'));
      expect(highlight, findsOneWidget);
      final rect = tester.getRect(highlight);
      expect(rect.width, greaterThan(200));
      expect(rect.height, greaterThan(100));
      expect(rect.top, greaterThan(50));
      expect(rect.bottom, lessThan(850));
      expect(find.text('8 / 10'), findsOneWidget);
      expect(reported, isEmpty);
      expect(document.readPages, contains(7));
      expect(
        document.readPages,
        isNot(contains(0)),
        reason:
            'Source lookup starts at its anchor without loading the start of the book',
      );
      await tester.pump(const Duration(seconds: 5));
      expect(
        find.byKey(const ValueKey('source-region-highlight')),
        findsNothing,
      );
      await tester.tap(find.byTooltip('上一页'));
      await tester.pumpAndSettle();
      expect(find.text('7 / 10'), findsOneWidget);
      expect(reported, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

const _sourceChannel = MethodChannel('comicnotes/source-links');

void _sourceInbox(WidgetTester tester, {Future<String>? pending}) {
  final messenger = tester.binding.defaultBinaryMessenger;
  const fileAccess = MethodChannel('comicnotes/file-access');
  messenger.setMockMethodCallHandler(fileAccess, (_) async => null);
  addTearDown(() => messenger.setMockMethodCallHandler(fileAccess, null));
  messenger.setMockMethodCallHandler(
    _sourceChannel,
    (call) async => call.method == 'ready' ? await pending : null,
  );
  addTearDown(() => messenger.setMockMethodCallHandler(_sourceChannel, null));
}

void _sendSourceLink(WidgetTester tester, String link) {
  unawaited(
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _sourceChannel.name,
      _sourceChannel.codec.encodeMethodCall(MethodCall('open', link)),
      (_) {},
    ),
  );
}

Future<void> _pumpExternalWork(
  WidgetTester tester,
  bool Function() completed,
) async {
  final elapsed = Stopwatch()..start();
  while (!completed() && elapsed.elapsed < const Duration(seconds: 5)) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump();
  expect(
    completed(),
    isTrue,
    reason: 'external note image work did not complete',
  );
}

Future<void> _expectPaintedSourceRegion(WidgetTester tester) async {
  final region = find.byKey(const ValueKey('source-region-highlight'));
  // Image decoding runs outside the widget test's fake clock.
  await _pumpExternalWork(
    tester,
    () => region.evaluate().length == 1 && !tester.getSize(region).isEmpty,
  );
  expect(region, findsOneWidget);
  expect(tester.getSize(region).isEmpty, isFalse);
}

Future<void> _launcher(
  WidgetTester tester,
  _Fixture fixture, {
  required PageId? page,
  Annotation? note,
  AnnotationStore? store,
  NoteAttachments? attachments,
  ComicDocument? openedDocument,
  Future<ComicDocument> Function()? openDocument,
  ValueChanged<bool>? onLoading,
  CancellationController? openingCancellation,
  bool lookupOnly = true,
}) async {
  final launcher = ReaderLauncher(
    catalog: fixture.catalog,
    annotationStore: store ?? MemoryAnnotationStore([fixture.note]),
    attachments: attachments,
    openDocument: (_) async {
      fixture.opens++;
      return openDocument?.call() ?? openedDocument ?? fixture.document;
    },
  );
  var opening = false;
  await tester.pumpWidget(
    MaterialApp(
      home: StatefulBuilder(
        builder: (context, refresh) => Scaffold(
          body: Stack(
            children: [
              TextButton(
                onPressed: () => launcher.open(
                  context,
                  fixture.document.id,
                  targetPageId: page,
                  targetAnnotation: note,
                  lookupOnly: lookupOnly,
                  openingCancellation: openingCancellation,
                  onLoading: (value) {
                    onLoading?.call(value);
                    if (context.mounted) refresh(() => opening = value);
                  },
                ),
                child: const Text('查阅'),
              ),
              if (opening)
                ReaderOpeningIndicator(
                  onCancel: openingCancellation == null
                      ? null
                      : () {
                          openingCancellation.cancel();
                          refresh(() => opening = false);
                        },
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Annotation _legacyNote(_Fixture fixture) => Annotation.fromJson({
  ...fixture.note.toJson(),
  'pageId': 'legacy-1',
  'pageIndex': 1,
});

Future<ResolvedAnnotationImage> _saveLegacyImage(
  NoteAttachments attachments,
  _Fixture fixture,
  Annotation note,
) async => attachments
    .restoreExact(
      note,
      ResolvedAnnotationImage(
        bytes: Uint8List.fromList(
          img.encodePng(img.Image(width: 20, height: 30)),
        ),
        quality: AnnotationImageQuality.original,
        alreadyCropped: true,
        provenance: {
          'fingerprint': fixture.document.fingerprint,
          'pageIndex': 1,
        },
      ),
    )
    .then((_) async => (await attachments.read(note))!);

class _GatedNoteAttachments extends NoteAttachments {
  _GatedNoteAttachments() : super('unused-by-gated-migration');

  final finish = Completer<void>();
  bool started = false;

  @override
  Future<Annotation?> migrateLegacyPage(
    Annotation note,
    ComicDocument document, {
    required AnnotationStore store,
  }) async {
    started = true;
    await finish.future;
    return note;
  }
}

class _FailingLegacyStore extends MemoryAnnotationStore {
  _FailingLegacyStore(Annotation note) : super([note]);
  var fail = true;

  @override
  void save(Annotation annotation) {
    if (fail) throw StateError('synthetic note-store write failure');
    super.save(annotation);
  }
}

class _DifferentVersionDocument extends _Document {
  @override
  String get fingerprint => 'different-version';
}

class _VerifiedAliasDocument extends _Document {
  @override
  String get fingerprint => 'a' * 64;
}

class _RecordingStore extends MemoryAnnotationStore {
  final saved = Completer<Annotation>();

  @override
  void save(Annotation annotation) {
    super.save(annotation);
    if (!saved.isCompleted) saved.complete(annotation);
  }
}

class _Fixture {
  _Fixture({DocumentReplicaKind? listedReplicaKind}) {
    final series = Series(id: const SeriesId('series'), title: 'Source Series');
    catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: series,
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: series.id,
          title: 'Volume',
        ),
        document: Document(
          id: document.id,
          format: DocumentFormat.cbz,
          pageCount: 3,
        ),
        progress: progress,
        replica: listedReplicaKind == null
            ? null
            : DocumentReplica(
                id: const DocumentReplicaId('listed-replica'),
                documentId: document.id,
                sourceId: const SourceId('listed-source'),
                location: '/listed.cbz',
                kind: listedReplicaKind,
              ),
      ),
    ]);
  }
  final document = _Document();
  final progress = DocumentProgress(
    documentId: const DocumentId('source-document'),
    pageIndex: 2,
    updatedAt: DateTime.utc(2025),
  );
  late final MemoryLibraryCatalog catalog;
  int opens = 0;
  Annotation get note => Annotation(
    id: 'source-note',
    documentId: document.id,
    pageId: 'stable-1',
    pageIndex: 0,
    kind: AnnotationKind.region,
    body: 'source',
    region: NormalizedRect(.1, .2, .7, .8),
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
}

class _Document extends ComicDocument {
  _Document({
    int count = 3,
    this.tall = false,
    this.wide = false,
    this.beforeRead,
  }) : pages = [
         for (var index = 0; index < count; index++)
           ComicPage(
             id: PageId('stable-$index'),
             index: index,
             size: 10,
             name: '$index.png',
             locator: SourcePageLocator(
               entryName: '$index.png',
               entryOccurrence: 0,
               archiveOrder: index,
               uncompressedSize: 10,
               crc32: 0,
             ),
           ),
       ];
  final bool tall;
  final bool wide;
  final Future<void> Function()? beforeRead;
  bool closed = false;
  final readPages = <int>[];
  static final _normal = Uint8List.fromList(
    img.encodePng(img.Image(width: 400, height: 600)),
  );
  static final _tall = Uint8List.fromList(
    img.encodePng(img.Image(width: 200, height: 1600)),
  );
  static final _wide = Uint8List.fromList(
    img.encodePng(img.Image(width: 800, height: 400)),
  );
  @override
  DocumentId get id => const DocumentId('source-document');
  @override
  String get fingerprint => 'source-fingerprint';
  @override
  final List<ComicPage> pages;
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    if (beforeRead case final wait?) await wait();
    return wide
        ? _wide
        : tall
        ? _tall
        : _normal;
  }

  @override
  void close() {
    closed = true;
  }
}
