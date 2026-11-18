import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/library/series_background_picker.dart';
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
      await tester.tap(find.text('选取图片…'));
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
      await tester.tap(find.text('选取图片…'));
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
      await tester.tap(find.text('选取图片…'));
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
      await tester.tap(find.text('选取图片…'));
      await _wait(tester, () => completed);
      expect(result!.uri, isNot(old));
      expect(
        await tester.runAsync(() => data.store.load(_series)),
        result!.uri,
      );
      expect(tester.takeException(), isNull);
    },
  );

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
    await tester.tap(find.text('选取图片…'));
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
      await tester.tap(find.text('选取图片…'));
      await _wait(tester, () => _button(tester, '关闭').onPressed != null);
      expect(picks, 1);
      await tester.ensureVisible(find.text('关闭'));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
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
  double scale = 1,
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
                pickImage: pick,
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

Future<void> _wait(WidgetTester tester, bool Function() condition) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 300; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump();
      if (condition()) return;
    }
    fail('Background dialog did not finish its operation');
  });
  await tester.pumpAndSettle();
}

Uint8List _landscape({int width = 160, int height = 90}) => img.encodePng(
  img.fill(
    img.Image(width: width, height: height),
    color: img.ColorRgb8(20, 90, 150),
  ),
);
