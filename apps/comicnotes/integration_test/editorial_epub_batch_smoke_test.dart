import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/editorial/batch_chapter_review.dart';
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

class _AcceptanceEditorial extends NativeEditorial {
  @override
  Future<String> installationId({String namespace = ''}) async =>
      'epub-batch-acceptance';
}

Future<String> _digest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

Future<void> _until(
  WidgetTester tester,
  bool Function() ready,
  String description,
) async {
  final until = DateTime.now().add(const Duration(minutes: 3));
  while (!ready() && DateTime.now().isBefore(until)) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 35));
  }
  expect(
    ready(),
    isTrue,
    reason:
        '$description\n${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).nonNulls.join(' · ')}',
  );
}

bool _enabled(WidgetTester tester, Finder label) {
  final button = find.ancestor(
    of: label,
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );
  return button.evaluate().isNotEmpty &&
      tester.widget<ButtonStyleButton>(button.first).onPressed != null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'local manga EPUB review and native paired exports',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 840);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final root = await acceptanceWorkspace();
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-epub-review-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final catalog = SqliteLibraryCatalog(
        sqlite3.open(p.join(workspace.path, 'library.sqlite')),
      );
      addTearDown(catalog.close);
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(workspace.path, 'books'),
      );
      final output = await Directory(p.join(workspace.path, 'export')).create();
      final native = _AcceptanceEditorial();
      expect((await native.capabilities()).epubCopy, isTrue);
      const names = ['魔都精兵 第01卷[日版]', '魔都精兵 第02卷[日版]', '胆大党 第14卷'];
      final ids = <DocumentId>[];
      final paths = <String>[], hashes = <String>[];
      for (final name in names) {
        final path = p.join(root.path, '$name.epub');
        paths.add(path);
        hashes.add(await _digest(path));
        final imported = await importer.importFile(path);
        ids.add(imported.entry.document.id);
      }

      String replicaPath(DocumentId id) =>
          catalog.browseDocument(id)!.replica!.location;

      Future<EpubComicDocument> open(DocumentId id) async {
        final entry = catalog.browseDocument(id)!;
        return await const LocalDocumentFactory().open(
              document: entry.document,
              source: await LocalFileDataSource.open(replicaPath(id)),
              pageMap: catalog.pagesForDocument(id),
            )
            as EpubComicDocument;
      }

      // Read independently from the original OPF spine and both source TOCs.
      const sourceIndices = [
        [0, 5, 6, 70, 126, 150, 172, 200, 202],
        [0, 7, 8, 28, 50, 68, 90, 110, 130, 150, 172, 196, 198],
      ];
      final reviewed = <List<ComicChapter>>[];
      for (final (n, id) in ids.take(2).indexed) {
        final document = await open(id);
        try {
          expect(
            document.nativeChapters.map((c) => c.pageIndex),
            sourceIndices[n],
          );
          expect(
            document.hasMatchingNativeNavigation(document.nativeChapters),
            isTrue,
          );
          expect(
            document.nativeChapters[2].title,
            startsWith(n == 0 ? '第1話' : '第6話'),
          );
          reviewed.add(document.nativeChapters.skip(1).toList());
        } finally {
          await document.close();
        }
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark(),
          home: Scaffold(
            body: Center(
              child: BatchChapterReviewDialog(
                catalog: catalog,
                ids: ids.take(2).toList(),
                openDocument: open,
                native: native,
                onSaved: () {},
                chooseExportDirectory: () async => output.path,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('扫描未审核卷'));
      await _until(
        tester,
        () => find.text('识别目录：完成 2 卷').evaluate().isNotEmpty,
        'two volumes scanned',
      );
      for (var n = 0; n < 2; n++) {
        if (n > 0) {
          await tester.tap(find.byKey(const ValueKey('chapter-review-volume')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('第 2 卷').last);
          await tester.pumpAndSettle();
        }
        expect(find.textContaining('排除的条目不会写入新目录'), findsOneWidget);
        final cover = find.byKey(const ValueKey('chapter-review-row-0'));
        await tester.tap(
          find.descendant(of: cover, matching: find.byTooltip('排除这项候选')),
        );
        await tester.pumpAndSettle();
        final tile = find.byKey(const ValueKey('chapter-review-row-2'));
        await tester.ensureVisible(tile);
        final start = sourceIndices[n][2] + 1;
        expect(
          (tester.widget<ListTile>(tile).subtitle as Text).data,
          contains('建议文件第 $start 页'),
        );
        await tester.tap(tile);
        final confirm = find.text('确认起始页');
        await _until(
          tester,
          () => _enabled(tester, confirm),
          'chapter opening image loads',
        );
        expect(find.byType(Image), findsWidgets);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('chapter-review-page')),
              )
              .controller!
              .text,
          '$start',
        );
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认本卷可对齐项'));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('保存已核对的 2 卷'));
      await _until(
        tester,
        () => find.text('保存到书库：完成 2 卷').evaluate().isNotEmpty,
        'confirmed TOCs saved in sandbox',
      );
      await tester.tap(find.text('导出 2 卷 EPUB 与侧车'));
      await _until(
        tester,
        () => find.text('导出 EPUB 与侧车：完成 2 卷').evaluate().isNotEmpty,
        'paired native exports complete',
      );
      expect(await output.list().length, 4);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // This real sample has only an NCX page index; create actual chapter links.
      final id = ids.last;
      final legacy = await open(id);
      try {
        expect(
          legacy.nativeChapters,
          isEmpty,
          reason: 'the NCX is a page index',
        );
        const starts = [ComicChapter(title: '第112話', pageIndex: 8)];
        final session = EditorialSession(
          catalog: catalog,
          document: legacy,
          native: native,
          localPath: replicaPath(id),
        );
        session.replaceChapters([
          for (final c in starts)
            EditorialChapter.manual(
              title: c.title,
              pageIndex: c.pageIndex,
              pageId: legacy.pageAt(c.pageIndex).id.value,
              resource: legacy.pageAt(c.pageIndex).sourceName,
            ),
        ]);
        final path = await session.publishCopyPair(output.path);
        final zip = await ZipResourceArchive.open(
          await LocalFileDataSource.open(path),
        );
        try {
          expect(zip.contains('manjian-nav.xhtml'), isTrue);
          expect(
            utf8.decode(await zip.read('vol.opf')),
            contains('properties="nav"'),
          );
        } finally {
          await zip.close();
        }
        reviewed.add(starts);
      } finally {
        await legacy.close();
      }
      expect(await output.list().length, 6);

      for (final (n, id) in ids.indexed) {
        final source = await open(id);
        final path = p.join(output.path, '${names[n]}-edited.epub');
        try {
          final copied = await EpubComicDocument.openSource(
            await LocalFileDataSource.open(path),
            id: id,
            expectedFingerprint: source.fingerprint,
          );
          try {
            expect(copied.pageCount, source.pageCount);
            expect(copied.rightToLeft, source.rightToLeft);
            expect(copied.hasMatchingNativeNavigation(reviewed[n]), isTrue);
            for (var i = 0; i < source.pageCount; i++) {
              expect(
                copied.pageAt(i).chapterResource,
                source.pageAt(i).chapterResource,
              );
              final before = sha256.convert(await source.readPage(i));
              final after = sha256.convert(await copied.readPage(i));
              expect(
                after,
                before,
                reason: '${names[n]}, original image ${i + 1}',
              );
            }
            final sidecar =
                jsonDecode(await File('$path.mangatag.json').readAsString())
                    as Map;
            expect(sidecar['format'], 'epub');
            expect(sidecar['sha256'], await _digest(path));
            expect(sidecar['sha256'], isNot(hashes[n]));
            expect(sidecar['chapters'], [
              for (final c in reviewed[n])
                {
                  'title': c.title,
                  'start': {
                    'index': c.pageIndex,
                    'resource': source.pageAt(c.pageIndex).chapterResource,
                  },
                },
            ]);
            expect(await _digest(paths[n]), hashes[n]);
            expect(await _digest(replicaPath(id)), hashes[n]);
            debugPrint(
              '${names[n]}: ${copied.pageCount} unchanged images; '
              'native and sidecar pages ${reviewed[n].map((c) => c.pageIndex + 1).join(", ")}',
            );
          } finally {
            await copied.close();
          }
        } finally {
          await source.close();
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 9)),
  );
}
