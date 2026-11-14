import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/single_book_view.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'single books show edition tags in the gallery, table and preview',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(880, 600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const seriesId = SeriesId('edition-series');
      final entry = LibraryEntry(
        series: Series(id: seriesId, title: '样本漫画'),
        publication: const Publication(
          id: PublicationId('edition-publication'),
          seriesId: seriesId,
          title: '第 1 卷',
          number: 1,
        ),
        document: Document(
          id: const DocumentId('edition-document'),
          format: DocumentFormat.cbz,
          pageCount: 10,
          originalFilename: '样本漫画 第01卷 [东立][4K][双页].cbz',
        ),
        edition: '台版 · 彩版',
      );

      Future<void> show({required bool listView, double? columnWidth}) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleBookView(
                key: ValueKey((listView, columnWidth)),
                entries: [entry],
                listView: listView,
                coverWidth: 88,
                visibleColumns: const {'edition'},
                columnWidths: {'edition': ?columnWidth},
                onRead: (_) {},
                onShelves: (_) {},
                onDetails: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      const labels = ['台版', '彩版', '东立', '4K', '双页'];
      final allLabels = labels.join(' · ');
      List<String> tagLabels(Finder scope) => tester
          .widgetList<EditionTag>(
            find.descendant(of: scope, matching: find.byType(EditionTag)),
          )
          .map((tag) => tag.label)
          .toList();

      await show(listView: false);
      expect(tagLabels(find.byType(SingleBookView)), contains('台版'));
      expect(find.byTooltip(allLabels), findsOneWidget);
      expect(tester.takeException(), isNull);

      await show(listView: true, columnWidth: 280);
      expect(tagLabels(find.byType(SingleBookView)), labels);
      final title = find.textContaining('样本漫画 · 第 1 卷');
      final gesture = await tester.startGesture(tester.getCenter(title.first));
      await tester.pump(const Duration(milliseconds: 350));
      await gesture.up();
      await tester.pumpAndSettle();
      final preview = find.byKey(const ValueKey('library-table-preview'));
      expect(find.text('选择一行查看封面'), findsNothing);
      expect(tagLabels(preview), labels);
      expect(tester.takeException(), isNull);

      await show(listView: true, columnWidth: 48);
      expect(find.byTooltip(allLabels), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
