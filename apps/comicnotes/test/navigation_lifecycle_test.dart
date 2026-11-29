import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'fixtures/library_navigation.dart';
import 'remote_fixture.dart';

class _CommittedImporter extends AddRemotePublication {
  _CommittedImporter(MemoryLibraryCatalog catalog)
    : super(catalog: catalog, validateFirstPage: checkImage);
  final reached = Completer<void>(), release = Completer<void>();
  @override
  Future<RemoteImportResult> execute({
    required SourceBinding binding,
    required SourceEntry entry,
    required String title,
    String? originalTitle,
    int? volumeNumber,
    String? edition,
    bool editionIsManual = false,
    SeriesId? seriesId,
    String? newSeriesTitle,
    Future<void> Function(Document document, Uint8List bytes)? onCoverPrepared,
    required CancellationToken cancellation,
    bool manualTitle = false,
  }) async {
    final result = await super.execute(
      binding: binding,
      entry: entry,
      title: title,
      originalTitle: originalTitle,
      volumeNumber: volumeNumber,
      edition: edition,
      editionIsManual: editionIsManual,
      seriesId: seriesId,
      newSeriesTitle: newSeriesTitle,
      onCoverPrepared: onCoverPrepared,
      cancellation: cancellation,
      manualTitle: manualTitle,
    );
    reached.complete();
    await release.future;
    return result;
  }
}

SourcesController controller(
  RemoteFixture remote,
  MemoryLibraryCatalog catalog, {
  AddRemotePublication? importer,
}) => SourcesController(
  registry: SourceRegistry([remote]),
  catalog: catalog,
  importer:
      importer ??
      AddRemotePublication(catalog: catalog, validateFirstPage: checkImage),
  describeSources: () => [
    BrowseSourceInfo(
      remote.id,
      'Synthetic',
      SourceLocator('opaque-root'),
      'configured',
    ),
  ],
);

Future<void> startAdd(WidgetTester tester) async {
  await tapLibraryDestination(tester, '网盘来源');
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(TextButton, 'Synthetic'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Folder'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(TextButton, '加入资料库'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.widgetWithText(TextFormField, '新系列标题'),
    'Remote Series',
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, '卷册标题'),
    'Remote Volume',
  );
  await tester.tap(find.text('加入书库'));
  // The blocked import intentionally keeps its progress indicator animating.
  await tester.pump(const Duration(milliseconds: 300));
  await tester.idle();
}

void main() {
  for (final committed in [false, true]) {
    testWidgets('R1 sidebar intent before dispose: committed=$committed', (
      tester,
    ) async {
      final remote = RemoteFixture(remoteArchive(count: 1));
      final catalog = MemoryLibraryCatalog();
      final reached = Completer<void>(), release = Completer<void>();
      final afterCommit = _CommittedImporter(catalog);
      if (!committed) {
        remote.beforeStat = () async {
          if (remote.stats == 2) {
            reached.complete();
            await release.future;
          }
        };
      }
      final sources = controller(
        remote,
        catalog,
        importer: committed ? afterCommit : null,
      );
      addTearDown(sources.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, sources: sources),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await startAdd(tester);
      expect((committed ? afterCommit.reached : reached).isCompleted, isTrue);
      expect(catalog.entries.length, committed ? 1 : 0);
      expect(remote.closes, 1);
      await tapLibrarySidebar(tester, '漫画');
      // No pump: the old Sources subtree is still mounted after sidebar intent.
      expect(find.byType(SourcesScreen), findsOneWidget);
      (committed ? afterCommit.release : release).complete();
      await tester.idle();
      expect(catalog.entries.length, committed ? 1 : 0);
      await tester.pumpAndSettle();
      expect(find.byType(SourcesScreen), findsNothing);
      expect(find.widgetWithText(ListTile, 'Remote Volume'), findsNothing);
      expect(remote.closes, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final newerOpen in [false, true]) {
    testWidgets(
      'N1 mounted library invalidates delayed open: newerOpen=$newerOpen',
      (tester) async {
        final remote = RemoteFixture(remoteArchive(count: 1));
        final catalog = MemoryLibraryCatalog();
        final registry = SourceRegistry([remote]);
        final importer = AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        );
        Future<RemoteImportResult> add(String name) => importer.execute(
          binding: SourceBinding(registry, remote),
          entry: SourceEntry(
            locator: SourceLocator(name),
            name: '$name.cbz',
            kind: SourceEntryKind.file,
          ),
          title: name,
          newSeriesTitle: 'Series $name',
          cancellation: CancellationController().token,
        );
        final a = (await add('A')).entry;
        final b = (await add('B')).entry;
        Future<ComicDocument> prepare(LibraryEntry e) async =>
            const DefaultDocumentFactory().inspect(
              id: e.document.id,
              format: DocumentFormat.cbz,
              source: await remote.openRandomAccess(e.replica!.locator),
            );
        final docA = await prepare(a), docB = await prepare(b);
        final pendingA = Completer<ComicDocument>(),
            pendingB = Completer<ComicDocument>();
        var requests = 0;
        final sources = controller(remote, catalog);
        addTearDown(sources.dispose);
        await tester.pumpWidget(
          ComicNotesApp(
            catalog: catalog,
            sources: sources,
            openDocument: (id) {
              requests++;
              return id == a.document.id ? pendingA.future : pendingB.future;
            },
          ),
        );
        await tapLibrarySidebar(tester, '漫画');
        await tester.pumpAndSettle();
        Future<void> clickVolume(String name) async {
          // The opening indicator can overlap the caption in a compact grid.
          await tester.tap(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ComicCover && widget.title == 'Series $name',
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, name));
          await tester.pumpAndSettle();
          final indicator = find.byType(ReaderOpeningIndicator);
          expect(indicator, findsOneWidget);
          expect(
            tester.widget<ReaderOpeningIndicator>(indicator).title,
            'Series $name',
          );
        }

        await clickVolume('A');
        expect(requests, 1);
        if (newerOpen) {
          await clickVolume('B');
          expect(requests, 2);
          pendingB.complete(docB);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
                .document
                .id,
            b.document.id,
          );
        } else {
          await tapLibraryDestination(tester, '网盘来源');
          await tester.pumpAndSettle();
          expect(find.byType(ReaderOpeningIndicator), findsNothing);
        }
        final before = remote.closes;
        pendingA.complete(docA);
        await tester.idle();
        await tester.pumpAndSettle();
        expect(remote.closes, before + 1);
        if (newerOpen) {
          expect(find.byType(ComicReaderScreen), findsOneWidget);
          expect(
            tester
                .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
                .document
                .id,
            b.document.id,
          );
        } else {
          expect(find.byType(ComicReaderScreen), findsNothing);
          expect(find.byType(SourcesScreen), findsOneWidget);
          await docB.close();
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(remote.closes, remote.opens);
      },
    );
  }
}
