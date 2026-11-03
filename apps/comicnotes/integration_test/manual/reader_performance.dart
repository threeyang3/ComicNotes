import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const colors = [
  (200, 44, 44),
  (44, 200, 44),
  (44, 44, 200),
  (200, 160, 44),
  (44, 170, 200),
  (200, 44, 180),
];
// Run explicitly with a generated fixture directory. See the performance doc.
const fixtures = String.fromEnvironment('READER_PERF_FIXTURES');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'measure the macOS reader raster path',
    (tester) async {
      expect(fixtures, isNotEmpty, reason: 'Set READER_PERF_FIXTURES.');
      await tester.binding.setSurfaceSize(const Size(1000, 720));
      final results = <Map<String, Object?>>[];
      for (final scenario in ['local', 'latency', 'long']) {
        final id = DocumentId('perf-$scenario');
        final series = Series(
          id: SeriesId('series-$scenario'),
          title: scenario,
        );
        final catalog = MemoryLibraryCatalog([
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('volume-$scenario'),
              seriesId: series.id,
              title: scenario,
            ),
            document: Document(
              id: id,
              format: DocumentFormat.cbz,
              pageCount: scenario == 'long' ? 4 : 12,
            ),
          ),
        ]);
        final preferences = ReaderPreferencesStore();
        if (scenario == 'long') {
          preferences.setDefaults(
            const ReaderPreferences(layout: 'continuous', fit: 'width'),
          );
        }
        final boundary = GlobalKey();
        _ReadProbe? source;
        int? openedUs;
        var clock = Stopwatch();
        final launcher = ReaderLauncher(
          catalog: catalog,
          annotationStore: MemoryAnnotationStore(),
          preferences: preferences,
          openDocument: (id) async {
            source = _ReadProbe(
              await LocalFileDataSource.open(
                '$fixtures/${scenario == 'long' ? 'long' : 'hd'}.cbz',
              ),
              Duration(milliseconds: scenario == 'latency' ? 35 : 0),
            );
            final document = await CbzDocument.openSource(
              source!,
              id: id,
              pageMap: catalog.pagesForDocument(id),
            );
            openedUs = clock.elapsedMicroseconds;
            return document;
          },
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    return Center(
                      child: TextButton(
                        onPressed: () => unawaited(launcher.open(context, id)),
                        child: const Text('Open performance fixture'),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (var trial = 0; trial < (scenario == 'long' ? 2 : 3); trial++) {
          final prior = catalog.entries.single.progress;
          if (prior != null) {
            final pages = catalog.pagesForDocument(id);
            catalog.updateProgress(
              DocumentProgress(
                documentId: id,
                pageId: pages.first.id,
                pageIndex: 0,
                updatedAt: DateTime.now(),
              ),
            );
          }
          final rssBefore = ProcessInfo.currentRss;
          var peak = rssBefore;
          void sample() {
            final rss = ProcessInfo.currentRss;
            if (rss > peak) peak = rss;
          }

          final sampler = Timer.periodic(
            const Duration(milliseconds: 20),
            (_) => sample(),
          );
          try {
            clock = Stopwatch()..start();
            await tester.tap(find.text('Open performance fixture'));
            final first = await _visible(tester, boundary, colors[0], clock);
            final readsAtFirst = source!.reads;
            final bytesAtFirst = source!.bytes;
            final readerContext = tester.element(
              find.byType(ComicReaderScreen),
            );
            final windowSize = MediaQuery.sizeOf(readerContext);
            final devicePixelRatio = MediaQuery.devicePixelRatioOf(
              readerContext,
            );
            await tester.pumpAndSettle();
            final actionTimes = <int>[];
            if (scenario == 'long') {
              final center = tester.getCenter(
                find.byKey(const ValueKey('reader-trackpad')),
              );
              clock = Stopwatch()..start();
              await tester.sendEventToBinding(
                PointerScrollEvent(
                  position: center,
                  scrollDelta: const Offset(0, 3100),
                ),
              );
              actionTimes.add(
                await _visible(tester, boundary, colors[1], clock),
              );
            } else {
              for (var page = 1; page <= 5; page++) {
                clock = Stopwatch()..start();
                await tester.tap(find.byTooltip('下一页'));
                actionTimes.add(
                  await _visible(tester, boundary, colors[page], clock),
                );
              }
            }
            await tester.pumpAndSettle();
            final rssStable = ProcessInfo.currentRss;
            sample();
            final closeStartReads = source!.reads;
            await tester.pageBack();
            await tester.pumpAndSettle();
            await Future<void>.delayed(const Duration(seconds: 1));
            final row = <String, Object?>{
              'scenario': scenario,
              'trial': trial + 1,
              'windowWidth': windowSize.width,
              'windowHeight': windowSize.height,
              'devicePixelRatio': devicePixelRatio,
              'openIndexedUs': openedUs,
              'firstRasterUs': first,
              'actionRasterUs': actionTimes,
              'readsAtFirst': readsAtFirst,
              'bytesAtFirst': bytesAtFirst,
              'readsTotal': source!.reads,
              'bytesTotal': source!.bytes,
              'afterCloseReadStarts': source!.reads - closeStartReads,
              'sourceClosed': source!.closed,
              'rssBeforeBytes': rssBefore,
              'sampledPeakRssBytes': peak,
              'stableRssBytes': rssStable,
              'rssOneSecondAfterCloseBytes': ProcessInfo.currentRss,
              'imageCacheBytesAfterClose':
                  PaintingBinding.instance.imageCache.currentSizeBytes,
            };
            results.add(row);
            debugPrint('READER_PERF ${jsonEncode(row)}');
            expect(source!.closed, isTrue);
            expect(find.byType(ComicReaderScreen), findsNothing);
          } finally {
            sampler.cancel();
          }
        }
      }
      await File(
        '$fixtures/reader-perf-results-$pid.json',
      ).writeAsString(jsonEncode(results));
      await tester.pumpWidget(const SizedBox());
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<int> _visible(
  WidgetTester tester,
  GlobalKey boundary,
  (int, int, int) expected,
  Stopwatch clock,
) async {
  final viewport = find.byKey(const ValueKey('reader-trackpad'));
  (int, int, int)? lastPixel;
  var sampleCount = 0;
  while (clock.elapsed < const Duration(seconds: 10)) {
    await tester.pump(const Duration(milliseconds: 16));
    if (viewport.evaluate().length != 1) continue;
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final center = render.globalToLocal(tester.getCenter(viewport));
    const scale = .125;
    final image = await render.toImage(pixelRatio: scale);
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final x = (center.dx * scale).round();
      final y = (center.dy * scale).round();
      final i = 4 * (image.width * y + x);
      sampleCount++;
      lastPixel = (
        bytes.getUint8(i),
        bytes.getUint8(i + 1),
        bytes.getUint8(i + 2),
      );
      if ((bytes.getUint8(i) - expected.$1).abs() < 15 &&
          (bytes.getUint8(i + 1) - expected.$2).abs() < 15 &&
          (bytes.getUint8(i + 2) - expected.$3).abs() < 15) {
        return clock.elapsedMicroseconds;
      }
    } finally {
      image.dispose();
    }
  }
  throw StateError(
    'Expected $expected not rasterized. samples=$sampleCount lastPixel=$lastPixel texts=${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
  );
}

class _ReadProbe implements CancellableRandomAccessDataSource {
  _ReadProbe(this.source, this.delay);
  final LocalFileDataSource source;
  final Duration delay;
  int reads = 0;
  int bytes = 0;
  bool closed = false;
  @override
  String get identifier => source.identifier;
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() => source.length();
  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);
  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    reads++;
    if (delay > Duration.zero) {
      final wait = Future<void>.delayed(delay);
      await (cancellation?.wait(wait) ?? wait);
    }
    final result = await source.readCancellable(
      offset,
      maxLength,
      cancellation: cancellation,
    );
    bytes += result.length;
    return result;
  }

  @override
  Future<void> close() async {
    await source.close();
    closed = true;
  }
}
