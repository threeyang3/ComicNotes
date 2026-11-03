import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'view, title order, cover size and menu preserve catalog entries',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = MemoryLibraryCatalog([
        for (final name in ['Beta', 'Alpha'])
          LibraryEntry(
            series: Series(id: SeriesId(name), title: name),
            publication: Publication(
              id: PublicationId(name),
              seriesId: SeriesId(name),
              title: '$name volume',
            ),
            document: Document(
              id: DocumentId(name),
              format: DocumentFormat.cbz,
              pageCount: 2,
              createdAt: DateTime.utc(2026, 1, name == 'Beta' ? 2 : 1),
            ),
          ),
      ]);
      final ids = catalog.entries.map((e) => e.document.id).toList();
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      final originalWidth = tester
          .getSize(find.byType(CNPosterCard).first)
          .width;
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text('封面尺寸：大'),
          matching: find.byWidgetPredicate(
            (widget) => widget is CNCheckedMenuItem,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(CNPosterCard).first).width,
        greaterThan(originalWidth),
      );
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换列表'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNothing);
      expect(
        tester.getTopLeft(find.text('Beta')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text('书名'),
          matching: find.byWidgetPredicate(
            (widget) => widget is CNCheckedMenuItem,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Alpha')).dy,
        lessThan(tester.getTopLeft(find.text('Beta')).dy),
      );
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看卷册与书架'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha volume'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('书库选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换网格'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      expect(catalog.entries.map((e) => e.document.id), ids);
      expect(catalog.entries.every((e) => e.progress == null), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('library toolbar remains usable at 800px width', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ComicNotesApp(catalog: MemoryLibraryCatalog()));
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('导入漫画').hitTestable(), findsOneWidget);
    expect(find.byTooltip('书库选项').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
