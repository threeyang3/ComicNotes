import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'remote_fixture.dart';

void main() {
  testWidgets('temporary reading preserves history and waits for file close', (
    tester,
  ) async {
    final source = _SelectedFile(remoteArchive(count: 2));
    final catalog = MemoryLibraryCatalog();
    final preferences = ReaderPreferencesStore()..rememberLastRead('saved');
    final statistics = ReadingStatisticsStore();
    addTearDown(preferences.dispose);
    addTearDown(statistics.dispose);
    final launcher = ReaderLauncher(
      catalog: catalog,
      annotationStore: MemoryAnnotationStore(),
      openDocument: (_) async => throw StateError('Opened from the library'),
      preferences: preferences,
      readingStatistics: statistics,
    );
    BuildContext? home;
    bool shown = false, closed = false, receivedFrame = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            home = context;
            return Scaffold(
              body: TextButton(
                onPressed: () async {
                  await launcher.openTemporaryLocal(
                    context,
                    source.identifier,
                    openSource: () async => source,
                    onReaderShown: () => shown = true,
                  );
                  closed = true;
                },
                child: const Text('打开'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    final screen = find.byType(ComicReaderScreen);
    for (var frame = 0; frame < 120; frame++) {
      // Real image decoding can finish outside the widget clock.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      });
      await tester.pump(const Duration(milliseconds: 50));
      if (screen.evaluate().isNotEmpty &&
          find.byType(ReaderOpeningIndicator).evaluate().isEmpty) {
        receivedFrame = true;
        break;
      }
    }
    expect(shown, isTrue);
    expect(receivedFrame, isTrue);
    final reader = tester.widget<ComicReaderScreen>(screen);
    expect(reader.document.pageCount, 2);
    expect(reader.lookupOnly, isFalse);
    expect(reader.onContinueReading, isNull);
    expect(reader.onProgressChanged, isNull);
    expect(reader.onSaveAnnotation, isNull);
    expect(reader.onPreferencesChanged, isNull);
    expect(preferences.lastReadDocumentId, 'saved');
    expect(catalog.entries, isEmpty);
    expect(statistics.summary().total, 0);

    Navigator.of(home!).pop();
    await tester.pumpAndSettle();
    expect(screen, findsNothing);
    expect(source.closeCalls, 1);
    expect(closed, isFalse);
    source.allowClose.complete();
    await tester.pump();
    expect(closed, isTrue);
  });
}

final class _SelectedFile implements RandomAccessDataSource {
  _SelectedFile(this.bytes);

  final Uint8List bytes;
  final allowClose = Completer<void>();
  int closeCalls = 0;

  @override
  String get identifier => '/external/测试漫画.cbz';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async => bytes.length;

  @override
  Future<Uint8List> read(int offset, int maxLength) async =>
      Uint8List.sublistView(
        bytes,
        offset,
        math.min(bytes.length, offset + maxLength),
      );

  @override
  Future<void> close() {
    closeCalls++;
    return allowClose.future;
  }
}
