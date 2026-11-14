import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(series.title));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一组卷册'));
      await tester.pumpAndSettle();

      Future<void> openBatchPicker() async {
        await tester.tap(find.byTooltip('作品更多操作'));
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
      expect(find.text('连载版'), findsOneWidget);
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
