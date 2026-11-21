import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_page.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets(
    'library exposes statistics and independent series and volume reviews',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final statistics = ReadingStatisticsStore();
      final reviews = PersonalReviewStore(null);
      addTearDown(statistics.dispose);
      addTearDown(reviews.dispose);
      const seriesId = SeriesId('activity-series');
      const publicationId = PublicationId('activity-volume');
      await tester.pumpWidget(
        ComicNotesApp(
          readingStatistics: statistics,
          personalReviews: reviews,
          catalog: MemoryLibraryCatalog([
            LibraryEntry(
              series: Series(id: seriesId, title: '统计与评价作品'),
              publication: const Publication(
                id: publicationId,
                seriesId: seriesId,
                title: '测试第一卷',
                number: 1,
              ),
              document: Document(
                id: const DocumentId('activity-document'),
                format: DocumentFormat.cbz,
                pageCount: 3,
              ),
            ),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '阅读统计');
      await tester.pumpAndSettle();
      expect(find.byType(ReadingStatisticsPage), findsOneWidget);
      expect(find.text('今日'), findsOneWidget);
      final timeSummary = find
          .ancestor(of: find.text('今日'), matching: find.byType(Wrap))
          .first;
      expect(
        find.descendant(of: timeSummary, matching: find.text('累计')),
        findsOneWidget,
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ComicCover).first);
      await tester.pumpAndSettle();
      final activity = find.byKey(const ValueKey('series-personal-activity'));
      final readingTime = find.byKey(const ValueKey('series-reading-time'));
      expect(find.text('我的系列评价'), findsNothing);
      expect(find.text('记录缺漏、整理说明或待办。'), findsNothing);
      expect(find.byTooltip('添加备注'), findsOneWidget);
      expect(find.byTooltip('写评价'), findsOneWidget);
      expect(
        tester.getRect(activity).right,
        lessThan(tester.getTopLeft(find.text('卷册列表')).dx),
      );
      await tester.ensureVisible(readingTime);
      await tester.tap(readingTime);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ReadingStatisticsPage>(find.byType(ReadingStatisticsPage))
            .seriesId,
        seriesId.value,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('写评价'));
      await tester.tap(find.byTooltip('写评价'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '8.5');
      await tester.enterText(find.byType(TextFormField).last, '整部作品的评价');
      await tester.tap(find.text('保存评价'));
      await tester.pumpAndSettle();
      expect(reviews.get(ReviewTarget.series(seriesId))!.rating, 8.5);
      expect(reviews.get(ReviewTarget.publication(publicationId)), isNull);
      expect(
        find.descendant(of: activity, matching: find.text('整部作品的评价')),
        findsOneWidget,
      );
      final volume = find.byType(ListTile).last;
      await tester.ensureVisible(volume);
      await tester.longPress(volume);
      await tester.pumpAndSettle();
      await tester.tap(find.text('整理卷册…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('单本评价…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '7');
      await tester.enterText(find.byType(TextFormField).last, '只评价这一卷');
      await tester.tap(find.text('保存评价'));
      await tester.pumpAndSettle();
      expect(reviews.get(ReviewTarget.publication(publicationId))!.rating, 7);
      expect(reviews.get(ReviewTarget.series(seriesId))!.rating, 8.5);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
