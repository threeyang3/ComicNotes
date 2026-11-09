import 'package:comicnotes/features/remarks/library_remark_card.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'series and volume remark editors save, cancel and explicitly clear',
    (tester) async {
      const seriesId = SeriesId('series');
      const volumeId = PublicationId('volume');
      final catalog = MemoryLibraryCatalog([
        LibraryEntry(
          series: Series(id: seriesId, title: '系列'),
          publication: const Publication(
            id: volumeId,
            seriesId: seriesId,
            title: '第一卷',
          ),
          document: Document(
            id: const DocumentId('book'),
            format: DocumentFormat.cbz,
            pageCount: 1,
          ),
        ),
      ]);
      final series = LibraryRemarkTarget.series(seriesId);
      final volume = LibraryRemarkTarget.publication(volumeId);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Column(
              children: [
                LibraryRemarkCard(
                  store: catalog,
                  target: series,
                  title: '系列',
                  compact: true,
                ),
                LibraryRemarkCard(
                  store: catalog,
                  target: volume,
                  title: '第一卷',
                  compact: true,
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(Card), findsNothing);
      expect(find.text('记录缺漏、整理说明或待办。'), findsNothing);
      await tester.tap(find.byTooltip('添加备注').first);
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoTextField), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('library-remark-field')),
        '系列有待补卷',
      );
      await tester.tap(find.text('保存备注'));
      await tester.pumpAndSettle();
      expect(catalog.remarkFor(series), '系列有待补卷');
      expect(catalog.remarkFor(volume), isEmpty);
      expect(find.text('系列有待补卷'), findsOneWidget);

      await tester.tap(find.byTooltip('添加备注'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('library-remark-field')),
        '本卷缺第 4 页',
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(catalog.remarkFor(volume), isEmpty);

      await tester.tap(find.byTooltip('编辑备注'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空'));
      await tester.tap(find.text('保存备注'));
      await tester.pumpAndSettle();
      expect(catalog.remarkFor(series), isEmpty);
      expect(find.byTooltip('添加备注'), findsNWidgets(2));
    },
  );
}
