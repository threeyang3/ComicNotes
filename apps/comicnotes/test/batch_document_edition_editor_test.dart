import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets(
    'series and selected library books can fill old directory editions',
    (tester) async {
      tester.view.physicalSize = const Size(960, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final root = Directory.systemTemp.createTempSync(
        'manjian-directory-edition.',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      LibraryEntry volume(
        String id,
        String work,
        int number,
        List<String> directories, {
        String? edition,
        bool manual = false,
      }) {
        final filename = '第 $number 卷.cbz';
        return LibraryEntry(
          series: Series(id: SeriesId(work), title: work),
          publication: Publication(
            id: PublicationId('volume-$id'),
            seriesId: SeriesId(work),
            title: '第 $number 卷',
            number: number,
            sortOrder: number,
          ),
          document: Document(
            id: DocumentId(id),
            format: DocumentFormat.cbz,
            originalFilename: filename,
            pageCount: 1,
          ),
          originLocations: [
            p.joinAll([root.path, ...directories, filename]),
          ],
          edition: edition,
          editionIsManual: manual,
        );
      }

      final catalog = MemoryLibraryCatalog([
        volume('inferred', '手边漫画', 1, ['东立', '手边漫画', '完全版']),
        volume(
          'manual',
          '手边漫画',
          2,
          ['东立', '手边漫画'],
          edition: '尖端',
          manual: true,
        ),
        volume('selected', '另一部漫画', 1, ['另一部漫画', '民间', '样本汉化组']),
      ]);
      LibraryEntry saved(String id) => catalog.entries.singleWhere(
        (entry) => entry.document.id == DocumentId(id),
      );

      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('手边漫画'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('卷册管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从目录补齐全系列版别'));
      await tester.pumpAndSettle();
      expect(
        saved('inferred').edition?.split(' · '),
        containsAll(['东立', '完全版']),
      );
      expect(saved('inferred').editionIsManual, isFalse);
      expect(saved('manual').edition, '尖端');
      expect(saved('selected').edition, isNull);

      Navigator.of(tester.element(find.byTooltip('卷册管理'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('开启多选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('另一部漫画'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理所选…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从目录补齐版别'));
      await tester.pumpAndSettle();
      expect(saved('selected').edition, contains('民间'));
      expect(saved('selected').edition, contains('样本汉化组'));
      expect(saved('manual').edition, '尖端');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'series edition picker only saves checked files on confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(960, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final series = Series(id: const SeriesId('series'), title: '测试漫画');
      final catalog = MemoryLibraryCatalog([
        for (var number = 1; number <= 12; number++)
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('volume-$number'),
              seriesId: series.id,
              title: '第 $number 卷',
              number: number,
              sortOrder: number,
            ),
            document: Document(
              id: DocumentId('file-$number'),
              format: DocumentFormat.cbz,
              pageCount: 1,
            ),
            edition: '台版',
            editionIsManual: true,
          ),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text(series.title));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一组卷册'));
      await tester.pumpAndSettle();

      Future<void> openBatchPicker() async {
        await tester.tap(find.byTooltip('卷册管理'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('批量设置版本…'));
        await tester.pumpAndSettle();
        expect(find.text('全系列 12 个文件，已选 0 个'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
              .onPressed,
          isNull,
        );
      }

      await openBatchPicker();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('全系列 12 个文件，已选 12 个'), findsOneWidget);
      await tester.tap(find.text('取消全选'));
      await tester.pumpAndSettle();
      expect(find.text('全系列 12 个文件，已选 0 个'), findsOneWidget);
      await tester.tap(find.text('勾选当前组'));
      await tester.pumpAndSettle();
      expect(find.text('全系列 12 个文件，已选 2 个'), findsOneWidget);
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(catalog.entries.map((entry) => entry.edition).toSet(), {'台版'});

      await openBatchPicker();
      await tester.tap(find.text('勾选当前组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请选择或输入版本标签，或选择未指定。'), findsOneWidget);
      expect(catalog.entries.map((entry) => entry.edition).toSet(), {'台版'});
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await openBatchPicker();
      await tester.tap(find.byKey(const ValueKey('edition-pick-file-1')));
      await tester.tap(find.byKey(const ValueKey('edition-pick-file-2')));
      await tester.pumpAndSettle();
      expect(find.text('全系列 12 个文件，已选 2 个'), findsOneWidget);
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edition-custom-tags')), findsOneWidget);
      expect(catalog.entries.map((entry) => entry.edition).toSet(), {'台版'});
      expect(find.text('连载'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edition-preset-民间')));
      await tester.tap(find.byKey(const ValueKey('edition-preset-彩版')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        catalog.entries
            .where((entry) => entry.edition == '彩版 · 民间版')
            .map((entry) => entry.document.id),
        [const DocumentId('file-1'), const DocumentId('file-2')],
      );
      expect(
        catalog.entries.where((entry) => entry.edition == '台版'),
        hasLength(10),
      );

      await tester.tap(find.text('全部版本'));
      await tester.pumpAndSettle();
      await openBatchPicker();
      await tester.tap(find.byKey(const ValueKey('edition-pick-file-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edition-clear')));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        catalog.entries
            .where((entry) => entry.edition == null && entry.editionIsManual)
            .map((entry) => entry.document.id),
        [const DocumentId('file-1')],
      );
    },
  );
}
