import 'dart:async';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/reader_gutter.dart';
import 'package:comicnotes_reader/src/reader_image_geometry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'reader_fixture_images.dart';

void main() {
  const viewport = Size(1280, 900);
  const matte = [0xe9, 0xe9, 0xe7, 255];
  const ink = [45, 123, 201, 255];
  for (final (name, preferences) in [
    ('paged', const ReaderPreferences()),
    ('projected half-page', const ReaderPreferences(splitWide: true)),
    ('continuous', const ReaderPreferences(layout: 'continuous')),
  ]) {
    testWidgets(
      'translucent reader retains opaque $name image pixels',
      (tester) async {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previousAvailable = CNNativeGlass.available;
        final preferencesAllowGlass = CNNativeGlass.systemAllowsGlass;
        final previousAllowed = preferencesAllowGlass.value;
        CNNativeGlass.available = true;
        preferencesAllowGlass.value = true;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          (_) async => null,
        );
        addTearDown(() {
          CNNativeGlass.available = previousAvailable;
          preferencesAllowGlass.value = previousAllowed;
          messenger.setMockMethodCallHandler(
            SystemChannels.platform_views,
            null,
          );
        });

        try {
          final document = _AlphaDocument(wide: preferences.splitWide);
          await tester.runAsync(
            () => prepareReaderFixtureImages(
              [document.bytes],
              viewport,
              split: true,
              continuous: true,
            ),
          );
          final boundaryKey = GlobalKey();
          await tester.pumpWidget(
            MaterialApp(
              theme: CNTheme.light(),
              home: CNLiquidGlassScope(
                enabled: true,
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: ComicReaderScreen(
                    document: document,
                    preferences: preferences,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final paper = find.byType(ReaderPageMatte).first;
          final page = tester.widget<ReaderPageMatte>(paper);
          expect(page.color, const Color(0xffe9e9e7));
          final renderBox = page.imageKey.currentContext!.findRenderObject();
          final painter = renderBox is RenderCustomPaint
              ? renderBox.painter
              : null;
          if (preferences.splitWide) expect(painter, isA<ReaderCropPainter>());
          final bounds = ReaderImageGeometry.fromRenderObject(
            renderBox,
            crop: painter is ReaderCropPainter ? painter : null,
          )!.globalBounds;
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(boundaryKey),
          );
          final y = bounds.center.dy.clamp(125.0, 650.0);
          final points = <Offset>[
            Offset(bounds.left - 16, y),
            Offset(bounds.left + bounds.width * .25, y),
            Offset(bounds.left + bounds.width * .75, y),
          ];
          expect(bounds.contains(points[1]), isTrue, reason: '$bounds');
          final pixels = await _sample(tester, boundary, points);
          expect(pixels.first.last, lessThan(255));
          expect(pixels[1], matte);
          expect(pixels[2], ink);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'super resolution replaces only the painted pixels',
    (tester) async {
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const channel = MethodChannel('comicnotes/reader-super-resolution');
      final result = Completer<Uint8List?>();
      var installed = false;
      var requests = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      final document = _AlphaDocument(wide: false);
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'status':
            return installed ? 'ready' : 'missing';
          case 'install':
            installed = true;
          case 'upscale':
            expect(call.arguments, document.bytes);
            requests++;
            return result.future;
          case 'remove':
            installed = false;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.runAsync(
        () => prepareReaderFixtureImages([document.bytes], viewport),
      );
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: RepaintBoundary(
            key: boundaryKey,
            child: ComicReaderScreen(document: document),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paper = find.byType(ReaderPageMatte).first;
      ReaderPageMatte matte() => tester.widget<ReaderPageMatte>(paper);
      final imageKey = matte().imageKey;
      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      expect(requests, 0);
      await tester.tap(find.text('下载模型（约 2.2 MB）'));
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(matte().superResolvedImage, isNull);
      final box = imageKey.currentContext!.findRenderObject()! as RenderImage;
      final bounds = ReaderImageGeometry.fromRenderObject(box)!.globalBounds;
      final point = Offset(bounds.left + bounds.width * .75, bounds.center.dy);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      expect((await _sample(tester, boundary, [point])).single, ink);

      final decoded = img.Image(width: 80, height: 160);
      img.fill(decoded, color: img.ColorRgb8(210, 60, 40));
      await tester.runAsync(() async {
        result.complete(img.encodePng(decoded));
        for (var attempt = 0; attempt < 100; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          await tester.pump();
          if (matte().superResolvedImage != null) break;
        }
      });
      expect(matte().superResolvedImage?.width, 80);
      expect(matte().imageKey, same(imageKey));
      expect(box.image?.width, 40);
      expect(box.image?.height, 80);
      expect(ReaderImageGeometry.fromRenderObject(box)!.globalBounds, bounds);
      expect((await _sample(tester, boundary, [point])).single, [
        210,
        60,
        40,
        255,
      ]);

      await tester.tap(find.text('移除模型'));
      await tester.pumpAndSettle();
      expect(installed, isFalse);
      expect(matte().superResolvedImage, isNull);
      expect((await _sample(tester, boundary, [point])).single, ink);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Future<List<List<int>>> _sample(
  WidgetTester tester,
  RenderRepaintBoundary boundary,
  List<Offset> points,
) async => (await tester.runAsync(() async {
  final image = await boundary.toImage();
  try {
    final bytes = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!.buffer.asUint8List();
    return [
      for (final point in points.map(boundary.globalToLocal))
        bytes.sublist(
          (point.dy.floor() * image.width + point.dx.floor()) * 4,
          (point.dy.floor() * image.width + point.dx.floor()) * 4 + 4,
        ),
    ];
  } finally {
    image.dispose();
  }
}))!;

class _AlphaDocument extends ComicDocument {
  _AlphaDocument({required bool wide}) : bytes = _pageBytes(wide: wide);

  static Uint8List _pageBytes({required bool wide}) {
    final width = wide ? 160 : 40;
    final image = img.Image(width: width, height: 80, numChannels: 4);
    final stripe = wide ? width ~/ 2 : width;
    for (var x = 0; x < width; x++) {
      if (x % stripe < stripe ~/ 2) continue;
      for (var y = 0; y < image.height; y++) {
        image.setPixelRgba(x, y, 45, 123, 201, 255);
      }
    }
    return img.encodePng(image);
  }

  final Uint8List bytes;

  @override
  DocumentId get id => const DocumentId('alpha-page');

  @override
  String get fingerprint => 'alpha-page';

  @override
  List<ComicPage> get pages => const [
    ComicPage(
      id: PageId('alpha-page-0'),
      index: 0,
      name: '0.png',
      size: 0,
      locator: SourcePageLocator(
        entryName: '0.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 0,
        crc32: 0,
      ),
    ),
  ];

  @override
  List<DocumentPage> get documentPages => [];

  @override
  Future<Uint8List> readPage(int index) async => bytes;

  @override
  void close() {}
}
