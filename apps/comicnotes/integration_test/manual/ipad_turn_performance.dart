import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _revision = String.fromEnvironment('READER_PERF_REVISION');
const _baseline = bool.fromEnvironment('READER_TOUCH_BASELINE');
const _fixturePageCount = 12;
const _seededSessions = 500;
const _frame = Duration(milliseconds: 16);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'profile iPad touch turns with SQLite reading statistics',
    (tester) async {
      expect(Platform.isIOS, isTrue);
      expect(kProfileMode, isTrue);
      // The host can retrieve this report even when no test driver is attached.
      // It lives in the isolated benchmark app's temporary container.
      final report = File(
        '${Directory.systemTemp.path}/reader-ipad-profile.json',
      );
      final Map<String, Object?> result;
      try {
        result = await _measure(tester, binding);
      } catch (error, stack) {
        await report.writeAsString(
          jsonEncode({
            'revision': _revision,
            'error': '$error',
            'stack': '$stack',
          }),
          flush: true,
        );
        rethrow;
      }
      await report.writeAsString(jsonEncode(result), flush: true);
      if (!_baseline) {
        expect(result['sameSideTapsAccepted'], 3);
        expect(result['diagonalSwipesAccepted'], 1);
        expect(result['consecutiveSwipesAccepted'], 2);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<Map<String, Object?>> _measure(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding,
) async {
  final directory = await Directory.systemTemp.createTemp('manjian-turn-');
  addTearDown(() async => directory.delete(recursive: true));
  final database = sqlite3.open('${directory.path}/library.sqlite');
  final catalog = SqliteLibraryCatalog(database);
  addTearDown(catalog.close);
  final personalData = SqlitePersonalDataStore(database);
  addTearDown(personalData.dispose);
  final statistics = ReadingStatisticsStore(database, personalData);
  addTearDown(statistics.dispose);
  const document = DocumentId('profile-document');
  const publication = PublicationId('profile-publication');
  const series = SeriesId('profile-series');
  catalog.add(
    LibraryEntry(
      series: Series(id: series, title: 'Profile fixture'),
      publication: const Publication(
        id: publication,
        seriesId: series,
        title: 'Fixture volume',
      ),
      document: Document(
        id: document,
        format: DocumentFormat.cbz,
        pageCount: _fixturePageCount,
      ),
    ),
  );
  _seedStatistics(statistics);
  final cbz = await _writeFixture(directory);
  final preferences = ReaderPreferencesStore()
    ..setDefaults(const ReaderPreferences(direction: 'leftToRight'));
  final launcher = ReaderLauncher(
    catalog: catalog,
    annotationStore: MemoryAnnotationStore(),
    preferences: preferences,
    readingStatistics: statistics,
    openDocument: (id) async => CbzDocument.openSource(
      await LocalFileDataSource.open(cbz.path),
      id: id,
      pageMap: catalog.pagesForDocument(id),
    ),
  );
  Future<void>? reader;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await reader;
  });
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => reader = launcher.open(context, document),
            child: const Text('Open touch fixture'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open touch fixture'));
  final viewport = find.byKey(const ValueKey('reader-trackpad'));
  final slide = find.byKey(const ValueKey('reader-drag-page-slide'));
  await _waitForFrame(
    tester,
    'reader viewport',
    () => viewport.evaluate().length == 1,
  );
  await _waitForFrame(
    tester,
    'decoded initial page',
    () => tester
        .widgetList<RawImage>(
          find.descendant(of: viewport, matching: find.byType(RawImage)),
        )
        .any((image) => image.image != null),
  );
  await tester.pumpAndSettle(_frame);
  await _waitForFrame(
    tester,
    'the benchmark app to be active (lifecycle: ${binding.lifecycleState})',
    () => binding.lifecycleState == AppLifecycleState.resumed,
    timeout: const Duration(seconds: 15),
  );
  await tester.pump(const Duration(milliseconds: 300));
  final rect = tester.getRect(viewport);
  final readerContext = tester.element(viewport);
  final reducedMotion =
      MediaQuery.disableAnimationsOf(readerContext) ||
      binding.platformDispatcher.accessibilityFeatures.reduceMotion;
  final start = Offset(rect.left + rect.width * .80, rect.center.dy);
  final frames = <ui.FrameTiming>[];
  void record(List<ui.FrameTiming> batch) => frames.addAll(batch);
  binding.addTimingsCallback(record);
  addTearDown(() => binding.removeTimingsCallback(record));

  var writes = 0;
  final updates = database.updatesSync.listen((update) {
    if (update.tableName == 'reading_time_sessions') writes++;
  });
  addTearDown(updates.cancel);
  var timestamp = Duration.zero;
  Duration nextEvent() => timestamp += _frame;
  Future<TestGesture> down() async {
    final gesture = await tester.createGesture();
    await gesture.down(start, timeStamp: nextEvent());
    return gesture;
  }

  Future<void> swipe({bool diagonal = false}) async {
    final gesture = await down();
    if (diagonal) {
      await gesture.moveBy(const Offset(-24, 23), timeStamp: nextEvent());
      await tester.pump(_frame);
    }
    await gesture.moveBy(Offset(-rect.width * .49, 0), timeStamp: nextEvent());
    await tester.pump(_frame);
    await gesture.up(timeStamp: nextEvent());
  }

  int page() => catalog.browseDocument(document)?.progress?.pageIndex ?? 0;
  double? viewportPage() {
    final views = find.descendant(
      of: viewport,
      matching: find.byType(PageView),
    );
    for (final view in tester.widgetList<PageView>(views)) {
      final controller = view.controller;
      if (controller != null && controller.positions.length == 1) {
        return controller.page;
      }
    }
    return null;
  }

  final initialViewportPage = viewportPage();
  final motionStart = developer.Timeline.now;
  final gesture = await down();
  final moveStart = developer.Timeline.now;
  await gesture.moveBy(Offset(-rect.width * .18, 0), timeStamp: nextEvent());
  final firstMoveUs = await _waitForFrame(
    tester,
    'first moving preview',
    () => slide.evaluate().isNotEmpty || viewportPage() != initialViewportPage,
    start: moveStart,
    timeout: const Duration(milliseconds: 250),
    allowTimeout: true,
  );
  final firstMoveKind = firstMoveUs == null
      ? 'unobserved'
      : slide.evaluate().isNotEmpty
      ? 'slide'
      : 'page-view';
  await gesture.moveBy(Offset(-rect.width * .31, 0), timeStamp: nextEvent());
  await tester.pump(_frame);
  final releaseStart = developer.Timeline.now;
  await gesture.up(timeStamp: nextEvent());
  final settleUs = await _waitForFrame(
    tester,
    'page 2 to settle',
    () => slide.evaluate().isEmpty && page() == 1,
    start: releaseStart,
  );
  final motionEnd = developer.Timeline.now;

  final sequenceStart = developer.Timeline.now;
  final beforeTaps = page();
  for (var index = 0; index < 3; index++) {
    await (await down()).up(timeStamp: nextEvent());
    await tester.pump(_frame);
  }
  await tester.pumpAndSettle(_frame);
  final taps = page() - beforeTaps;
  final beforeDiagonal = page();
  await swipe(diagonal: true);
  await tester.pumpAndSettle(_frame);
  final diagonal = page() - beforeDiagonal;
  final beforeSwipes = page();
  await swipe();
  await tester.pump(_frame);
  await swipe();
  await tester.pumpAndSettle(_frame);
  final swipes = page() - beforeSwipes;
  final sequenceEnd = developer.Timeline.now;
  final writesBeforeClose = writes;
  navigator.currentState!.pop();
  await tester.pumpAndSettle(_frame);
  await reader;
  expect(writes, greaterThan(0), reason: 'Production checkpoint path ran');
  await Future<void>.delayed(const Duration(seconds: 1));

  Map<String, Object?> frameStats(int start, int end) {
    final samples = frames.where((timing) {
      final vsync = timing.timestampInMicroseconds(ui.FramePhase.vsyncStart);
      return vsync >= start && vsync <= end;
    }).toList();
    expect(samples, isNotEmpty, reason: 'The engine delivered Profile frames');
    const budgetUs = 16667;
    return {
      'frames': samples.length,
      'overBudgetUi': samples
          .where((frame) => frame.buildDuration.inMicroseconds > budgetUs)
          .length,
      'overBudgetRaster': samples
          .where((frame) => frame.rasterDuration.inMicroseconds > budgetUs)
          .length,
      'overBudgetSpan': samples
          .where((frame) => frame.totalSpan.inMicroseconds > budgetUs)
          .length,
    };
  }

  final result = <String, Object?>{
    'revision': _revision,
    'baseline': _baseline,
    'os': Platform.operatingSystemVersion,
    'viewport': [rect.width, rect.height],
    'dpr': tester.view.devicePixelRatio,
    'reducedMotion': reducedMotion,
    'seededSessions': _seededSessions,
    'firstMovingFrameUs': firstMoveUs,
    'firstMovingFrameKind': firstMoveKind,
    'releaseToStableUs': settleUs,
    'sameSideTapsAccepted': taps,
    'diagonalSwipesAccepted': diagonal,
    'consecutiveSwipesAccepted': swipes,
    'sessionWritesBeforeClose': writesBeforeClose,
    'sessionWritesWithClose': writes,
    'turnFrames': frameStats(motionStart, motionEnd),
    'sequenceFrames': frameStats(sequenceStart, sequenceEnd),
  };
  debugPrintSynchronously('READER_IPAD_PERF ${jsonEncode(result)}');
  return result;
}

Future<int?> _waitForFrame(
  WidgetTester tester,
  String label,
  bool Function() ready, {
  int? start,
  Duration timeout = const Duration(seconds: 5),
  bool allowTimeout = false,
}) async {
  final started = start ?? developer.Timeline.now;
  do {
    await tester.pump(_frame);
    if (ready()) return developer.Timeline.now - started;
  } while (developer.Timeline.now - started < timeout.inMicroseconds);
  if (allowTimeout) return null;
  throw StateError('Timed out waiting for $label');
}

void _seedStatistics(ReadingStatisticsStore statistics) {
  final date = DateTime(2026, 1, 1, 12);
  for (var index = 0; index < _seededSessions; index++) {
    statistics.save(
      ReadingTimeSession(
        id: generateUuidV4(),
        localDay: readingLocalDay(date),
        target: const ReadingActivityTarget(
          documentId: 'profile-document',
          publicationId: 'profile-publication',
          seriesId: 'profile-series',
          documentTitle: 'Fixture volume',
          seriesTitle: 'Profile fixture',
        ),
        startedAt: date,
        updatedAt: date.add(const Duration(seconds: 1)),
        elapsedMilliseconds: 1000,
      ),
    );
  }
}

Future<File> _writeFixture(Directory directory) async {
  final picture = img.Image(width: 1600, height: 2400);
  img.fill(picture, color: img.ColorRgb8(250, 249, 245));
  final jpgs = [
    for (final shade in [40, 100, 160])
      img.encodeJpg(
        img.fillRect(
          picture,
          x1: 190,
          y1: 290,
          x2: 1410,
          y2: 2110,
          color: img.ColorRgb8(shade, 90, 130),
        ),
      ),
  ];
  final archive = Archive();
  for (var index = 0; index < _fixturePageCount; index++) {
    final bytes = jpgs[index % jpgs.length];
    final name = index.toString().padLeft(2, '0');
    archive.addFile(ArchiveFile('$name.jpg', bytes.length, bytes));
  }
  return File(
    '${directory.path}/touch.cbz',
  ).writeAsBytes(ZipEncoder().encode(archive));
}
