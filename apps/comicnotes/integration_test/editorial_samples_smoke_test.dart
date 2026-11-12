import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/editorial/editorial_dialog.dart';
import 'package:comicnotes/features/editorial/editorial_quick_access.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'support/acceptance_workspace.dart';

Future<String> _digest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

/// Keep the device identity out of normal UserDefaults. The CBZ writer and
/// source fingerprinting still use the actual macOS platform plugin.
class _AcceptanceEditorial extends NativeEditorial {
  @override
  Future<String> installationId({String namespace = ''}) async =>
      'editorial-acceptance';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final format in ['cbz', 'epub', 'pdf']) {
    testWidgets(
      'real $format saves volume title and metadata through the editor',
      (tester) async {
        final root = await acceptanceWorkspace();
        final sample = await Directory(
          p.join(root.path, 'samples', format),
        ).list().where((entry) => entry is File).single;
        final workspace = await Directory.systemTemp.createTemp(
          'manjian-editorial-sample-',
        );
        addTearDown(() => workspace.delete(recursive: true));
        final original = await _digest(sample.path);
        final dbPath = p.join(workspace.path, 'library.sqlite');
        final catalog = SqliteLibraryCatalog(sqlite3.open(dbPath));
        final importer = LocalComicImporter(
          catalog: catalog,
          directory: p.join(workspace.path, 'documents'),
        );
        final native = _AcceptanceEditorial();
        late DocumentId id;
        const newSeriesTitle = '系列标题验收';
        const newTitle = '新卷名 & 复核';
        const newPublisher = '卷册资料验收出版社';
        const chapterTitle = '验收章节 · 起始页';
        try {
          final imported = await importer.importFile(sample.path);
          final entry = imported.entry;
          id = entry.document.id;
          final path = entry.replica!.location;
          expect(await _digest(path), original);
          await tester.pumpWidget(
            MaterialApp(
              theme: CNTheme.dark(),
              home: EditorialAccessScope(
                catalog: catalog,
                openDocument: (id) async {
                  final current = catalog.browseDocument(id)!;
                  return const LocalDocumentFactory().open(
                    document: current.document,
                    source: await LocalFileDataSource.open(path),
                    pageMap: catalog.pagesForDocument(id),
                  );
                },
                native: native,
                onChanged: () {},
                child: Scaffold(
                  body: Center(
                    child: SeriesEditorialButton(seriesId: entry.series.id),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('卷册资料'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('metadata-volume-${id.value}')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('编辑目录与资料'));
          await tester.pumpAndSettle();
          final editor = find.byType(EditorialDialog);
          for (var i = 0; i < 80 && editor.evaluate().isEmpty; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          final session = tester.widget<EditorialDialog>(editor).session;
          expect(session.readable, isTrue);
          expect(session.document.pageCount, greaterThan(1));

          if (format == 'cbz') {
            await tester.tap(find.text('当前页建章节'));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byWidgetPredicate(
                (w) => w is TextField && w.decoration?.labelText == '章节标题',
              ),
              chapterTitle,
            );
            await tester.tap(find.text('确定'));
            await tester.pumpAndSettle();
          }

          await tester.tap(find.byKey(const ValueKey('editorial-tab-1')));
          await tester.pumpAndSettle();
          Future<void> enter(EditorialField field, String value) async {
            final input = find.byKey(ValueKey('editorial-field-${field.name}'));
            final scroll = find
                .descendant(
                  of: find.byKey(const PageStorageKey('editorial-fields')),
                  matching: find.byType(Scrollable),
                )
                .first;
            tester.state<ScrollableState>(scroll).position.jumpTo(0);
            await tester.pumpAndSettle();
            await tester.scrollUntilVisible(input, 180, scrollable: scroll);
            await tester.enterText(input, value);
            await tester.pumpAndSettle();
          }

          await enter(EditorialField.seriesTitle, newSeriesTitle);
          await enter(EditorialField.title, newTitle);
          await enter(EditorialField.publisher, newPublisher);
          await enter(EditorialField.releaseDate, '2024-02-29');
          expect(
            catalog.browseDocument(id)!.publication.title,
            entry.publication.title,
          );
          await tester.tap(find.text('保存到书库'));
          await tester.pumpAndSettle();
          expect(find.text('已保存到书库，原文件保持原样。'), findsOneWidget);
          expect(catalog.browseDocument(id)!.publication.title, newTitle);
          expect(catalog.browseDocument(id)!.series.title, newSeriesTitle);
          final proposal = jsonDecode(session.exportJSON()) as Map;
          expect(
            (proposal['displayedMetadata'] as Map)['publisher'],
            newPublisher,
          );

          if (format == 'cbz') {
            final copy = await session.stageCopy();
            try {
              final book = await CbzDocument.open(copy.path, id: id);
              try {
                final fields = documentEditorialFields(book);
                expect(fields[EditorialField.title], newTitle);
                expect(fields[EditorialField.publisher], newPublisher);
                expect(fields[EditorialField.releaseDate], '2024-02-29');
                expect(
                  book.embeddedComicInfo!.chapters.first.title,
                  chapterTitle,
                );
                expect(book.embeddedComicInfo!.chapters.first.pageIndex, 0);
                expect(book.fingerprint, session.document.fingerprint);
              } finally {
                await book.close();
              }
              final sidecar = jsonDecode(await session.mangaTagJSON()) as Map;
              expect(sidecar['sha256'], original);
              expect(
                ((sidecar['fields'] as Map)['title'] as Map)['value'],
                newTitle,
              );
            } finally {
              await native.discard(copy);
            }
          } else {
            await expectLater(session.stageCopy(), throwsStateError);
          }

          debugPrint(
            'EDITORIAL_SAMPLE $format pages=${session.document.pageCount} '
            'libraryTitle=true publisher=true date=true '
            'comicInfoCopy=${format == 'cbz'}',
          );
          await tester.tap(find.text('关闭'));
          await tester.pumpAndSettle();
          expect(editor, findsNothing);
          expect(await _digest(path), original);
          expect(await _digest(sample.path), original);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          catalog.close();
        }
        final reopened = SqliteLibraryCatalog(sqlite3.open(dbPath));
        try {
          expect(reopened.browseDocument(id)!.publication.title, newTitle);
          expect(reopened.browseDocument(id)!.series.title, newSeriesTitle);
          final content = reopened.editorialContent(id)!;
          expect(content.metadata[EditorialField.publisher], newPublisher);
          expect(content.metadata[EditorialField.releaseDate], '2024-02-29');
          if (format == 'cbz') {
            expect(content.chapters.first.title, chapterTitle);
          }
        } finally {
          reopened.close();
        }
      },
      skip: acceptanceWorkspacePath.isEmpty,
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }
}
