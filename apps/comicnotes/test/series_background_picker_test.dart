import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/covers/cover_crop_preview.dart';
import 'package:comicnotes/features/library/series_background_picker.dart';
import 'package:comicnotes/features/library/series_background_selection.dart';
import 'package:comicnotes/features/library/series_background_artwork.dart';
import 'package:comicnotes/features/library/series_background_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

const _series = SeriesId('background-picker-series');

void main() {
  testWidgets('crop selection is independent and survives reopening', (
    tester,
  ) async {
    final data = await _workspace(tester);
    final old = (await tester.runAsync(
      () => data.store.importBytes(_series, _landscape()),
    ))!;
    final image = img.Image(width: 400, height: 600);
    img.fillRect(
      image,
      x1: 0,
      y1: 0,
      x2: 399,
      y2: 199,
      color: img.ColorRgb8(255, 0, 0),
    );
    img.fillRect(
      image,
      x1: 0,
      y1: 200,
      x2: 399,
      y2: 599,
      color: img.ColorRgb8(0, 0, 255),
    );
    final sourceBytes = img.encodePng(image);
    final cover = (await tester.runAsync(
      () => File(
        p.join(data.directory.path, 'cover.png'),
      ).writeAsBytes(sourceBytes),
    ))!;
    SeriesBackgroundChoice? result;
    await _open(
      tester,
      data.store,
      current: old,
      loadCover: cover.readAsBytes,
      pick: () async => null,
      onResult: (value) => result = value,
    );
    final saveCrop = find.byKey(const ValueKey('cover-crop-save'));
    bool canSaveCrop() =>
        saveCrop.evaluate().isNotEmpty &&
        tester.widget<FilledButton>(saveCrop).onPressed != null;

    await _tap(tester, '裁剪封面…');
    await _wait(tester, canSaveCrop, settle: false);
    expect(find.text('比例：16:9'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(await tester.runAsync(() => data.store.load(_series)), old);

    await _tap(tester, '裁剪封面…');
    await _wait(tester, canSaveCrop, settle: false);
    await tester.drag(
      find.byKey(const ValueKey('cover-crop-selection')),
      const Offset(0, -110),
    );
    await tester.pump();
    await tester.tap(saveCrop);
    await _wait(tester, () => result != null);
    final saved = result!.uri!;
    expect(saved, isNot(old));
    expect(saved, isNot(cover.uri));
    expect(await tester.runAsync(() => data.store.load(_series)), saved);
    await tester.runAsync(() async {
      final reopened = SeriesBackgroundStore(data.directory);
      try {
        expect(await reopened.load(_series), saved);
        final cropped = img.decodePng(await File.fromUri(saved).readAsBytes())!;
        expect(cropped.width / cropped.height, closeTo(16 / 9, .01));
        final center = cropped.getPixel(
          cropped.width ~/ 2,
          cropped.height ~/ 2,
        );
        expect(center.r, greaterThan(center.b));
        expect(await cover.readAsBytes(), sourceBytes);
      } finally {
        await reopened.dispose();
      }
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cancelling file selection and closing preserve the saved background',
    (tester) async {
      final data = await _workspace(tester);
      final old = (await tester.runAsync(
        () => data.store.importBytes(_series, _landscape()),
      ))!;
      var completed = false;
      SeriesBackgroundChoice? result;
      await _open(
        tester,
        data.store,
        current: old,
        pick: () async => null,
        onResult: (value) {
          completed = true;
          result = value;
        },
      );
      await _tap(tester, '选取图片…');
      await _wait(tester, () => _button(tester, '选取图片…').onPressed != null);
      expect(completed, isFalse);
      expect(await tester.runAsync(() => data.store.load(_series)), old);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(result, isNull);
      expect(await tester.runAsync(() => data.store.load(_series)), old);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reset returns an explicit automatic choice after durable removal',
    (tester) async {
      final data = await _workspace(tester);
      final old = (await tester.runAsync(
        () => data.store.importBytes(_series, _landscape()),
      ))!;
      var completed = false;
      SeriesBackgroundChoice? result;
      await _open(
        tester,
        data.store,
        current: old,
        pick: () async => null,
        onResult: (value) {
          completed = true;
          result = value;
        },
      );
      await tester.tap(find.text('恢复自动'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => data.store.load(_series)), old);
      await tester.tap(find.text('应用背景'));
      await _wait(tester, () => completed);
      expect(result, isNotNull);
      expect(result!.uri, isNull);
      expect(await tester.runAsync(() => data.store.load(_series)), isNull);
      expect(await tester.runAsync(() => File.fromUri(old).exists()), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a selected landscape image is stored without changing its aspect ratio',
    (tester) async {
      final data = await _workspace(tester);
      final file = (await tester.runAsync(
        () => File(
          p.join(data.directory.path, 'wide.png'),
        ).writeAsBytes(_landscape(width: 2400, height: 1200)),
      ))!;
      var completed = false;
      SeriesBackgroundChoice? result;
      await _open(
        tester,
        data.store,
        pick: () async => XFile(file.path),
        onResult: (value) {
          completed = true;
          result = value;
        },
      );
      expect(find.text('恢复自动'), findsNothing);
      await _tap(tester, '选取图片…');
      await _wait(tester, () => _button(tester, '应用背景').onPressed != null);
      expect(completed, isFalse);
      expect(await tester.runAsync(() => data.store.load(_series)), isNull);
      await tester.tap(find.text('应用背景'));
      await _wait(tester, () => completed);
      final uri = result!.uri!;
      expect(await tester.runAsync(() => data.store.load(_series)), uri);
      final saved = (await tester.runAsync(
        () async => img.decodePng(await File.fromUri(uri).readAsBytes()),
      ))!;
      expect([saved.width, saved.height], [1600, 800]);
      expect(await tester.runAsync(file.exists), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'validation failure leaves the old image and dialog available for retry',
    (tester) async {
      final data = await _workspace(tester);
      final old = (await tester.runAsync(
        () => data.store.importBytes(_series, _landscape()),
      ))!;
      final oversized = File(p.join(data.directory.path, 'too-large.png'));
      await tester.runAsync(() async {
        final handle = await oversized.open(mode: FileMode.write);
        try {
          await handle.truncate(SeriesBackgroundStore.maxInputBytes + 1);
        } finally {
          await handle.close();
        }
      });
      final replacement = (await tester.runAsync(
        () => File(
          p.join(data.directory.path, 'replacement.png'),
        ).writeAsBytes(_landscape()),
      ))!;
      var attempts = 0;
      var completed = false;
      SeriesBackgroundChoice? result;
      await _open(
        tester,
        data.store,
        current: old,
        pick: () async =>
            XFile(attempts++ == 0 ? oversized.path : replacement.path),
        onResult: (value) {
          completed = true;
          result = value;
        },
      );
      await _tap(tester, '选取图片…');
      await _wait(
        tester,
        () => find.text('请选取不超过 40 MB 的背景图片').evaluate().isNotEmpty,
      );
      expect(completed, isFalse);
      expect(await tester.runAsync(() => data.store.load(_series)), old);
      expect(
        find.byKey(const ValueKey('series-background-preview')),
        findsOneWidget,
      );
      await _tap(tester, '选取图片…');
      await _wait(tester, () => _button(tester, '应用背景').onPressed != null);
      expect(await tester.runAsync(() => data.store.load(_series)), old);
      await tester.tap(find.text('应用背景'));
      await _wait(tester, () => completed);
      expect(result!.uri, isNot(old));
      expect(
        await tester.runAsync(() => data.store.load(_series)),
        result!.uri,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing a decoded draft preserves the previous saved image', (
    tester,
  ) async {
    final data = await _workspace(tester);
    final old = (await tester.runAsync(
      () => data.store.importBytes(_series, _landscape()),
    ))!;
    final replacement = (await tester.runAsync(
      () => File(
        p.join(data.directory.path, 'draft.png'),
      ).writeAsBytes(_landscape(width: 480, height: 120)),
    ))!;
    SeriesBackgroundChoice? result;
    await _open(
      tester,
      data.store,
      current: old,
      pick: () async => XFile(replacement.path),
      onResult: (value) => result = value,
    );
    await _tap(tester, '选取图片…');
    await _wait(tester, () => _button(tester, '应用背景').onPressed != null);
    final draft = tester.widget<SeriesBackgroundArtwork>(
      find.byType(SeriesBackgroundArtwork),
    );
    expect(draft.bytes, isNotNull);
    expect(draft.settings.fit, SeriesBackgroundFit.contain);
    expect(await tester.runAsync(() => data.store.load(_series)), old);
    await _tap(tester, '关闭');
    expect(result, isNull);
    expect(await tester.runAsync(() => data.store.load(_series)), old);
    expect(await tester.runAsync(() => File.fromUri(old).exists()), isTrue);
    expect(await tester.runAsync(replacement.exists), isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final (label, mode) in [
    ('柔和渐变', SeriesBackgroundMode.gradient),
    ('模糊底图', SeriesBackgroundMode.blurredCover),
  ]) {
    testWidgets('$label is saved only on apply without an image asset', (
      tester,
    ) async {
      final data = await _workspace(tester);
      final old = (await tester.runAsync(
        () => data.store.importBytes(_series, _landscape()),
      ))!;
      var completed = false;
      SeriesBackgroundChoice? result;
      await _open(
        tester,
        data.store,
        current: old,
        pick: () async => null,
        onResult: (value) {
          completed = true;
          result = value;
        },
      );
      await _tap(tester, label);
      expect(await tester.runAsync(() => data.store.load(_series)), old);
      expect(find.byType(SeriesBackgroundArtwork), findsNothing);
      await _tap(tester, '应用背景');
      await _wait(tester, () => completed);
      expect(result!.selection.mode, mode);
      expect(result!.uri, isNull);
      final reloaded = await tester.runAsync(
        () => data.store.loadSelection(_series),
      );
      expect(reloaded, result!.selection);
      expect(await tester.runAsync(() => File.fromUri(old).exists()), isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('framing changes keep image bytes and source attribution', (
    tester,
  ) async {
    final data = await _workspace(tester);
    final source = SeriesBackgroundSource(
      provider: 'Kitsu',
      title: '山海来信',
      itemId: '123',
      pageUri: Uri.parse('https://kitsu.app/manga/123'),
    );
    final old = (await tester.runAsync(
      () => data.store.importBytes(_series, _landscape(), source: source),
    ))!;
    final initial = (await tester.runAsync(
      () => data.store.loadSelection(_series),
    ))!;
    final originalBytes = await tester.runAsync(File.fromUri(old).readAsBytes);
    var completed = false;
    SeriesBackgroundChoice? result;
    await _open(
      tester,
      data.store,
      selection: initial,
      pick: () async => null,
      onResult: (value) {
        completed = true;
        result = value;
      },
    );
    await _tap(tester, '完整横幅');
    await _tap(tester, '调整画面位置');
    await tester.ensureVisible(find.byKey(const ValueKey('水平位置')));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const ValueKey('水平位置')), const Offset(80, 0));
    await tester.pumpAndSettle();
    final focalX = tester
        .widget<Slider>(find.byKey(const ValueKey('水平位置')))
        .value;
    expect(focalX, greaterThan(0));
    final vertical = find.byKey(const ValueKey('垂直位置'));
    expect(tester.widget<Slider>(vertical).value, initial.settings.focalY);
    await tester.ensureVisible(vertical);
    await tester.pumpAndSettle();
    await tester.drag(vertical, const Offset(54, 0));
    await tester.pumpAndSettle();
    final focalY = tester.widget<Slider>(vertical).value;
    expect(focalY, greaterThan(initial.settings.focalY));
    await _tap(tester, '完整横幅');
    await _tap(tester, '铺满裁切');
    await _tap(tester, '完整横幅');
    expect(tester.widget<Slider>(vertical).value, focalY);
    expect(
      await tester.runAsync(() => data.store.loadSelection(_series)),
      initial,
    );
    await _tap(tester, '应用背景');
    await _wait(tester, () => completed);
    expect(result!.uri, old);
    expect(result!.selection.source, source);
    expect(result!.selection.settings.fit, SeriesBackgroundFit.contain);
    expect(result!.selection.settings.focalX, focalX);
    expect(result!.selection.settings.focalY, focalY);
    expect(await tester.runAsync(File.fromUri(old).readAsBytes), originalBytes);
    expect(
      await tester.runAsync(() => data.store.loadSelection(_series)),
      result!.selection,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('overview preview receives unsaved bytes and mode changes', (
    tester,
  ) async {
    final data = await _workspace(tester);
    final image = (await tester.runAsync(
      () => File(
        p.join(data.directory.path, 'preview.png'),
      ).writeAsBytes(_landscape()),
    ))!;
    SeriesBackgroundSelection? preview;
    Uint8List? bytes;
    await _open(
      tester,
      data.store,
      pick: () async => XFile(image.path),
      previewBuilder: (_, selection, imageBytes) {
        preview = selection;
        bytes = imageBytes;
        return const SizedBox(
          width: 1200,
          height: 450,
          child: ColoredBox(color: Colors.blue),
        );
      },
      onResult: (_) {},
    );
    expect(preview!.mode, SeriesBackgroundMode.automatic);
    expect(bytes, isNull);
    expect(find.text('阅读首页效果预览 · 按比例缩小'), findsOneWidget);
    final bounds = tester.getSize(
      find.byKey(const ValueKey('series-background-preview')),
    );
    expect(bounds.height, lessThanOrEqualTo(320));
    expect(bounds.width / bounds.height, closeTo(1200 / 450, .001));
    await _tap(tester, '选取图片…');
    await _wait(tester, () => _button(tester, '应用背景').onPressed != null);
    expect(preview!.mode, SeriesBackgroundMode.image);
    expect(preview!.uri, isNull);
    expect(bytes, isNotNull);
    await _tap(tester, '模糊底图');
    expect(preview!.mode, SeriesBackgroundMode.blurredCover);
    expect(bytes, isNull);
    await _tap(tester, '柔和渐变');
    expect(preview!.mode, SeriesBackgroundMode.gradient);
    expect(bytes, isNull);
    await _tap(tester, '关闭');
    expect(await tester.runAsync(() => data.store.load(_series)), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('background zoom previews immediately and saves only on apply', (
    tester,
  ) async {
    final data = await _workspace(tester);
    final uri = (await tester.runAsync(
      () => data.store.importBytes(
        _series,
        _landscape(),
        settings: const SeriesBackgroundSettings(
          fit: SeriesBackgroundFit.contain,
          focalY: -1,
        ),
      ),
    ))!;
    Future<SeriesBackgroundSelection> readSaved() async =>
        (await tester.runAsync(() => data.store.loadSelection(_series)))!;
    final initial = await readSaved();
    var preview = initial;
    SeriesBackgroundChoice? result;
    Future<void> open(SeriesBackgroundSelection current) => _open(
      tester,
      data.store,
      selection: current,
      pick: () async => null,
      previewBuilder: (_, selection, _) {
        preview = selection;
        return const SizedBox(width: 1200, height: 800);
      },
      onResult: (choice) => result = choice,
    );
    final zoom = find.byKey(const ValueKey('series-background-zoom'));
    Future<int> enlarge() async {
      await tester.ensureVisible(zoom);
      await tester.pumpAndSettle();
      await tester.drag(zoom, const Offset(35, 0));
      await tester.pumpAndSettle();
      final amount = tester.widget<Slider>(zoom).value.round();
      expect(amount, inInclusiveRange(101, 130));
      expect(preview.settings.zoomPercent, amount);
      expect(preview.settings.focalY, -1);
      expect(await readSaved(), initial);
      return amount;
    }

    await open(initial);
    expect(tester.widget<Slider>(zoom).value, 100);
    await enlarge();
    await _tap(tester, '关闭');
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(await readSaved(), initial);

    await open(initial);
    expect(tester.widget<Slider>(zoom).value, 100);
    final amount = await enlarge();
    await _tap(tester, '铺满裁切');
    await _tap(tester, '完整横幅');
    expect(tester.widget<Slider>(zoom).value, amount);
    await _tap(tester, '应用背景');
    await _wait(tester, () => result != null);
    final saved = await readSaved();
    expect(saved.settings.zoomPercent, amount);
    expect(saved.uri, uri);
    expect(saved, result!.selection);
    await open(saved);
    expect(tester.widget<Slider>(zoom).value, amount);
    expect(_button(tester, '应用背景').onPressed, isNull);
    await _tap(tester, '关闭');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a background frame previews before applying and reuses its image',
    (tester) async {
      final data = await _workspace(tester);
      final uri = (await tester.runAsync(
        () => data.store.importBytes(
          _series,
          _landscape(width: 600, height: 200),
          settings: const SeriesBackgroundSettings(zoomPercent: 115),
          source: SeriesBackgroundSource(
            provider: 'AniList',
            title: 'ONE PIECE',
            pageUri: Uri.parse('https://anilist.co/manga/30013'),
          ),
        ),
      ))!;
      Future<SeriesBackgroundSelection> readSaved() async =>
          (await tester.runAsync(() => data.store.loadSelection(_series)))!;
      final original = await readSaved();
      final originalBytes = await tester.runAsync(
        File.fromUri(uri).readAsBytes,
      );
      SeriesBackgroundChoice? result;
      var preview = original;
      Future<void> open(SeriesBackgroundSelection selection) => _open(
        tester,
        data.store,
        selection: selection,
        previewViewport: const Size(1200, 800),
        previewBuilder: (_, selection, _) {
          preview = selection;
          return const SizedBox(width: 1200, height: 800);
        },
        pick: () async => null,
        onResult: (choice) => result = choice,
      );
      final frame = find.byType(CoverCropPreview);
      Future<Rect> frameDraft() async {
        await _tap(tester, '框选背景…');
        await _wait(tester, () => frame.evaluate().isNotEmpty);
        final initial = tester.widget<CoverCropPreview>(frame);
        expect(initial.aspectRatio, 1.5);
        expect(initial.crop.width / initial.crop.height, closeTo(.5, .001));
        await tester.drag(
          find.byKey(const ValueKey('cover-crop-selection')),
          const Offset(58, 0),
        );
        await tester.pumpAndSettle();
        final crop = tester.widget<CoverCropPreview>(frame).crop;
        expect(crop.left, greaterThan(initial.crop.left));
        await _tap(tester, '查看预览');
        await tester.pumpAndSettle();
        expect(preview.settings.cropRect, crop);
        expect(preview.settings.zoomPercent, 115);
        expect(await readSaved(), original);
        return crop;
      }

      await open(original);
      await frameDraft();
      await _tap(tester, '关闭');
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(await readSaved(), original);

      await open(original);
      final crop = await frameDraft();
      await _tap(tester, '应用背景');
      await _wait(tester, () => result != null);
      final saved = await readSaved();
      expect(saved.settings.cropRect, crop);
      expect(saved.uri, uri);
      expect(saved.source, original.source);
      expect(
        await tester.runAsync(File.fromUri(uri).readAsBytes),
        originalBytes,
      );

      await open(saved);
      await _tap(tester, '重新框选…');
      await _wait(tester, () => frame.evaluate().isNotEmpty);
      expect(tester.widget<CoverCropPreview>(frame).crop, crop);
      await _tap(tester, '取消');
      await tester.pumpAndSettle();
      await _tap(tester, '清除选框');
      expect(preview.settings.cropRect, isNull);
      expect(await readSaved(), saved);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('wide preview and controls reflow without distorting the page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = await _workspace(tester);
    final image = (await tester.runAsync(
      () => data.store.importBytes(_series, _landscape()),
    ))!;
    await _open(
      tester,
      data.store,
      current: image,
      pick: () async => null,
      previewBuilder: (_, _, _) => const SizedBox(
        width: 1346,
        height: 944,
        child: ColoredBox(color: Colors.blue),
      ),
      onResult: (_) {},
    );

    final preview = find.byKey(const ValueKey('series-background-preview'));
    final controls = find.byType(CNSegmentedButton<SeriesBackgroundMode>);
    final wide = tester.getRect(preview);
    expect(wide.width, greaterThan(580));
    expect(wide.height, greaterThan(400));
    expect(wide.width / wide.height, closeTo(1346 / 944, .001));
    expect(tester.getRect(controls).left, greaterThan(wide.right));

    await _tap(tester, '调整画面位置');
    expect(find.byKey(const ValueKey('垂直位置')), findsOneWidget);
    tester.view.physicalSize = const Size(560, 700);
    await tester.pumpAndSettle();
    final narrow = tester.getRect(preview);
    expect(narrow.width / narrow.height, closeTo(1346 / 944, .001));
    expect(tester.getRect(controls).top, greaterThan(narrow.bottom));
    expect(find.byKey(const ValueKey('垂直位置')), findsOneWidget);
    expect(find.text('关闭').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('busy selection prevents dismissal and duplicate operations', (
    tester,
  ) async {
    final data = await _workspace(tester);
    final selection = Completer<XFile?>();
    var picks = 0;
    var completed = false;
    addTearDown(() {
      if (!selection.isCompleted) selection.complete();
    });
    await _open(
      tester,
      data.store,
      pick: () {
        picks++;
        return selection.future;
      },
      onResult: (_) {
        completed = true;
      },
    );
    await _tap(tester, '选取图片…');
    await tester.pump();
    expect(find.text('正在处理背景…'), findsOneWidget);
    expect(_button(tester, '选取图片…').onPressed, isNull);
    expect(_button(tester, '关闭').onPressed, isNull);
    // maybePop awaits the route's willPop result. Drive the fake-async queue
    // before awaiting it so the test does not block its own microtasks.
    final back = tester
        .state<NavigatorState>(find.byType(Navigator))
        .maybePop();
    await tester.pump();
    await back;
    expect(find.text('作品背景 · 山海来信'), findsOneWidget);
    expect(completed, isFalse);
    expect(picks, 1);
    selection.complete();
    // This injected picker has no native I/O; finish it in the same fake-async
    // zone instead of moving its completion into runAsync's real-time loop.
    await tester.pump();
    expect(_button(tester, '关闭').onPressed, isNotNull);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow large-text dialog keeps selection and close actions reachable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = await _workspace(tester);
      var picks = 0;
      await _open(
        tester,
        data.store,
        scale: 1.8,
        pick: () async {
          picks++;
          return null;
        },
        onResult: (_) {},
      );
      await tester.ensureVisible(find.text('选取图片…'));
      await _tap(tester, '选取图片…');
      await _wait(tester, () => _button(tester, '关闭').onPressed != null);
      expect(picks, 1);
      await tester.ensureVisible(find.text('关闭'));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pump();
}

typedef _Workspace = ({Directory directory, SeriesBackgroundStore store});

Future<_Workspace> _workspace(WidgetTester tester) async {
  // Keep the store's initial queue in the real async zone too: a cancelled
  // picker may never enqueue I/O before addTearDown waits for dispose().
  final workspace = (await tester.runAsync(() async {
    final directory = await Directory.systemTemp.createTemp(
      'manjian-background-picker-',
    );
    return (directory: directory, store: SeriesBackgroundStore(directory));
  }))!;
  final (:directory, :store) = workspace;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await store.dispose();
    await directory.delete(recursive: true);
  });
  return workspace;
}

Future<void> _open(
  WidgetTester tester,
  SeriesBackgroundStore store, {
  Uri? current,
  SeriesBackgroundSelection? selection,
  SeriesBackgroundPreviewBuilder? previewBuilder,
  Size? previewViewport,
  double scale = 1,
  Future<Uint8List> Function()? loadCover,
  required Future<XFile?> Function() pick,
  required void Function(SeriesBackgroundChoice?) onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => onResult(
              await chooseSeriesBackground(
                context,
                seriesId: _series,
                title: '山海来信',
                store: store,
                currentBackground: current,
                currentSelection: selection,
                previewBuilder: previewBuilder,
                previewViewport: previewViewport,
                pickImage: pick,
                loadCover: loadCover,
              ),
            ),
            child: const Text('打开背景设置'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开背景设置'));
  await tester.pumpAndSettle();
}

ButtonStyleButton _button(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (widget) => widget is ButtonStyleButton,
        ),
      ),
    );

Future<void> _wait(
  WidgetTester tester,
  bool Function() condition, {
  bool settle = true,
}) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 300; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump();
      if (condition()) return;
    }
    fail('Background dialog did not finish its operation');
  });
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Uint8List _landscape({int width = 160, int height = 90}) => img.encodePng(
  img.fill(
    img.Image(width: width, height: height),
    color: img.ColorRgb8(20, 90, 150),
  ),
);
