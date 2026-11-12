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

import 'support/acceptance_workspace.dart';

// File pages independently checked against the printed TOC and the story
// images of the Tong Li Traditional Chinese single-page digital edition.
const _filePages = [
  [3, 57, 99, 145],
  [7, 41, 79, 115, 153],
  [7, 27, 72, 113, 159],
];

Future<String> _digest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

class _AcceptanceEditorial extends NativeEditorial {
  @override
  Future<String> installationId({String namespace = ''}) async =>
      'editorial-aot-acceptance';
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
  expect(ready(), isTrue, reason: label);
}

bool _enabled(WidgetTester tester, Finder label) {
  final button = find.ancestor(
    of: label,
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );
  return button.evaluate().isNotEmpty &&
      tester.widget<ButtonStyleButton>(button.first).onPressed != null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'three untagged AoT volumes review real OCR, jump and export matching pairs',
    timeout: const Timeout(Duration(minutes: 7)),
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 840);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final root = await acceptanceWorkspace();
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-aot-review-',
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
        final source = p.join(root.path, '进击的巨人 第0$n卷[台版].cbz');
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
      expect((await native.capabilities()).languages, contains('zh-Hant'));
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
        () => find.text('识别目录：完成 3 卷').evaluate().isNotEmpty,
        'all three volumes scan without OCR errors',
      );
      var auto = 0, manual = 0;
      for (final (volume, pages) in _filePages.indexed) {
        if (volume > 0) {
          await tester.tap(find.byKey(const ValueKey('chapter-review-volume')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('第 ${volume + 1} 卷 · 台版').last);
          await tester.pumpAndSettle();
        }
        expect(find.text('目录：文件第 2 页'), findsOneWidget);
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
          debugPrint(
            'AOT v${volume + 1} row ${row + 1}: ${(value.title as Text).data} — $subtitle',
          );
          if (subtitle.contains('建议文件')) {
            expect(subtitle, contains('建议文件第 $page 页'));
            auto++;
            continue;
          }
          expect(subtitle, contains('起始页待核对'));
          manual++;
          await tester.tap(tile);
          await _until(
            tester,
            () => find.text('核对章节起始页').evaluate().isNotEmpty,
            'page review opens',
          );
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
      expect(auto + manual, 14);
      debugPrint(
        'AOT aligned $auto automatic candidates and $manual human-reviewed starts',
      );
      await tester.tap(find.text('保存已核对的 3 卷'));
      await tester.pump();
      await _until(
        tester,
        () => find.text('保存到书库：完成 3 卷').evaluate().isNotEmpty,
        'catalog saves',
      );
      await tester.tap(find.text('导出 3 卷 CBZ 与侧车'));
      await tester.pump();
      await _until(
        tester,
        () => find.text('导出 CBZ 与侧车：完成 3 卷').evaluate().isNotEmpty,
        'native paired export completes',
      );
      expect(await output.list().length, 6);
      for (final (volume, pages) in _filePages.indexed) {
        final id = ids[volume];
        final source = await open(id);
        final bookPath = p.join(
          output.path,
          '进击的巨人 第0${volume + 1}卷[台版]-edited.cbz',
        );
        final copied = await CbzDocument.open(
          bookPath,
          id: id,
          expectedFingerprint: source.fingerprint,
        );
        try {
          final indices = [for (final page in pages) page - 1];
          final libraryToc = editorialReaderChapters(catalog, source);
          expect(libraryToc.map((c) => c.pageIndex), orderedEquals(indices));
          final cbzToc = copied.embeddedComicInfo!.chapters;
          expect(cbzToc.map((c) => c.pageIndex), orderedEquals(indices));
          expect(
            cbzToc.map((c) => c.title),
            orderedEquals(libraryToc.map((c) => c.title)),
          );
          final sidecar =
              jsonDecode(await File('$bookPath.mangatag.json').readAsString())
                  as Map;
          expect(sidecar['sha256'], await _digest(bookPath));
          expect(sidecar['sha256'], isNot(hashes[volume]));
          final sidecarToc = (sidecar['chapters'] as List).cast<Map>();
          expect(
            sidecarToc.map((c) => c['start']['index']),
            orderedEquals(indices),
          );
          expect(
            sidecarToc.map((c) => c['title']),
            orderedEquals(cbzToc.map((c) => c.title)),
          );
          for (final index in indices) {
            final page = copied.pageAt(index);
            expect(
              page.sourceName,
              '${(index + 1).toString().padLeft(3, '0')}.jpg',
            );
            expect(
              sha256.convert(await copied.readPage(index)),
              sha256.convert(await source.readPage(index)),
            );
          }
          expect(await _digest(sources[volume]), hashes[volume]);
          debugPrint(
            'AOT v${volume + 1} verified file pages: ${pages.join(', ')}',
          );
        } finally {
          await copied.close();
          await source.close();
        }
      }
    },
  );
}
