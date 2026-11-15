import 'dart:io';

import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/editorial/editorial_quick_access.dart';
import 'package:comicnotes/features/editorial/online_metadata_dialog.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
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

const _twIsbn = '9789575392581';
const _jpIsbn = '9784091233714';

class _AcceptanceEditorial extends NativeEditorial {
  @override
  Future<String> installationId({String namespace = ''}) async =>
      'local-metadata-acceptance';
}

Future<String> _digest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'local archive recognition, first-import matching and live volume catalogues',
    (tester) async {
      final root = await acceptanceWorkspace();
      final samples = p.join(root.path, 'samples');
      final dbPath = p.join(root.path, 'library.sqlite');
      final db = sqlite3.open(dbPath);
      final catalog = SqliteLibraryCatalog(db);
      final store = DiscoveryStore(db);
      final discovery = ComicDiscovery(
        store: store,
        registry: SourceRegistry(),
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: (_) async {},
        ),
        metadata: BangumiMetadataProvider(store, p.join(root.path, 'artwork')),
      );
      final lookups = <Future<void>>[];
      catalog.onNewSeriesImported = (series) {
        lookups.add(discovery.matchOnFirstImport(series));
      };
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'documents'),
      );
      late final LibraryEntry conan;
      late final LibraryEntry chainsaw;
      late final String conanInput;
      late final String originalDigest;
      String? taiwanDate;
      try {
        final scan = await scanLocalComicFolder(
          samples,
          knownPaths: importer.knownPaths,
        );
        expect(scan.issues, isEmpty);
        expect(scan.files, hasLength(3));
        for (final file in scan.files) {
          final result = await importer.importFile(file.path);
          final entry = result.entry;
          expect(entry.document.pageCount, greaterThan(0));
          expect(
            catalog.pagesForDocument(entry.document.id),
            hasLength(entry.document.pageCount),
          );
          expect(entry.publication.number, file.title.number);
          debugPrint(
            'LOCAL_RECOGNITION ${file.name} → ${entry.series.title} | '
            '${entry.publication.title} | #${entry.publication.number} | '
            '${entry.edition ?? "未标版别"} | ${entry.document.pageCount} 页 | '
            '作者 ${entry.series.author ?? "未识别"}',
          );
          if (entry.document.format == DocumentFormat.cbz) {
            conan = entry;
            conanInput = file.path;
          } else if (entry.document.format == DocumentFormat.epub) {
            expect(entry.series.author, '新挑限');
            expect(entry.publication.number, 1);
            expect(entry.edition, '台版');
            final replica = entry.replica!;
            final document = await const LocalDocumentFactory().open(
              document: entry.document,
              source: await LocalFileDataSource.open(replica.location),
              pageMap: catalog.pagesForDocument(entry.document.id),
            );
            try {
              final info = document.embeddedComicInfo!;
              expect(info.writer, '新挑限');
              expect(info.publisher, '台灣角川');
              expect(info.languageIso, 'zh-Hant-TW');
              debugPrint(
                'EPUB_METADATA ${info.writer} | ${info.publisher} | ${info.languageIso}',
              );
            } finally {
              await document.close();
            }
          } else if (entry.document.format == DocumentFormat.pdf) {
            chainsaw = entry;
            expect(entry.series.title, '电锯人');
            expect(entry.publication.number, 11);
            expect(entry.publication.title, '第 11 卷 · 加油！鏈鋸人！');
          }
        }
        expect(conan.series.title, '名偵探柯南');
        expect(conan.series.author, '青山剛昌');
        expect(conan.publication.number, 1);
        expect(conan.edition, '台版');
        originalDigest = await _digest(conanInput);
        final duplicate = await importer.importFile(conanInput);
        expect(duplicate.existing, isTrue);
        expect(catalog.entries, hasLength(3));
        await Future.wait(lookups);
        expect(store.metadata(chainsaw.series.id.value)?['id'], isNotNull);
        for (final entry in catalog.entries) {
          final linked = store.metadata(entry.series.id.value);
          final candidates = discovery.initialMatchCandidates(
            entry.series.id.value,
            entry.series.title,
          );
          debugPrint(
            'SERIES_SCRAPE ${entry.series.title} | '
            '${candidates?.length ?? "检索未完成"} 个 Bangumi 候选 | '
            '已关联 ${linked?["id"] ?? "无"}',
          );
        }

        await tester.binding.setSurfaceSize(const Size(1160, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: EditorialAccessScope(
              catalog: catalog,
              openDocument: (_) => throw StateError('Use the catalog snapshot'),
              native: _AcceptanceEditorial(),
              onChanged: () {},
              child: Scaffold(
                body: Center(
                  child: SeriesEditorialButton(seriesId: conan.series.id),
                ),
              ),
            ),
          ),
        );
        final review = find.byType(OnlineMetadataReviewDialog);
        Future<void> openReview() async {
          await tester.tap(find.byTooltip('卷册资料'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(ValueKey('metadata-volume-${conan.document.id.value}')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('在线匹配本卷'));
          await tester.pumpAndSettle();
          expect(review, findsOneWidget);
        }

        Future<void> untilIdle() async {
          final search = find.widgetWithText(FilledButton, '检索');
          final deadline = DateTime.now().add(const Duration(seconds: 60));
          while (tester.widget<FilledButton>(search).onPressed == null) {
            if (DateTime.now().isAfter(deadline)) fail('在线检索未完成');
            await tester.pump(const Duration(milliseconds: 120));
          }
          await tester.pumpAndSettle();
        }

        Future<void> search([String? query]) async {
          if (query != null) {
            await tester.enterText(
              find.descendant(of: review, matching: find.byType(TextField)),
              query,
            );
          }
          await tester.tap(find.text('检索'));
          await tester.pump();
          await untilIdle();
        }

        Finder candidate(String isbn) => find.descendant(
          of: review,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ListTile &&
                widget.subtitle is Text &&
                ((widget.subtitle as Text).data ?? '').contains('ISBN $isbn'),
          ),
        );

        String reviewText() => tester
            .widgetList<Text>(
              find.descendant(of: review, matching: find.byType(Text)),
            )
            .map((text) => text.data)
            .whereType<String>()
            .join(' | ');

        Future<void> adoptAndSave() async {
          final accept = find.textContaining(RegExp(r'采用 [1-9]\d* 项到草稿'));
          expect(accept, findsOneWidget, reason: reviewText());
          final before = catalog.editorialContent(conan.document.id)?.toJson();
          await tester.tap(accept);
          await tester.pumpAndSettle();
          expect(catalog.editorialContent(conan.document.id)?.toJson(), before);
          await tester.tap(find.text('保存到书库'));
          await tester.pumpAndSettle();
          expect(find.text('保存匹配的卷册资料'), findsNothing);
        }

        await tester.pumpAndSettle();
        await openReview();
        await tester.tap(find.byKey(const ValueKey('online-source')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('台湾 ISBN 站').last);
        await tester.pumpAndSettle();
        expect(find.text('当前文件版本'), findsWidgets);
        await search();
        final taiwan = candidate(_twIsbn);
        expect(taiwan, findsOneWidget, reason: reviewText());
        expect(
          (tester.widget<ListTile>(taiwan).subtitle as Text).data,
          contains('第 1 卷'),
        );
        debugPrint('TAIWAN_TITLE_QUERY found ISBN $_twIsbn');
        await tester.tap(taiwan);
        await tester.pumpAndSettle();
        final precision = find.textContaining('来源日期：');
        if (precision.evaluate().isNotEmpty) {
          debugPrint(tester.widget<Text>(precision).data);
        }
        for (final field in [
          EditorialField.publisher,
          EditorialField.releaseDate,
        ]) {
          final control = find.byKey(ValueKey('online-field-${field.name}'));
          if (control.evaluate().isEmpty) continue;
          await tester.ensureVisible(control);
          if (!tester.widget<CNCheckboxListTile>(control).value!) {
            await tester.tap(control);
            await tester.pumpAndSettle();
          }
        }
        await adoptAndSave();
        var metadata = catalog.editorialContent(conan.document.id)!.metadata;
        expect(metadata[EditorialField.isbn], _twIsbn);
        expect(metadata[EditorialField.publisher], contains('青文'));
        taiwanDate = metadata[EditorialField.releaseDate];
        debugPrint(
          'TAIWAN_SAVED publisher=${metadata[EditorialField.publisher]} '
          'isbn=$_twIsbn exact_date=${taiwanDate ?? "未写入"}',
        );

        await openReview();
        await search(_jpIsbn);
        final japan = candidate(_jpIsbn);
        expect(japan, findsOneWidget, reason: reviewText());
        await tester.tap(japan);
        await tester.pump();
        await untilIdle();
        expect(find.byKey(const ValueKey('online-field-title')), findsNothing);
        expect(
          find.byKey(const ValueKey('online-field-publisher')),
          findsNothing,
        );
        await adoptAndSave();
        metadata = catalog.editorialContent(conan.document.id)!.metadata;
        expect(metadata[EditorialField.japaneseIsbn], _jpIsbn);
        expect(metadata[EditorialField.japanesePublisher], '小学館');
        debugPrint(
          'JAPANESE_SAVED publisher=小学館 isbn=$_jpIsbn '
          'paper=${metadata[EditorialField.japaneseReleaseDate]} '
          'ebook=${metadata[EditorialField.japaneseEbookReleaseDate]}',
        );
        expect(await _digest(conan.replica!.location), originalDigest);
        expect(await _digest(conanInput), originalDigest);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        discovery.dispose();
        await Future.wait(lookups);
        catalog.close();
      }
      final reopened = SqliteLibraryCatalog(sqlite3.open(dbPath));
      try {
        final entry = reopened.browseDocument(conan.document.id)!;
        final metadata = reopened.editorialContent(conan.document.id)!.metadata;
        expect(entry.edition, '台版');
        expect(entry.publication.title, conan.publication.title);
        expect(metadata[EditorialField.isbn], _twIsbn);
        expect(metadata[EditorialField.japaneseIsbn], _jpIsbn);
        expect(metadata[EditorialField.releaseDate], taiwanDate);
        expect(metadata[EditorialField.publisher], contains('青文'));
      } finally {
        reopened.close();
      }
    },
    skip: acceptanceWorkspacePath.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
