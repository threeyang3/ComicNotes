import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final add = find.byTooltip('加入欲读清单');
          final resume = find.text('继续阅读');
          final position = find.textContaining('第 2 / 3 页');
          expect(add.hitTestable(), findsOneWidget);
          expect(resume.hitTestable(), findsOneWidget);
          expect(position.hitTestable(), findsOneWidget);
          expect(
            tester.getCenter(position).dy,
            closeTo(tester.getCenter(resume).dy, 1),
          );
          expect(find.text('加入欲读'), narrow ? findsNothing : findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(narrow ? add : find.text('加入欲读'));
          await tester.pumpAndSettle();
          expect(wanted, isTrue);
          expect(toggles, 1);
          expect(find.byTooltip('移出欲读清单').hitTestable(), findsOneWidget);
          expect(find.text('已在欲读'), narrow ? findsNothing : findsOneWidget);
          await tester.tap(find.text('继续阅读'));
          await tester.pumpAndSettle();
          expect(reads, 1);
          expect(wanted, isTrue);
          expect(
            toggles,
            1,
            reason: 'Continuing never changes the manual wishlist',
          );
          await tester.tap(
            narrow ? find.byTooltip('移出欲读清单') : find.text('已在欲读'),
          );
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
    'compact native wishlist button has a selected bookmark and manual action',
    (tester) async {
      _viewport(tester, 340);
      CNNativeGlass.available = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = false;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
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
      final view = tester.widget<AppKitView>(find.byType(AppKitView));
      final button =
          ((view.creationParams as Map)['items'] as List).single as Map;
      expect(button['label'], '移出欲读清单');
      expect(button['symbol'], 'bookmark');
      expect(button['selected'], isTrue);
      expect(tester.getSize(find.byType(AppKitView)), const Size(34, 34));
      view.onPlatformViewCreated!(831);
      await messenger.handlePlatformMessage(
        'comicnotes/native-glass/831',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('action', {'id': button['id']}),
        ),
        (_) {},
      );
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
