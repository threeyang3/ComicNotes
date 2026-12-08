import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'series multi-select marks unread, moves a volume and merges the rest',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = Series(id: const SeriesId('source'), title: '源作品');
      final target = Series(id: const SeriesId('target'), title: '目标作品');
      const first = DocumentId('volume-1');
      const second = DocumentId('volume-2');
      final catalog =
          MemoryLibraryCatalog([
              _entry(source, first, 1),
              _entry(source, second, 2),
              _entry(target, const DocumentId('target-1'), 1),
            ])
            ..setDocumentRead(first, true)
            ..setDocumentRead(second, true);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, appPreferences: preferences),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNPosterCard && widget.title == source.title,
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> selectDestination(String confirm) async {
        await tap(find.byKey(const ValueKey('series-transfer-target')));
        await tap(find.text(target.title).last);
        await tap(find.widgetWithText(FilledButton, confirm));
      }

      await tap(find.byTooltip('多选'));
      await tap(find.text('全选'));
      await tap(find.text('标为未读'));
      expect(catalog.browseDocument(first)?.readOverride, isFalse);
      expect(catalog.browseDocument(second)?.readOverride, isFalse);
      expect(find.byTooltip('退出多选'), findsNothing);

      await tap(find.byTooltip('多选'));
      await tap(find.byKey(const ValueKey(first)));
      await tap(find.text('移入其他系列…'));
      await selectDestination('移动所选卷册');
      expect(catalog.browseDocument(first)?.series.id, target.id);
      expect(catalog.browseDocument(second)?.series.id, source.id);

      await tap(find.byTooltip('作品资料'));
      await tap(find.text('合并系列…'));
      await selectDestination('确认合并');
      expect(catalog.browseDocument(second)?.series.id, target.id);
      expect(catalog.seriesSummaries.map((item) => item.series.id), [
        target.id,
      ]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

LibraryEntry _entry(Series series, DocumentId id, int number) => LibraryEntry(
  series: series,
  publication: Publication(
    id: PublicationId(id.value),
    seriesId: series.id,
    number: number,
    title: '第 $number 卷',
  ),
  document: Document(id: id, format: DocumentFormat.cbz, pageCount: 5),
);
