import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'reader_fixture_images.dart';

void main() {
  test('line enhancement defaults off and migrates boolean preferences', () {
    const stock = ReaderPreferences();
    expect(stock.lineEnhancement, ReaderLineEnhancement.off);
    expect(ReaderPreferences.fromJson({}).toJson(), stock.toJson());
    expect(
      ReaderPreferences.fromJson({'lineEnhancement': false}).toJson(),
      stock.toJson(),
    );
    final legacy = ReaderPreferences.fromJson({'lineEnhancement': true});
    expect(legacy.lineEnhancement, ReaderLineEnhancement.light);
    expect(legacy.toJson()['lineEnhancement'], 'light');
    expect(
      ReaderPreferences.fromJson({
        'lineEnhancement': 'unknown',
      }).lineEnhancement,
      ReaderLineEnhancement.off,
    );
  });

  test('line enhancement tiers survive serialization and preset changes', () {
    for (final mode in ReaderLineEnhancement.values) {
      final json = ReaderPreferences(lineEnhancement: mode).toJson();
      expect(json['lineEnhancement'], mode.name);
      final restored = ReaderPreferences.fromJson(json);
      expect(restored.lineEnhancement, mode);
      expect(
        restored
            .withAnnotationDisplay(ReaderAnnotationDisplay.outline)
            .lineEnhancement,
        mode,
      );
      for (final preset in ReaderPreset.values) {
        expect(preset.apply(restored).lineEnhancement, mode);
      }
    }
  });

  testWidgets('picture settings persist all three line enhancement tiers', (
    tester,
  ) async {
    const viewport = Size(1200, 900);
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    ReaderPreferences? saved;
    final choices = find.byKey(const ValueKey('reader-line-enhancement'));
    final panel = find.byKey(const ValueKey('reader-picture-panel'));
    final reader = find.byKey(const ValueKey('reader-trackpad'));
    Set<ReaderLineEnhancement> selected() => tester
        .widget<CNSegmentedButton<ReaderLineEnhancement>>(choices)
        .selected;
    Future<void> select(ReaderLineEnhancement mode) async {
      await tester.tap(
        find.descendant(of: choices, matching: find.text(mode.label)),
      );
      await tester.pumpAndSettle();
      expect(selected(), {mode});
      expect(saved!.lineEnhancement, mode);
    }

    Future<void> openReader(ReaderPreferences preferences) async {
      final document = _TestDocument();
      await tester.runAsync(
        () => prepareReaderFixtureImages([document.bytes], viewport),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            preferences: preferences,
            onPreferencesChanged: (value) => saved = value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final original = tester.element(reader);
      final fullWidth = tester.getSize(reader).width;
      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      expect(CNModalActivity.active.value, isFalse);
      expect(tester.element(reader), same(original));
      expect(tester.getSize(reader).width, lessThan(fullWidth));
      expect(tester.getRect(reader).right, tester.getRect(panel).left);
      await tester.ensureVisible(choices);
      await tester.pumpAndSettle();
    }

    await openReader(const ReaderPreferences());
    expect(selected(), {ReaderLineEnhancement.off});
    await select(ReaderLineEnhancement.light);
    await select(ReaderLineEnhancement.strong);
    final stored = ReaderPreferences.fromJson(saved!.toJson());
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    await openReader(stored);
    expect(selected(), {ReaderLineEnhancement.strong});
    final bounds = tester.getRect(reader);
    await select(ReaderLineEnhancement.off);
    expect(tester.getRect(reader), bounds);
    expect(panel, findsOneWidget);
    final choicesBounds = tester.getRect(choices);
    await tester.tapAt(bounds.center);
    await tester.pumpAndSettle();
    expect(find.byTooltip('画面'), findsNothing);
    expect(tester.getRect(choices), choicesBounds);
    expect(tester.getRect(reader), bounds);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(tester.getSize(reader).width, viewport.width);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('narrow picture dock leaves the page and tiers visible', (
    tester,
  ) async {
    const viewport = Size(480, 720);
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final document = _TestDocument();
    await tester.runAsync(
      () => prepareReaderFixtureImages([document.bytes], viewport),
    );
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();

    final picture = find.byTooltip('画面');
    final reader = find.byKey(const ValueKey('reader-trackpad'));
    final panel = find.byKey(const ValueKey('reader-picture-panel'));
    final original = tester.element(reader);
    await tester.tap(picture);
    await tester.pumpAndSettle();
    expect(tester.element(reader), same(original));
    expect(tester.getRect(reader).bottom, tester.getRect(panel).top);
    expect(find.text('较强').hitTestable(), findsOneWidget);
    expect(find.text('完成').hitTestable(), findsOneWidget);

    await tester.tap(picture);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(tester.element(reader), same(original));
    expect(tester.getSize(reader), viewport);
  });
}

class _TestDocument extends ComicDocument {
  final bytes = img.encodePng(img.Image(width: 20, height: 30));

  @override
  DocumentId get id => const DocumentId('line-enhancement-test');

  @override
  String get fingerprint => 'line-enhancement-test';

  @override
  List<ComicPage> get pages => const [
    ComicPage(
      id: PageId('page-1'),
      index: 0,
      size: 0,
      locator: SourcePageLocator(
        entryName: '1.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 0,
        crc32: 0,
      ),
    ),
  ];

  @override
  List<DocumentPage> get documentPages => const [];

  @override
  Future<Uint8List> readPage(int index) async => bytes;

  @override
  void close() {}
}
