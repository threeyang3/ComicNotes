import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/editorial/batch_chapter_review.dart';
import 'package:comicnotes/features/editorial/editorial_entry.dart';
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

import 'acceptance_workspace.dart';

Future<String> _digest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

class _AcceptanceEditorial extends NativeEditorial {
  @override
  Future<String> installationId({String namespace = ''}) async =>
      'editorial-batch-acceptance';
}

Future<void> _until(
  WidgetTester tester,
  bool Function() ready,
  String label,
) async {
  final until = DateTime.now().add(const Duration(minutes: 3));
  while (!ready() && DateTime.now().isBefore(until)) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(ready(), isTrue, reason: '$label\n${_visibleText(tester)}');
}

String _visibleText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data)
    .nonNulls
    .join(' · ');

bool _enabled(WidgetTester tester, Finder label) {
  final button = find.ancestor(
    of: label,
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );
  return button.evaluate().isNotEmpty &&
      tester.widget<ButtonStyleButton>(button.first).onPressed != null;
}

void runEditorialBatchAcceptance({
  required String series,
  required String format,
  required List<List<int>> filePages,
  required List<int> tocPages,
  List<List<int>>? printedPages,
  List<List<String>>? expectedTitles,
}) {
  final pdf = format == 'PDF';
  final extension = format.toLowerCase();
  final total = filePages.fold(0, (count, pages) => count + pages.length);
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    '$series $format batch review uses real OCR and exports verified pairs',
    timeout: const Timeout(Duration(minutes: 7)),
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 840);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final root = await acceptanceWorkspace();
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-batch-review-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final catalog = SqliteLibraryCatalog(
        sqlite3.open(p.join(workspace.path, 'library.sqlite')),
      );
      addTearDown(catalog.close);
      final output = await Directory(p.join(workspace.path, 'export')).create();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(workspace.path, 'books'),
      );
      final sources = <String>[], hashes = <String>[], ids = <DocumentId>[];
      for (var n = 1; n <= 3; n++) {
        final source = p.join(root.path, '$series 第0$n卷[台版].$extension');
        sources.add(source);
        hashes.add(await _digest(source));
        final imported = await importer.importFile(source);
        expect(imported.entry.edition, '台版');
        expect(imported.entry.publication.number, n);
        ids.add(imported.entry.document.id);
      }
      Future<ComicDocument> open(DocumentId id) async {
        final entry = catalog.browseDocument(id)!;
        return const LocalDocumentFactory().open(
          document: entry.document,
          source: await LocalFileDataSource.open(entry.replica!.location),
          pageMap: catalog.pagesForDocument(id),
        );
      }

      final native = _AcceptanceEditorial();
      final capabilities = await native.capabilities();
      expect(capabilities.languages, contains('zh-Hant'));
      expect(pdf ? capabilities.pdfCopy : capabilities.cbzCopy, isTrue);
      for (final id in ids) {
        final doc = await open(id);
        try {
          expect(doc.embeddedComicInfo?.chapters ?? [], isEmpty);
        } finally {
          await doc.close();
        }
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark(),
          home: Scaffold(
            body: Center(
              child: BatchChapterReviewDialog(
                catalog: catalog,
                ids: ids,
                openDocument: open,
                native: native,
                onSaved: () {},
                chooseExportDirectory: () async => output.path,
              ),
            ),
          ),
        ),
      );
      final scan = find.text('扫描未审核卷');
      await _until(
        tester,
        () => _enabled(tester, scan),
        'real OCR is available',
      );
      await tester.tap(scan);
      await tester.pump();
      await _until(
        tester,
        () => find.textContaining('识别目录：完成').evaluate().isNotEmpty,
        'batch OCR returns a result',
      );
      expect(
        find.text('识别目录：完成 3 卷'),
        findsOneWidget,
        reason: _visibleText(tester),
      );
      var auto = 0, manual = 0;
      for (final (volume, pages) in filePages.indexed) {
        if (volume > 0) {
          await tester.tap(find.byKey(const ValueKey('chapter-review-volume')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('第 ${volume + 1} 卷 · 台版').last);
          await tester.pumpAndSettle();
        }
        expect(find.text('目录：文件第 ${tocPages[volume]} 页'), findsOneWidget);
        final reviewList = find.byKey(ValueKey(ids[volume]));
        expect(
          tester
              .widget<ListView>(reviewList)
              .childrenDelegate
              .estimatedChildCount,
          pages.length,
          reason: 'Every entry of the printed TOC is present',
        );
        for (final (row, page) in pages.indexed) {
          final tile = find.byKey(ValueKey('chapter-review-row-$row'));
          final list = find.byKey(ValueKey(ids[volume]));
          await tester.scrollUntilVisible(
            tile,
            95,
            scrollable: find.descendant(
              of: list,
              matching: find.byType(Scrollable),
            ),
          );
          final value = tester.widget<ListTile>(tile);
          final subtitle = (value.subtitle! as Text).data!;
          final title = (value.title as Text).data!;
          final expectedTitle = expectedTitles?[volume][row];
          if (printedPages != null) {
            expect(subtitle, contains('印刷第 ${printedPages[volume][row]} 页'));
          }
          debugPrint(
            '$format v${volume + 1} row ${row + 1}: ${(value.title as Text).data} — $subtitle',
          );
          if (subtitle.contains('建议文件')) {
            expect(subtitle, contains('建议文件第 $page 页'));
            auto++;
            if (expectedTitle == null || title == expectedTitle) continue;
          } else {
            expect(subtitle, contains('起始页待核对'));
            manual++;
          }
          await tester.tap(tile);
          await _until(
            tester,
            () => find.text('核对章节起始页').evaluate().isNotEmpty,
            'page review opens',
          );
          if (expectedTitle != null && expectedTitle != title) {
            await tester.enterText(
              find.byKey(const ValueKey('chapter-review-title')),
              expectedTitle,
            );
          }
          final input = find.byKey(const ValueKey('chapter-review-page'));
          await tester.enterText(input, '$page');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pump();
          final confirm = find.text('确认起始页');
          await _until(
            tester,
            () => _enabled(tester, confirm),
            'source page preview loads',
          );
          expect(find.byType(Image), findsWidgets);
          await tester.tap(confirm);
          await tester.pumpAndSettle();
        }
        final bulk = find.text('确认本卷可对齐项');
        if (_enabled(tester, bulk)) {
          await tester.tap(bulk);
          await tester.pumpAndSettle();
        }
      }
      expect(auto, greaterThan(0));
      expect(manual, greaterThan(0));
      expect(auto + manual, total);
      debugPrint(
        '$format aligned $auto automatic candidates and $manual human-reviewed starts',
      );
      await tester.tap(find.text('保存已核对的 3 卷'));
      await tester.pump();
      await _until(
        tester,
        () => find.text('保存到书库：完成 3 卷').evaluate().isNotEmpty,
        'catalog saves',
      );
      await tester.tap(find.text('导出 3 卷 $format 与侧车'));
      await tester.pump();
      await _until(
        tester,
        () => find.text('导出 $format 与侧车：完成 3 卷').evaluate().isNotEmpty,
        'native paired export completes',
      );
      expect(await output.list().length, 6);
      for (final (volume, pages) in filePages.indexed) {
        final id = ids[volume];
        final source = await open(id);
        final bookPath = p.join(
          output.path,
          '$series 第0${volume + 1}卷[台版]-edited.$extension',
        );
        final ComicDocument copied = pdf
            ? await PdfComicDocument.open(
                await LocalFileDataSource.open(bookPath),
                id: id,
              )
            : await CbzDocument.open(
                bookPath,
                id: id,
                expectedFingerprint: source.fingerprint,
              );
        try {
          if (pdf) {
            await _expectOriginalPrefix(File(sources[volume]), File(bookPath));
          }
          expect(copied.pageCount, source.pageCount);
          final indices = [for (final page in pages) page - 1];
          final libraryToc = editorialReaderChapters(catalog, source);
          expect(libraryToc.map((c) => c.pageIndex), orderedEquals(indices));
          final nativeToc = copied.embeddedComicInfo!.chapters;
          expect(nativeToc.map((c) => c.pageIndex), orderedEquals(indices));
          expect(
            nativeToc.map((c) => c.title),
            orderedEquals(libraryToc.map((c) => c.title)),
          );
          final sidecar =
              jsonDecode(await File('$bookPath.mangatag.json').readAsString())
                  as Map;
          expect(sidecar['format'], extension);
          expect(sidecar['sha256'], await _digest(bookPath));
          expect(sidecar['sha256'], isNot(hashes[volume]));
          final sidecarToc = (sidecar['chapters'] as List).cast<Map>();
          if (pdf) {
            expect(
              sidecarToc.map((c) => c['start']['resource']),
              everyElement(''),
            );
            expect(
              nativeToc.map((c) => c.title),
              orderedEquals(expectedTitles![volume]),
            );
          }
          expect(
            sidecarToc.map((c) => c['start']['index']),
            orderedEquals(indices),
          );
          expect(
            sidecarToc.map((c) => c['title']),
            orderedEquals(nativeToc.map((c) => c.title)),
          );
          for (final index in indices) {
            final page = copied.pageAt(index);
            expect(
              page.locator.entryName,
              pdf
                  ? 'pdf-page-$index'
                  : '${(index + 1).toString().padLeft(3, '0')}.jpg',
            );
            expect(
              sha256.convert(await copied.readPage(index)),
              sha256.convert(await source.readPage(index)),
            );
          }
          expect(await _digest(sources[volume]), hashes[volume]);
          debugPrint(
            '$format v${volume + 1} verified file pages: ${pages.join(', ')}',
          );
        } finally {
          await copied.close();
          await source.close();
        }
      }
    },
  );
}

Future<void> _expectOriginalPrefix(File source, File output) async {
  final bytes = await source.length();
  expect(await output.length(), greaterThan(bytes));
  final prefix = await sha256.bind(output.openRead(0, bytes)).first;
  expect(
    prefix.toString(),
    await _digest(source.path),
    reason: 'The exported PDF keeps all original objects byte for byte',
  );
}
