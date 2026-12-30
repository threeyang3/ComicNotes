import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/search/content_search_store.dart';
import 'package:comicnotes/features/translation/translation_dialog.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'editorial_fixture.dart';

void main() {
  testWidgets('OCR result opens its current page after a CBZ reorder', (
    tester,
  ) async {
    final fixture = EditorialFixture();
    addTearDown(fixture.close);
    final document = fixture.document;
    final id = document.pageAt(2).id.value;
    final target = ContentSearchHit(
      id: 'saved-hit',
      kind: ContentSearchKind.ocr,
      documentId: document.id.value,
      fingerprint: document.fingerprint,
      pageIndex: 1,
      pageId: id,
      unitKey: id,
      contentDigest: sha256.convert(await document.readPage(2)).toString(),
      title: '旧位置',
      snippet: '原文',
    );
    final launcher = ReaderLauncher(
      catalog: fixture.catalog,
      annotationStore: MemoryAnnotationStore(),
      openDocument: (_) async => document,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  launcher.open(context, editorialBook, targetContent: target),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final reader = tester.widget<ComicReaderScreen>(
      find.byType(ComicReaderScreen),
    );
    expect(reader.initialPage, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'modal OCR publishes searchable text and removes stale page bubbles',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final index = ContentSearchStore(
        sqlite3.openInMemory(),
        ownsDatabase: true,
      )..setEnabled(true);
      addTearDown(index.dispose);
      const ocr = MethodChannel('comicnotes/editorial');
      const translation = MethodChannel('comicnotes/translation');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() {
        messenger.setMockMethodCallHandler(ocr, null);
        messenger.setMockMethodCallHandler(translation, null);
      });
      messenger.setMockMethodCallHandler(ocr, (call) async {
        const info = {
          'version': 1,
          'engine': 'apple-vision',
          'revision': 3,
          'languages': ['ja-JP'],
        };
        if (call.method == 'capabilities') {
          return {
            ...info,
            'available': true,
            'cbzCopy': false,
            'onDevice': true,
          };
        }
        if (call.method != 'recognize') throw MissingPluginException();
        final args = call.arguments as Map;
        return {
          ...info,
          'requestId': args['requestId'],
          'coordinateSpace': 'normalized-top-left-displayed-page',
          'quarterTurns': args['quarterTurns'],
          'region': args['region'],
          'pixelWidth': 100,
          'pixelHeight': 200,
          'lines': [
            {
              'text': 'こんにちは',
              'box': [.2, .2, .6, .25],
              'confidence': .9,
            },
          ],
        };
      });
      messenger.setMockMethodCallHandler(translation, (call) async {
        final args = call.arguments as Map;
        return {
          'version': 1,
          'engine': NativeTranslation.engineId,
          'sourceLanguage': 'ja',
          'targetLanguage': 'zh-Hans',
          if (call.method == 'availability') ...{
            'status': 'installed',
            'message': 'ready',
          },
          if (call.method == 'translate') ...{
            'requestId': args['requestId'],
            'items': [
              for (final item in args['items'] as List)
                {'id': item['id'], 'text': '你好'},
            ],
          },
        };
      });
      final launcher = ReaderLauncher(
        catalog: fixture.catalog,
        annotationStore: MemoryAnnotationStore(),
        contentSearch: index,
        openDocument: (_) async => fixture.document,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => launcher.open(context, editorialBook),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final element in find.byType(Image).evaluate()) {
          await precacheImage((element.widget as Image).image, element);
        }
      });
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('翻译'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('翻译当前页（原始整页）'));
      await tester.pumpAndSettle();
      final dialog = find.byType(ReaderTranslationDialog);
      final session = tester.widget<ReaderTranslationDialog>(dialog).session;
      expect(session.entries.single.effectiveTranslation, '你好');
      int matches(String query) => index
          .search(
            query,
            validDocuments: {editorialBook.value: fixture.document.fingerprint},
          )
          .total;
      expect(matches('こんにちは'), 1);
      expect(matches('你好'), 0);
      Future<void> closeDialog() async {
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('关闭')),
        );
        await tester.pumpAndSettle();
      }

      final blockId = session.entries.single.block.id;
      await closeDialog();
      final bubble = find.byType(ReaderTranslationOverlay);
      expect(bubble, findsOneWidget);
      expect(
        tester
            .widget<ReaderTranslationOverlay>(bubble)
            .items
            .single
            .entry
            .translatedText,
        '你好',
      );
      await tester.longPress(
        find.byKey(ValueKey('translation-bubble-$blockId')),
      );
      await tester.pumpAndSettle();
      final reopened = tester.widget<ReaderTranslationDialog>(dialog).session;
      expect(reopened.ocrCacheHit, isTrue);
      reopened.editSource(reopened.entries.single.block.id, 'こんばんは');
      await tester.pumpAndSettle();
      expect(matches('こんばんは'), 1);
      expect(matches('こんにちは'), 0);
      await closeDialog();
      expect(bubble, findsNothing);
      await tester.tap(find.byKey(const ValueKey('reader-translation-reopen')));
      await tester.pumpAndSettle();
      final refreshed = tester.widget<ReaderTranslationDialog>(dialog).session;
      expect(refreshed.entries.single.translationIsStale, isFalse);
      refreshed.clearMachineCaches();
      await tester.pumpAndSettle();
      await closeDialog();
      expect(bubble, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
