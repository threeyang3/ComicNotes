import 'package:comicnotes/features/library/series_backdrop.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_portrait_dock.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets('banner shows a next volume even without a page cursor', (
    tester,
  ) async {
    _viewport(tester, 960);
    final summary = _summary();
    final book = summary.documents.single;
    final next = LibraryEntry(
      series: book.series,
      publication: book.publication,
      document: book.document,
    );
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.dark(),
        home: Scaffold(
          body: SeriesDetailHeader(
            summary: summary,
            layout: SeriesReadingLayout.horizontal,
            readingActionLabel: '阅读下一卷',
            readingPositionLabel: '下一卷 · 第 3 卷 · 缺第 2 卷',
            readingTarget: next,
            onContinue: () => reads++,
          ),
        ),
      ),
    );
    final position = find.text('下一卷 · 第 3 卷 · 缺第 2 卷');
    expect(position.hitTestable(), findsOneWidget);
    expect(find.byType(CNProgressBar), findsNothing);
    await tester.tap(position);
    expect(reads, 1);
  });

  testWidgets(
    'narrow Japanese poster dock uses a single actionable note count at 2x',
    (tester) async {
      _viewport(tester, 320);
      final language = AppLocale.current;
      addTearDown(() => AppLocale.current = language);
      AppLocale.current = AppLanguage.ja;
      var reads = 0, notes = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: SeriesPortraitDock(
                primaryLabel: tr('阅读下一卷'),
                onPrimary: () => reads++,
                onNotes: () => notes++,
                onToggleWantToRead: () {},
                buildShelves: (_) => [],
                buildReadingMenu: (_) => [],
                buildArtworkMenu: (_) => [],
                noteCount: 12,
              ),
            ),
          ),
        ),
      );
      final note = find.byTooltip(tr('写感受或记笔记'));
      expect(note, findsOneWidget);
      expect(
        find.descendant(
          of: note,
          matching: find.text(trf('{count} 条', {'count': 12})),
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, '次の巻を読む'));
      await tester.tap(note);
      expect((reads, notes), (1, 1));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final dark in [false, true]) {
    for (final narrow in [false, true]) {
      testWidgets(
        'series wishlist stays manual and fits (dark=$dark, narrow=$narrow)',
        (tester) async {
          _viewport(tester, narrow ? 340 : 900);
          var wanted = false, toggles = 0, reads = 0;
          final summary = _summary();
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? CNTheme.dark() : CNTheme.light(),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: StatefulBuilder(
                    builder: (context, refresh) => SeriesDetailHeader(
                      summary: summary,
                      wantToRead: wanted,
                      onToggleWantToRead: () => refresh(() {
                        wanted = !wanted;
                        toggles++;
                      }),
                      onContinue: () => reads++,
                      buildShelfMenu: (_) => IconButton(
                        onPressed: () {},
                        icon: const Icon(Icons.create_new_folder_outlined),
                        tooltip: '收藏到书架',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final add = find.byTooltip('加入欲读清单');
          final resume = find.text('继续阅读');
          final position = find.textContaining(RegExp(r'(^| · )2 / 3$'));
          final title = seriesDetailTitle(summary.series.title);
          final original = find.text(summary.series.originalTitle!);
          expect(add.hitTestable(), findsOneWidget);
          expect(resume.hitTestable(), findsOneWidget);
          expect(position.hitTestable(), findsOneWidget);
          expect(
            tester.widget<Text>(position).semanticsLabel,
            endsWith('第 2 / 3 页'),
          );
          final primary = find.widgetWithText(FilledButton, '继续阅读');
          for (final action in [add, find.byTooltip('收藏到书架')]) {
            expect(
              tester.getCenter(action).dy,
              closeTo(tester.getCenter(primary).dy, 1),
            );
          }
          expect(
            find.descendant(
              of: find.widgetWithText(FilledButton, '继续阅读'),
              matching: position,
            ),
            findsNothing,
          );
          expect(
            tester.getTopLeft(position).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(primary).dy),
          );
          expect(
            tester.getTopLeft(original).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
          );
          expect(tester.takeException(), isNull);
          await tester.tap(add);
          await tester.pumpAndSettle();
          expect(wanted, isTrue);
          expect(toggles, 1);
          final remove = find.byTooltip('移出欲读清单');
          expect(remove.hitTestable(), findsOneWidget);
          await tester.tap(position);
          await tester.pumpAndSettle();
          expect(reads, 1);
          expect(wanted, isTrue);
          expect(
            toggles,
            1,
            reason: 'Continuing never changes the manual wishlist',
          );
          await tester.tap(remove);
          await tester.pumpAndSettle();
          expect(wanted, isFalse);
          expect(toggles, 2);
          expect(summary.documents.single.progress!.pageIndex, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets(
    'compact macOS wishlist button has a selected bookmark and manual action',
    (tester) async {
      _viewport(tester, 340);
      var toggles = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeriesDetailHeader(
                summary: _summary(),
                wantToRead: true,
                onToggleWantToRead: () => toggles++,
                onContinue: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.byTooltip('移出欲读清单');
      final buttonFinder = find.ancestor(
        of: action,
        matching: find.byType(IconButton),
      );
      final button = tester.widget<IconButton>(buttonFinder);
      expect(button.isSelected, isTrue);
      expect((button.icon as CNSystemSymbol).name, 'bookmark.fill');
      expect(tester.getSize(buttonFinder), const Size.square(38));
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      await tester.pump();
      expect(toggles, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

void _viewport(WidgetTester tester, double width) {
  tester.view.physicalSize = Size(width, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

SeriesSummary _summary() {
  final series = Series(
    id: const SeriesId('wishlist-series'),
    title: '欲读作品与较长的副标题',
    originalTitle: 'これは原題の長い作品タイトルです',
    author: '作品作者',
  );
  return summarizeSeries([
    LibraryEntry(
      series: series,
      publication: Publication(
        id: const PublicationId('volume'),
        seriesId: series.id,
        title: '第一卷',
      ),
      document: Document(
        id: const DocumentId('file'),
        format: DocumentFormat.cbz,
        pageCount: 3,
      ),
      progress: DocumentProgress(
        documentId: const DocumentId('file'),
        pageIndex: 1,
        updatedAt: DateTime.utc(2026),
      ),
    ),
  ]).single;
}
