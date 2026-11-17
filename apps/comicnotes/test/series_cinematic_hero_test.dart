import 'dart:io';

import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/library/series_cinematic_hero.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  for (final dark in [false, true]) {
    for (final width in [360.0, 1100.0]) {
      testWidgets(
        'cinematic details retain actions and fit large text ($dark, $width)',
        (tester) async {
          _viewport(tester, Size(width, 700));
          final summary = _summary();
          var reads = 0, wishes = 0, coverChanges = 0;
          await tester.pumpWidget(
            _host(
              dark: dark,
              scale: 1.5,
              child: Column(
                children: [
                  SeriesCinematicHero(
                    summary: summary,
                    onManageCover: () => coverChanges++,
                    header: SeriesDetailHeader(
                      summary: summary,
                      headlineSize: 38,
                      onContinue: () => reads++,
                      onToggleWantToRead: () => wishes++,
                    ),
                    synopsis: const Text(
                      '一段较长的作品简介，在窄窗口和大字号下应当自然换行，并让阅读和收藏操作保持可达。',
                    ),
                  ),
                  SeriesDetailCoverRail(
                    summary: summary,
                    compact: width < 720,
                    showCover: false,
                    relatedLinks: const Text('已有作品链接'),
                    activity: const Text('已有个人记录'),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(ComicCover), findsOneWidget);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(find.text('已有作品链接'), findsOneWidget);
          expect(find.text('已有个人记录'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byTooltip('系列封面'));
          expect(coverChanges, 1);
          final read = find.text('继续阅读');
          await tester.ensureVisible(read);
          await tester.pumpAndSettle();
          await tester.tap(read);
          expect(reads, 1);
          await tester.tap(find.byTooltip('加入欲读清单'));
          expect(wishes, 1);
          expect(summary.lastRead!.progress!.pageIndex, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets('a metadata-only series does not require a cover document', (
    tester,
  ) async {
    _viewport(tester, const Size(420, 600));
    final summary = SeriesSummary(
      series: Series(id: const SeriesId('empty'), title: '尚未登记文件的作品'),
      publications: const [],
      documents: const [],
    );
    await tester.pumpWidget(
      _host(
        child: Column(
          children: [
            SeriesCinematicHero(
              summary: summary,
              header: SeriesDetailHeader(summary: summary),
            ),
            SeriesDetailCoverRail(
              summary: summary,
              compact: true,
              showCover: false,
              activity: const Text('保留本机资料'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(summary.series.title), findsOneWidget);
    expect(find.text('保留本机资料'), findsOneWidget);
    expect(find.byType(ComicCover), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cache-only hero never opens a comic on a cache miss', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 700));
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-cinematic-cover-'),
    ))!;
    var opens = 0;
    final cache = CoverCache(
      directory: '${dir.path}/covers',
      openDocument: (_) async {
        opens++;
        throw StateError('A cache-only backdrop must not open the comic');
      },
    );
    addTearDown(() async {
      await cache.dispose();
      await dir.delete(recursive: true);
    });
    final summary = _summary();
    await tester.pumpWidget(
      _host(
        child: SeriesCinematicHero(
          summary: summary,
          covers: cache,
          cachedOnly: true,
          header: SeriesDetailHeader(summary: summary),
        ),
      ),
    );
    var resolved = false;
    cache
        .load(summary.documents.single.document, cachedOnly: true)
        .then((_) => resolved = true);
    await tester.runAsync(() async {
      for (var attempt = 0; attempt < 100 && !resolved; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(resolved, isTrue);
    expect(opens, 0);
    expect(find.byType(RawImage), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'cropped hero cover keeps the existing decode ceiling and cache',
    (tester) async {
      _viewport(tester, const Size(2400, 2600));
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-cinematic-decode-'),
      ))!;
      addTearDown(() async {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        await dir.delete(recursive: true);
      });
      final file = (await tester.runAsync(
        () => File(
          '${dir.path}/poster.png',
        ).writeAsBytes(img.encodePng(img.Image(width: 1200, height: 1800))),
      ))!;
      Widget cover({bool cropped = false}) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 2000,
            height: 2500,
            child: ComicCover(
              document: _summary().documents.single.document,
              title: '已有封面',
              seriesCover: file.uri,
              fit: cropped ? BoxFit.cover : BoxFit.contain,
              alignment: cropped ? Alignment.topCenter : null,
            ),
          ),
        ),
      );
      await tester.pumpWidget(cover());
      await _resolveImage(tester);
      var render = tester.renderObject<RenderImage>(find.byType(RawImage));
      final first = render.image!.clone();
      try {
        expect(render.fit, BoxFit.contain);
        expect([first.width, first.height], [1024, 1536]);
        await tester.pumpWidget(cover(cropped: true));
        await tester.pumpAndSettle();
        render = tester.renderObject<RenderImage>(find.byType(RawImage));
        expect(render.fit, BoxFit.cover);
        expect(render.alignment, Alignment.topCenter);
        expect(render.image!.isCloneOf(first), isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        first.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}

Widget _host({required Widget child, bool dark = false, double scale = 1}) =>
    MaterialApp(
      theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
        platform: TargetPlatform.macOS,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void _viewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

SeriesSummary _summary() {
  final series = Series(
    id: const SeriesId('cinematic-series'),
    title: '穿过长夜与山海之后我们仍将相遇：一部拥有较长标题的漫画作品',
    originalTitle: '夜と山海を越えて、また会いましょう',
    author: '保留完整作者姓名',
  );
  return summarizeSeries([
    LibraryEntry(
      series: series,
      publication: Publication(
        id: const PublicationId('cinematic-volume'),
        seriesId: series.id,
        title: '第一卷',
      ),
      document: Document(
        id: const DocumentId('cinematic-document'),
        format: DocumentFormat.cbz,
        pageCount: 3,
      ),
      progress: DocumentProgress(
        documentId: const DocumentId('cinematic-document'),
        pageIndex: 1,
        updatedAt: DateTime.utc(2026),
      ),
    ),
  ]).single;
}

Future<void> _resolveImage(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump();
      final image = find.byType(RawImage);
      if (image.evaluate().isNotEmpty &&
          tester.renderObject<RenderImage>(image).image != null) {
        return;
      }
    }
    fail('Bounded cover did not finish loading');
  });
}
