import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'fixtures/library_navigation.dart';

LibraryEntry _entry(int number) => LibraryEntry(
  series: Series(id: const SeriesId('batch-series'), title: '批量作品'),
  publication: Publication(
    id: PublicationId('volume-$number'),
    seriesId: const SeriesId('batch-series'),
    title: '原卷名$number',
    number: number,
  ),
  document: Document(
    id: DocumentId('file-$number'),
    format: DocumentFormat.cbz,
    title: 'source-$number.cbz',
    pageCount: 4,
  ),
  progress: DocumentProgress(
    documentId: DocumentId('file-$number'),
    pageIndex: number,
    updatedAt: DateTime(2026, 11, 9),
  ),
);

void _view(WidgetTester tester) {
  tester.view.physicalSize = const Size(1100, 950);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _images(WidgetTester tester, {bool Function()? until}) async {
  // File reads and native image codecs progress outside the widget fake clock.
  for (var attempt = 0; attempt < 200; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        (until?.call() ?? true)) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Cover work did not complete');
}

void main() {
  testWidgets('series and volume rows can edit metadata in the list', (
    tester,
  ) async {
    _view(tester);
    final catalog = MemoryLibraryCatalog([_entry(1), _entry(2)]);
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    expect(find.byTooltip('编辑元数据'), findsNothing);
    await tester.tap(find.byTooltip('切换到列表视图'));
    await tester.pumpAndSettle();

    final seriesEdit = find.byTooltip('编辑元数据');
    await tester.tap(seriesEdit);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, '系列名称'), '整理后作品');
    await tester.enterText(find.widgetWithText(TextFormField, '作者（可选）'), '新作者');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final series = catalog.findSeries(const SeriesId('batch-series'))!;
    expect(series.title, '整理后作品');
    expect(series.author, '新作者');
    expect(seriesEdit, findsOneWidget);

    await tester.tap(find.byTooltip('切换到单本'));
    await tester.pumpAndSettle();
    const id = DocumentId('file-1');
    final volumeEdit = find.descendant(
      of: find.byKey(const ValueKey<Object>(id)),
      matching: find.byTooltip('编辑元数据'),
    );
    await tester.tap(volumeEdit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('修改卷名…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('publication-title-field')),
      '整理后卷名',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(catalog.browseDocument(id)!.publication.title, '整理后卷名');
    expect(catalog.browseDocument(id)!.document.title, 'source-1.cbz');

    await tester.tap(volumeEdit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置文件版本…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edition-preset-日版')));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(catalog.browseDocument(id)!.edition, '日版');
    expect(catalog.browseDocument(const DocumentId('file-2'))!.edition, isNull);

    await tester.tap(find.byTooltip('开启多选'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('编辑元数据'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'series multi-select edits only the selected local volume titles',
    (tester) async {
      _view(tester);
      final catalog = MemoryLibraryCatalog([_entry(1), _entry(2), _entry(3)]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ComicCover).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('多选'));
      await tester.tap(find.byTooltip('多选'));
      await tester.pumpAndSettle();
      // Editing stays available even without remote/download services.
      expect(find.text('下载所选'), findsNothing);
      expect(find.text('移除下载'), findsNothing);
      for (final id in ['file-1', 'file-2']) {
        final row = find.byKey(ValueKey(DocumentId(id)));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.byTooltip('批量修改卷名'));
      await tester.tap(find.byTooltip('批量修改卷名'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch-title-volume-3')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-volume-1')),
        '旅程的开始',
      );
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-volume-2')),
        '新的相遇',
      );
      await tester.tap(find.text('保存卷名'));
      await tester.pumpAndSettle();
      expect(
        catalog.browseDocument(const DocumentId('file-1'))!.publication.title,
        '旅程的开始',
      );
      expect(
        catalog.browseDocument(const DocumentId('file-2'))!.publication.title,
        '新的相遇',
      );
      expect(
        catalog.browseDocument(const DocumentId('file-3'))!.publication.title,
        '原卷名3',
      );
      expect(find.byTooltip('退出多选'), findsNothing);
      expect(find.textContaining('旅程的开始'), findsWidgets);
      for (var i = 1; i <= 3; i++) {
        final current = catalog.browseDocument(DocumentId('file-$i'))!;
        expect(current.document.title, 'source-$i.cbz');
        expect(current.publication.number, i);
        expect(current.progress!.pageIndex, i);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'library multi-select opens title preview and crops selected covers',
    (tester) async {
      _view(tester);
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-batch-ui-'),
      ))!;
      addTearDown(() async {
        if (root.existsSync()) await root.delete(recursive: true);
      });
      final documents = Directory('${root.path}/documents')..createSync();
      final spread = img.Image(width: 400, height: 240);
      for (var y = 0; y < spread.height; y++) {
        for (var x = 0; x < spread.width; x++) {
          spread.setPixelRgb(x, y, x < 200 ? 255 : 0, 0, x < 200 ? 0 : 255);
        }
      }
      final archive = Uint8List.fromList(
        ZipEncoder().encode(
          Archive()
            ..addFile(ArchiveFile.bytes('cover.png', img.encodePng(spread))),
        ),
      );
      final source = File('${documents.path}/original.cbz')
        ..writeAsBytesSync(archive);
      final catalog = MemoryLibraryCatalog([_entry(1), _entry(2)]);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          documentsDirectory: documents.path,
          openDocument: (id) => CbzDocument.open(source.path, id: id),
        ),
      );
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('开启多选'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CNPosterCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('批量修改卷名'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('batch-title-volume-1')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('batch-title-volume-2')), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('批量裁剪封面'));
      await _images(tester);
      expect(find.byKey(const ValueKey('batch-cover-apply')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('batch-cover-rightHalf')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('batch-cover-apply')));
      await _images(
        tester,
        until: () =>
            find
                .byKey(const ValueKey('batch-cover-apply'))
                .evaluate()
                .isEmpty &&
            catalog
                    .browseDocument(const DocumentId('file-1'))!
                    .publication
                    .coverUri !=
                null,
      );
      final selected = catalog.browseDocument(const DocumentId('file-1'))!;
      expect(selected.publication.coverUri, isNotNull);
      expect(
        catalog
            .browseDocument(const DocumentId('file-2'))!
            .publication
            .coverUri,
        isNull,
      );
      final saved = img.decodePng(
        File.fromUri(selected.publication.coverUri!).readAsBytesSync(),
      )!;
      expect([saved.width, saved.height], [200, 240]);
      expect(saved.getPixel(100, 120).b.toInt(), 255);
      expect(source.readAsBytesSync(), archive);
      expect(find.byKey(const ValueKey('batch-cover-apply')), findsNothing);
      expect(find.byTooltip('批量裁剪封面'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await _images(tester);
    },
  );
}
