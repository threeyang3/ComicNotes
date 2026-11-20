import 'dart:typed_data';

import 'package:comicnotes/features/covers/cover_crop_preview.dart';
import 'package:comicnotes/features/library/series_background_crop_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

final _frame = find.byKey(const ValueKey('series-background-crop-frame'));
final _preview = find.byKey(const ValueKey('series-background-crop-preview'));
final _open = find.text('编辑裁剪');
final _selection = find.byKey(const ValueKey('cover-crop-selection'));

void main() {
  testWidgets('drag, corner resize and reset use the original image geometry', (
    tester,
  ) async {
    const originalSize = Size(2001, 613);
    final bytes = _image(2001, 613);
    final results = <Rect?>[];
    await _mount(
      tester,
      loadOriginal: () async => bytes,
      aspectRatio: () => 1.5,
      onResult: results.add,
    );
    await tester.tap(_open);
    await _waitFor(tester, _frame);

    final frame = tester.widget<CoverCropPreview>(_frame);
    expect(frame.sourceSize, originalSize);
    expect(frame.image.width, 1600);
    final initial = frame.crop;
    expect(initial.height, 1);
    expect(initial.center, const Offset(.5, .5));
    _expectAspect(initial, originalSize, 1.5);

    await tester.drag(_selection, const Offset(65, 0));
    await tester.pump();
    final moved = tester.widget<CoverCropPreview>(_frame).crop;
    expect(moved.left, greaterThan(initial.left));
    expect(moved.height, initial.height);
    _expectAspect(moved, originalSize, 1.5);

    await tester.drag(
      find.byKey(const ValueKey('cover-crop-handle-true-true')),
      const Offset(45, 40),
    );
    await tester.pump();
    final resized = tester.widget<CoverCropPreview>(_frame).crop;
    expect(resized.width, lessThan(moved.width));
    expect(resized.right, closeTo(moved.right, 1e-9));
    expect(resized.bottom, closeTo(moved.bottom, 1e-9));
    _expectAspect(resized, originalSize, 1.5);

    await tester.tap(find.text('重置选区'));
    await tester.pump();
    expect(tester.widget<CoverCropPreview>(_frame).crop, initial);
    await tester.drag(_selection, const Offset(-55, 0));
    await tester.pump();
    final chosen = tester.widget<CoverCropPreview>(_frame).crop;
    expect(chosen.left, lessThan(initial.left));
    expect(results, isEmpty);

    await tester.tap(_preview);
    await tester.pumpAndSettle();
    expect(results, [chosen]);
    expect(_frame, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reopening keeps the selection and adapts to a resized viewport',
    (tester) async {
      const originalSize = Size(400, 200);
      const prior = Rect.fromLTWH(.12, .26, 4 / 9, .5);
      final bytes = _image(400, 200);
      var aspectRatio = 16 / 9;
      final results = <Rect?>[];
      await _mount(
        tester,
        loadOriginal: () async => bytes,
        aspectRatio: () => aspectRatio,
        initialCrop: prior,
        onResult: results.add,
      );
      await tester.tap(_open);
      await _waitFor(tester, _frame);
      expect(tester.widget<CoverCropPreview>(_frame).crop, prior);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(results, [null]);

      aspectRatio = 1.5;
      await tester.tap(_open);
      await _waitFor(tester, _frame);
      final adjusted = tester.widget<CoverCropPreview>(_frame).crop;
      expect(adjusted.center.dx, closeTo(prior.center.dx, 1e-9));
      expect(adjusted.center.dy, closeTo(prior.center.dy, 1e-9));
      expect(adjusted.height, closeTo(prior.height, 1e-9));
      expect(adjusted.left, greaterThan(prior.left));
      expect(adjusted.right, lessThan(prior.right));
      expect(adjusted.intersect(prior), adjusted);
      _expectAspect(adjusted, originalSize, aspectRatio);
      await tester.tap(_preview);
      await tester.pumpAndSettle();
      expect(results, [null, adjusted]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an unreadable source cannot return a crop and supports retry', (
    tester,
  ) async {
    final bytes = _image(600, 400);
    var tries = 0;
    final results = <Rect?>[];
    await _mount(
      tester,
      loadOriginal: () async => tries++ == 0 ? Uint8List(0) : bytes,
      aspectRatio: () => 16 / 9,
      onResult: results.add,
    );
    await tester.tap(_open);
    await _waitFor(tester, find.text('无法载入背景图片。'));
    expect(tester.widget<FilledButton>(_preview).onPressed, isNull);
    expect(results, isEmpty);

    await tester.tap(find.text('重新载入'));
    await _waitFor(tester, _frame);
    expect(tries, 2);
    expect(tester.widget<FilledButton>(_preview).onPressed, isNotNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(results, [null]);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _mount(
  WidgetTester tester, {
  required Future<Uint8List> Function() loadOriginal,
  required double Function() aspectRatio,
  required ValueChanged<Rect?> onResult,
  Rect? initialCrop,
}) async {
  tester.view.physicalSize = const Size(920, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.macOS),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                onResult(
                  await showSeriesBackgroundCropDialog(
                    context,
                    title: '示例',
                    loadOriginal: loadOriginal,
                    aspectRatio: aspectRatio(),
                    initialCrop: initialCrop,
                  ),
                );
              },
              child: const Text('编辑裁剪'),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  await tester.pump();
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 16));
      if (finder.evaluate().isNotEmpty) return;
    }
  });
  expect(finder, findsOneWidget);
  await tester.pumpAndSettle();
}

void _expectAspect(Rect crop, Size image, double aspectRatio) {
  expect(crop.left, greaterThanOrEqualTo(0));
  expect(crop.top, greaterThanOrEqualTo(0));
  expect(crop.right, lessThanOrEqualTo(1));
  expect(crop.bottom, lessThanOrEqualTo(1));
  expect(
    crop.width * image.width / (crop.height * image.height),
    closeTo(aspectRatio, 1e-9),
  );
}

Uint8List _image(int width, int height) =>
    img.encodePng(img.Image(width: width, height: height));
