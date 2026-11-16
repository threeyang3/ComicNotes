import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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

const surface = Size(1000, 720);
const revision = String.fromEnvironment('READER_PERF_REVISION');
const trials = int.fromEnvironment('READER_PERF_TRIALS', defaultValue: 3);
const pairedCache = bool.fromEnvironment('READER_PERF_PAIRED_CACHE');
const linkKibPerSecond = int.fromEnvironment(
  'READER_PERF_LINK_KIBPS',
  defaultValue: 2048,
);
const scenarios = String.fromEnvironment(
  'READER_PERF_SCENARIOS',
  defaultValue: 'local,latency,long,volumes',
);
const turnEffect = String.fromEnvironment(
  'READER_PERF_TURN_EFFECT',
  defaultValue: 'slide',
);

void main() {
  final binding = _ReaderPerformanceBinding();
  testWidgets(
    'measure the macOS reader raster path',
    (tester) async {
      expect(fixtures, isNotEmpty, reason: 'Set READER_PERF_FIXTURES.');
      expect(trials, greaterThan(0));
      expect(
        ReaderTurnEffect.values.map((value) => value.name),
        contains(turnEffect),
      );
      if (pairedCache) binding.resumeReading();
      await binding.setSurfaceSize(surface);
      final results = <Map<String, Object?>>[];
      final frameTimings = <ui.FrameTiming>[];
      void collectTimings(List<ui.FrameTiming> timings) =>
          frameTimings.addAll(timings);
      binding.addTimingsCallback(collectTimings);
      addTearDown(() => binding.removeTimingsCallback(collectTimings));
      for (final specification in scenarios.split(',')) {
        final settings = specification.split(':');
        final scenario = settings.first;
        final sweep = settings.length == 3 && scenario == 'remote-limited';
        expect(settings.length == 1 || sweep, isTrue);
        final fixtureName = sweep ? settings[1] : null;
        final rate = sweep ? int.parse(settings[2]) : linkKibPerSecond;
        expect([
          'local',
          'latency',
          'remote-cache',
          'remote-limited',
          'remote-limited-resume',
          'remote-pdf',
          'long',
          'volumes',
        ], contains(scenario));
        final remotePdf = scenario == 'remote-pdf';
        final resume = scenario == 'remote-limited-resume';
        final limited = scenario == 'remote-limited' || resume;
        final continuous = scenario == 'long' || resume;
        final remoteCache = scenario == 'remote-cache' || remotePdf || limited;
        final initialPage = resume ? 2 : 0;
        if (limited) {
          expect(rate, greaterThan(0));
        }
        final series = Series(
          id: SeriesId('series-$scenario'),
          title: scenario,
        );
        final ids = [
          DocumentId('perf-$scenario'),
          if (scenario == 'volumes') ...[
            const DocumentId('perf-volume2'),
            const DocumentId('perf-volume3'),
          ],
        ];
        final catalog = MemoryLibraryCatalog([
          for (final (index, id) in ids.indexed)
            LibraryEntry(
              series: series,
              publication: Publication(
                id: PublicationId('volume-${id.value}'),
                seriesId: series.id,
                title: '第 ${index + 1} 卷',
                number: index + 1,
                sortOrder: index + 1,
              ),
              document: Document(
                id: id,
                format: remotePdf ? DocumentFormat.pdf : DocumentFormat.cbz,
                pageCount: scenario == 'long' ? 4 : 12,
              ),
            ),
        ]);
        final preferences = ReaderPreferencesStore();
        preferences.setDefaults(
          ReaderPreferences(
            layout: continuous ? 'continuous' : 'horizontal',
            fit: continuous ? 'width' : 'page',
            turnEffect: turnEffect,
          ),
        );
        final boundary = GlobalKey();
        final layoutSize = ValueNotifier(surface);
        final documents = <_DocumentProbe>[];
        Completer<void>? nextGate;
        var breakNext = false;
        var gateNextPageOne = false;
        var clock = Stopwatch();
        final launcher = ReaderLauncher(
          catalog: catalog,
          annotationStore: MemoryAnnotationStore(),
          preferences: preferences,
          openDocument: (id) async {
            final openClock = clock;
            final index = ids.indexOf(id);
            final filename = breakNext
                ? 'broken'
                : fixtureName ??
                      (scenario == 'long'
                          ? 'long'
                          : switch (index) {
                              1 => 'volume2',
                              2 => 'volume3',
                              _ => 'hd',
                            });
            breakNext = false;
            final source = _ReadProbe(
              await LocalFileDataSource.open(
                remotePdf ? '$fixtures/pages.pdf' : '$fixtures/$filename.cbz',
              ),
              Duration(
                milliseconds: scenario == 'latency' || remoteCache ? 35 : 0,
              ),
              link: limited ? _SharedLink(rate * 1024) : null,
              clock: openClock,
            );
            final input = remoteCache
                ? CachedRandomAccessDataSource(source)
                : source;
            final pageMap = catalog.pagesForDocument(id);
            final ComicDocument document = remotePdf
                ? await PdfComicDocument.openRemote(
                    input,
                    id: id,
                    pageMap: pageMap,
                  )
                : await CbzDocument.openSource(input, id: id, pageMap: pageMap);
            final measured = _DocumentProbe(
              document,
              source,
              openClock: openClock,
              initialPage: initialPage,
              gate: nextGate,
              gatedPage: gateNextPageOne ? 1 : 0,
            );
            nextGate = null;
            gateNextPageOne = false;
            documents.add(measured);
            return limited
                ? LeasedDocument(
                    measured,
                    () {},
                    replicaKind: DocumentReplicaKind.remote,
                  )
                : measured;
          },
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              builder: (context, child) => ValueListenableBuilder(
                valueListenable: layoutSize,
                child: child,
                builder: (context, size, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(size: size),
                  child: child!,
                ),
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: TextButton(
                      onPressed: () => unawaited(
                        launcher.open(
                          context,
                          ids.first,
                          openingCancellation: pairedCache || limited
                              ? CancellationController()
                              : null,
                        ),
                      ),
                      child: const Text('Open performance fixture'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (var trial = 1; trial <= trials; trial++) {
          final cold = pairedCache && trial.isOdd;
          if (cold) {
            binding.imageCache.clear();
            binding.imageCache.clearLiveImages();
          }
          // Keep earlier session results and cache entries while resetting the
          // in-memory library's reading position for this repeat.
          for (final entry in catalog.entries) {
            final pages = catalog.pagesForDocument(entry.document.id);
            if (resume || (entry.progress != null && pages.isNotEmpty)) {
              catalog.updateProgress(
                DocumentProgress(
                  documentId: entry.document.id,
                  pageId: pages.isEmpty ? null : pages[initialPage].id,
                  pageIndex: initialPage,
                  updatedAt: DateTime.now(),
                ),
              );
            }
          }
          final physicalSize = tester.view.physicalSize;
          final codecStart = binding.codecRequests.length;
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
            final oldReadGate = scenario == 'volumes'
                ? Completer<void>()
                : null;
            nextGate = oldReadGate;
            gateNextPageOne = oldReadGate != null;
            clock = Stopwatch()..start();
            await tester.tap(find.text('Open performance fixture'));
            final first = await _visible(
              tester,
              boundary,
              colors[initialPage],
              clock,
            );
            final original = documents.last;
            final readsAtFirst = original.source.reads;
            final firstPageReadUs = original.firstPageReadUs;
            final bytesAtFirst = original.source.bytes;
            final wireBytesAtFirst = original.source.link?.deliveredBytes;
            final startsAtFirst = [
              for (final start in original.pageStarts)
                {'page': start.page, 'us': start.us},
            ];
            final codecsAtFirst = binding.codecRequests.length - codecStart;
            final readerContext = tester.element(
              find.byType(ComicReaderScreen),
            );
            final windowSize = MediaQuery.sizeOf(readerContext);
            final devicePixelRatio = MediaQuery.devicePixelRatioOf(
              readerContext,
            );
            if (!limited || sweep) await tester.pumpAndSettle();
            final actions = <Map<String, Object?>>[];
            final turnWindows =
                <({Map<String, Object?> action, int startUs, int endUs})>[];
            Completer<void>? closeGate;
            if (limited) {
              final target = initialPage + 1;
              final state = original.readState(target);
              clock = Stopwatch()..start();
              if (resume) {
                await tester.sendEventToBinding(
                  PointerScrollEvent(
                    position: tester.getCenter(
                      find.byKey(const ValueKey('reader-trackpad')),
                    ),
                    scrollDelta: const Offset(0, 1500),
                  ),
                );
              } else {
                await tester.tap(find.byTooltip('下一页'));
              }
              actions.add({
                'action': resume ? 'scroll' : 'turn',
                'target': target,
                'readStateAtAction': state,
                'rasterUs': await _visible(
                  tester,
                  boundary,
                  colors[target],
                  clock,
                ),
              });
            } else if (scenario == 'long') {
              for (final width in [
                1001.0,
                1002.0,
                1003.0,
                1004.0,
                1005.0,
                1006.0,
                1040.0,
              ]) {
                final before = binding.codecRequests.length;
                clock = Stopwatch()..start();
                layoutSize.value = Size(width, surface.height);
                await binding.setSurfaceSize(layoutSize.value);
                final elapsed = await _visible(
                  tester,
                  boundary,
                  colors[0],
                  clock,
                );
                await tester.pumpAndSettle();
                actions.add({
                  'action': 'resize',
                  'width': width,
                  'rasterUs': elapsed,
                  'codecStarts': binding.codecRequests.length - before,
                });
              }
              layoutSize.value = surface;
              await binding.setSurfaceSize(surface);
              await _visible(tester, boundary, colors[0], Stopwatch()..start());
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
              actions.add({
                'action': 'scroll',
                'rasterUs': await _visible(tester, boundary, colors[1], clock),
              });
              await tester.tap(find.byTooltip('阅读'));
              await tester.pumpAndSettle();
              clock = Stopwatch()..start();
              await tester.tap(find.text('水平翻页'));
              await tester.pump();
              await tester.tap(find.text('完成'));
              await tester.pumpAndSettle();
              await _waitUntil(
                tester,
                () => find.byType(PageView).evaluate().isNotEmpty,
                'horizontal layout',
              );
              await tester.tap(find.byTooltip('阅读'));
              await tester.pumpAndSettle();
              await tester.tap(find.text('连续滚动'));
              await tester.pump();
              await tester.tap(find.text('完成'));
              final elapsed = await _visible(
                tester,
                boundary,
                colors[1],
                clock,
                ready: () => find.byType(PageView).evaluate().isEmpty,
              );
              actions.add({'action': 'layoutRoundTrip', 'rasterUs': elapsed});
              clock = Stopwatch()..start();
              await tester.sendKeyEvent(
                LogicalKeyboardKey.equal,
                physicalKey: PhysicalKeyboardKey.equal,
              );
              actions.add({
                'action': 'zoom',
                'rasterUs': await _visible(
                  tester,
                  boundary,
                  colors[1],
                  clock,
                  ready: () =>
                      tester
                          .widget<InteractiveViewer>(
                            find.byType(InteractiveViewer),
                          )
                          .transformationController!
                          .value
                          .getMaxScaleOnAxis() >
                      1,
                ),
              });
            } else if (scenario == 'volumes') {
              await _waitUntil(
                tester,
                () => original.readStarts.contains(1),
                'old speculative read',
              );
              final targetGate = Completer<void>();
              nextGate = targetGate;
              clock = await _startSwitch(tester);
              await _waitUntil(
                tester,
                () =>
                    documents.length == 2 &&
                    documents.last.readStarts.contains(0),
                'target first page',
              );
              final before = original.readStarts.length;
              final codecsBefore = binding.codecRequests.length;
              oldReadGate!.complete();
              await Future<void>.delayed(const Duration(milliseconds: 180));
              final oldPageStarts = original.readStarts.skip(before).toList();
              targetGate.complete();
              final elapsed = await _visible(
                tester,
                boundary,
                colors[1],
                clock,
                document: ids[1],
              );
              actions.add({
                'action': 'switchWithControlledHold',
                'rasterUs': elapsed,
                'oldPageStartsWhileTargetHeld': oldPageStarts,
                'targetFirstPageReads': documents.last.readStarts
                    .where((page) => page == 0)
                    .length,
                'codecStartsAfterRelease':
                    binding.codecRequests.length - codecsBefore,
              });
              await _waitUntil(
                tester,
                () => original.source.closed,
                'old source close',
              );
              final current = documents.last;
              breakNext = true;
              clock = await _startSwitch(tester);
              await _waitUntil(
                tester,
                () => documents.length == 3 && documents.last.source.closed,
                'bad target close',
              );
              actions.add({
                'action': 'failedSwitch',
                'retainedRasterUs': await _visible(
                  tester,
                  boundary,
                  colors[1],
                  clock,
                  document: ids[1],
                ),
              });
              final cancelGate = Completer<void>();
              nextGate = cancelGate;
              clock = await _startSwitch(tester);
              await _waitUntil(
                tester,
                () =>
                    documents.length == 4 &&
                    documents.last.readStarts.contains(0),
                'canceled target first page',
              );
              await tester.tap(find.text('取消换卷'));
              cancelGate.complete();
              await _waitUntil(
                tester,
                () => documents.last.source.closed,
                'canceled source close',
              );
              actions.add({
                'action': 'canceledSwitch',
                'retainedRasterUs': await _visible(
                  tester,
                  boundary,
                  colors[1],
                  clock,
                  document: ids[1],
                ),
              });
              closeGate = Completer<void>();
              nextGate = closeGate;
              gateNextPageOne = true;
              final codecBeforeSwitch = binding.codecRequests.length;
              clock = await _startSwitch(tester);
              final finalElapsed = await _visible(
                tester,
                boundary,
                colors[2],
                clock,
                document: ids[2],
              );
              actions.add({
                'action': 'switch',
                'rasterUs': finalElapsed,
                'targetFirstPageReads': documents.last.readStarts
                    .where((page) => page == 0)
                    .length,
                'codecStarts': binding.codecRequests.length - codecBeforeSwitch,
              });
              await _waitUntil(
                tester,
                () => current.source.closed,
                'second volume source close',
              );
              await _waitUntil(
                tester,
                () => documents.last.readStarts.contains(1),
                'exit speculative read',
              );
            } else {
              for (final (tooltip, pages, revisit) in [
                ('下一页', [1, 2, 3, 4], false),
                if (pairedCache) ('上一页', [3, 2, 1, 0], true),
              ]) {
                for (final page in pages) {
                  final state = original.readState(page);
                  clock = Stopwatch()..start();
                  final codecBefore = binding.codecRequests.length;
                  final readsBefore = original.source.reads;
                  final startUs = developer.Timeline.now;
                  await tester.tap(find.byTooltip(tooltip));
                  final action = <String, Object?>{
                    'action': 'turn',
                    'target': page,
                    'revisit': revisit,
                    'readStateAtAction': state,
                    'rasterUs': await _visible(
                      tester,
                      boundary,
                      colors[page],
                      clock,
                    ),
                    'codecStarts': binding.codecRequests.length - codecBefore,
                    'rangeReads': original.source.reads - readsBefore,
                  };
                  turnWindows.add((
                    action: action,
                    startUs: startUs,
                    endUs: developer.Timeline.now,
                  ));
                  actions.add(action);
                }
              }
              final state = original.readState(11);
              clock = Stopwatch()..start();
              await tester.sendKeyEvent(
                LogicalKeyboardKey.end,
                physicalKey: PhysicalKeyboardKey.end,
              );
              actions.add({
                'action': 'jump',
                'target': 11,
                'readStateAtAction': state,
                'rasterUs': await _visible(tester, boundary, colors[5], clock),
              });
            }
            await tester.pumpAndSettle();
            final rssStable = ProcessInfo.currentRss;
            sample();
            final current = documents.last;
            final closeStartReads = current.source.reads;
            final closeStartPages = current.readStarts.length;
            final closeClock = Stopwatch()..start();
            await tester.pageBack();
            closeGate?.complete();
            await _waitUntil(
              tester,
              () => current.source.closed,
              'reader close',
            );
            final closeElapsed = closeClock.elapsedMicroseconds;
            await tester.pumpAndSettle();
            await Future<void>.delayed(const Duration(seconds: 1));
            for (final window in turnWindows) {
              final samples = <Map<String, int>>[];
              for (final frame in frameTimings) {
                final vsyncUs = frame.timestampInMicroseconds(
                  ui.FramePhase.vsyncStart,
                );
                if (vsyncUs < window.startUs || vsyncUs > window.endUs) {
                  continue;
                }
                samples.add({
                  'vsyncUs': vsyncUs,
                  'buildUs': frame.buildDuration.inMicroseconds,
                  'rasterUs': frame.rasterDuration.inMicroseconds,
                  'spanUs': frame.totalSpan.inMicroseconds,
                });
              }
              if (kProfileMode) {
                expect(samples, isNotEmpty, reason: 'Engine frames for turn');
              }
              window.action['frames'] = samples;
            }
            frameTimings.clear();
            final visited = documents.toList();
            final row = <String, Object?>{
              'scenario': scenario,
              'configuredTurnEffect': turnEffect,
              'trial': trial,
              'cacheState': pairedCache
                  ? (cold ? 'cold-image-cache' : 'warm-reopen')
                  : (trial == 1 ? 'first-open' : 'warm-reopen'),
              'windowWidth': windowSize.width,
              'windowHeight': windowSize.height,
              'devicePixelRatio': devicePixelRatio,
              'physicalViewWidth': physicalSize.width,
              'physicalViewHeight': physicalSize.height,
              'openIndexedUs': original.openedUs,
              'firstPageReadUs': firstPageReadUs,
              'firstRasterUs': first,
              'codecStartsAtFirst': codecsAtFirst,
              'actions': actions,
              'readsAtFirst': readsAtFirst,
              'bytesAtFirst': bytesAtFirst,
              if (limited) ...{
                'linkKibPerSecond': rate,
                if (sweep) 'fixture': fixtureName,
                'initialPage': initialPage,
                'wireBytesAtFirst': wireBytesAtFirst,
                'pageStartsAtFirst': startsAtFirst,
                'ranges': original.source.ranges,
              },
              'codecRequests': binding.codecRequests.skip(codecStart).toList(),
              'documents': visited
                  .map((document) => document.toJson())
                  .toList(),
              'afterCloseRangeReadStarts':
                  current.source.reads - closeStartReads,
              'afterClosePageReadStarts': current.readStarts
                  .skip(closeStartPages)
                  .toList(),
              'closeToSourceReleasedUs': closeElapsed,
              'rssBeforeBytes': rssBefore,
              'sampledPeakRssBytes': peak,
              'stableRssBytes': rssStable,
              'rssOneSecondAfterCloseBytes': ProcessInfo.currentRss,
              'imageCacheBytesAfterClose': binding.imageCache.currentSizeBytes,
              'liveImagesAfterClose': binding.imageCache.liveImageCount,
            };
            results.add(row);
            debugPrint('READER_PERF ${jsonEncode(row)}');
            expect(visited.every((doc) => doc.source.closes == 1), isTrue);
            expect(find.byType(ComicReaderScreen), findsNothing);
            documents.clear();
          } finally {
            sampler.cancel();
          }
        }
        await tester.pumpWidget(const SizedBox());
        layoutSize.dispose();
      }
      await File('$fixtures/reader-perf-results-$pid.json').writeAsString(
        jsonEncode({
          'revision': revision,
          'profile': kProfileMode,
          'os': Platform.operatingSystemVersion,
          'samples': results,
        }),
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<Stopwatch> _startSwitch(WidgetTester tester) async {
  await tester.tap(find.byTooltip('切换卷册'));
  await tester.pumpAndSettle();
  final clock = Stopwatch()..start();
  await tester.tap(find.textContaining(RegExp(r'^下一卷：')));
  return clock;
}

Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() ready,
  String label,
) async {
  final clock = Stopwatch()..start();
  while (!ready() && clock.elapsed < const Duration(seconds: 10)) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(ready(), isTrue, reason: 'Timed out waiting for $label');
}

class _ReaderPerformanceBinding extends IntegrationTestWidgetsFlutterBinding {
  final codecRequests = <Map<String, int?>>[];

  void resumeReading() =>
      handleAppLifecycleStateChanged(ui.AppLifecycleState.resumed);

  @override
  void handleAppLifecycleStateChanged(ui.AppLifecycleState state) {
    // Keep read-ahead comparable when the benchmark window loses focus.
    super.handleAppLifecycleStateChanged(
      pairedCache ? ui.AppLifecycleState.resumed : state,
    );
  }

  @override
  Future<ui.Codec> instantiateImageCodecWithSize(
    ui.ImmutableBuffer buffer, {
    ui.TargetImageSizeCallback? getTargetSize,
  }) => super.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final target =
          getTargetSize?.call(width, height) ?? const ui.TargetImageSize();
      codecRequests.add({
        'sourceWidth': width,
        'sourceHeight': height,
        'targetWidth': target.width,
        'targetHeight': target.height,
      });
      return target;
    },
  );
}

class _DocumentProbe extends ComicDocument implements ComicPresentation {
  _DocumentProbe(
    this.inner,
    this.source, {
    required Stopwatch openClock,
    required this.initialPage,
    required this.gate,
    required this.gatedPage,
  }) : _openClock = openClock,
       openedUs = openClock.elapsedMicroseconds;

  final ComicDocument inner;
  final _ReadProbe source;
  final Stopwatch _openClock;
  final int initialPage;
  final int openedUs;
  final Completer<void>? gate;
  final int gatedPage;
  final readStarts = <int>[];
  final pageStarts = <({int page, int us})>[];
  final completedPages = <int>{};
  int? firstPageReadUs;

  String readState(int index) => completedPages.contains(index)
      ? 'read-complete'
      : readStarts.contains(index)
      ? 'in-flight'
      : 'not-started';

  Map<String, Object?> toJson() => {
    'id': id.value,
    'pageReadStarts': readStarts,
    'rangeReadStarts': source.reads,
    'rangeBytes': source.bytes,
    'sourceCloses': source.closes,
  };

  @override
  DocumentId get id => inner.id;
  @override
  String get fingerprint => inner.fingerprint;
  @override
  List<ComicPage> get pages => inner.pages;
  @override
  List<DocumentPage> get documentPages => inner.documentPages;
  @override
  bool get rightToLeft => inner.prefersRightToLeft;
  @override
  Future<Uint8List> readCover() => inner.coverBytes();
  @override
  Future<Uint8List> readPage(int index) async {
    readStarts.add(index);
    if (source.link != null) {
      pageStarts.add((page: index, us: _openClock.elapsedMicroseconds));
    }
    if (index == gatedPage) await gate?.future;
    final bytes = await inner.readPage(index);
    if (index == initialPage) {
      firstPageReadUs ??= _openClock.elapsedMicroseconds;
    }
    completedPages.add(index);
    return bytes;
  }

  @override
  FutureOr<void> close() => inner.close();
}

Future<int> _visible(
  WidgetTester tester,
  GlobalKey boundary,
  (int, int, int) expected,
  Stopwatch clock, {
  DocumentId? document,
  bool Function()? ready,
}) async {
  final viewport = find.byKey(const ValueKey('reader-trackpad'));
  (int, int, int)? lastPixel;
  var sampleCount = 0;
  while (clock.elapsed < const Duration(seconds: 10)) {
    await tester.pump(const Duration(milliseconds: 16));
    if (viewport.evaluate().length != 1 || ready?.call() == false) continue;
    if (document != null &&
        tester
                .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
                .document
                .id !=
            document) {
      continue;
    }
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

/// Models a single bottleneck shared by in-flight responses. Small round-robin
/// writes let background reads compete for the same budget as the visible page.
class _SharedLink {
  _SharedLink(this.bytesPerSecond);

  final int bytesPerSecond;
  final _active = ListQueue<_Transfer>();
  final _clock = Stopwatch();
  Timer? _pump;
  int _fraction = 0;
  int deliveredBytes = 0;

  Future<void> send(int count, CancellationToken? cancellation) async {
    if (count == 0) return;
    cancellation?.throwIfCancelled();
    final transfer = _Transfer(count);
    _active.addLast(transfer);
    if (_pump == null) {
      _clock.start();
      _pump = Timer.periodic(const Duration(milliseconds: 8), (_) => _tick());
    }
    try {
      final done = transfer.done.future;
      await (cancellation?.wait(done) ?? done);
    } finally {
      _active.remove(transfer);
      _stopIfIdle();
    }
  }

  void _tick() {
    final tokens = _fraction + _clock.elapsedMicroseconds * bytesPerSecond;
    _clock.reset();
    var budget = tokens ~/ Duration.microsecondsPerSecond;
    _fraction = tokens % Duration.microsecondsPerSecond;
    while (budget > 0 && _active.isNotEmpty) {
      final transfer = _active.removeFirst();
      final bytes = math.min(math.min(budget, 16 * 1024), transfer.remaining);
      transfer.remaining -= bytes;
      deliveredBytes += bytes;
      budget -= bytes;
      if (transfer.remaining == 0) {
        transfer.done.complete();
      } else {
        _active.addLast(transfer);
      }
    }
    _stopIfIdle();
  }

  void _stopIfIdle() {
    if (_active.isNotEmpty) return;
    _pump?.cancel();
    _pump = null;
    _clock
      ..stop()
      ..reset();
    _fraction = 0;
  }
}

class _Transfer {
  _Transfer(this.remaining);
  int remaining;
  final done = Completer<void>();
}

class _ReadProbe implements CancellableRandomAccessDataSource {
  _ReadProbe(
    this.source,
    this.delay, {
    required this.link,
    required this.clock,
  });
  final LocalFileDataSource source;
  final Duration delay;
  final _SharedLink? link;
  final Stopwatch clock;
  final ranges = <Map<String, int>>[];
  int reads = 0;
  int bytes = 0;
  int closes = 0;
  bool get closed => closes != 0;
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
    final trace = link == null
        ? null
        : {
            'offset': offset,
            'length': maxLength,
            'startUs': clock.elapsedMicroseconds,
          };
    if (trace != null) ranges.add(trace);
    if (delay > Duration.zero) {
      final wait = Future<void>.delayed(delay);
      await (cancellation?.wait(wait) ?? wait);
    }
    final result = await source.readCancellable(
      offset,
      maxLength,
      cancellation: cancellation,
    );
    if (trace != null) {
      trace['readyUs'] = clock.elapsedMicroseconds;
      await link!.send(result.length, cancellation);
      trace['endUs'] = clock.elapsedMicroseconds;
    }
    bytes += result.length;
    return result;
  }

  @override
  Future<void> close() async {
    await source.close();
    closes++;
  }
}
