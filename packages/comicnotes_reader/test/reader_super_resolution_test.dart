import 'dart:async';
import 'dart:ui' as ui;

import 'package:comicnotes_reader/src/reader_super_resolution.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('test/reader-super-resolution');
  late ReaderSuperResolutionController reader;

  setUp(() {
    reader = ReaderSuperResolutionController(channel: channel);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  test(
    'unsupported platforms keep original rendering and no pending work',
    () async {
      addTearDown(reader.dispose);
      await reader.initialize();
      reader.setEnabled(true);
      final bytes = await _png(1, 2);
      reader.setTargets([(page: 0, bytes: bytes)]);
      expect(reader.status, ReaderSuperResolutionStatus.unavailable);
      expect(reader.enabled, isFalse);
      expect(reader.processingPage, isNull);
      expect(reader.imageFor(0, bytes), isNull);
    },
  );

  test('model operations report phases and propagate failures', () async {
    addTearDown(reader.dispose);
    final changes = <Completer<void>>[];
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      if (call.method == 'status') return 'missing';
      final change = Completer<void>();
      changes.add(change);
      await change.future;
      return null;
    });
    await Future.wait([reader.initialize(), reader.initialize()]);
    expect(methods, ['status']);
    expect(reader.status, ReaderSuperResolutionStatus.missing);
    reader.setEnabled(true);
    expect(reader.enabled, isFalse);

    final rejected = reader.install();
    expect(reader.status, ReaderSuperResolutionStatus.installing);
    final failure = expectLater(rejected, throwsA(isA<PlatformException>()));
    await _flushChannel();
    changes[0].completeError(PlatformException(code: 'download_failed'));
    await failure;
    expect(reader.status, ReaderSuperResolutionStatus.missing);

    final installation = reader.install();
    await _flushChannel();
    changes[1].complete();
    await installation;
    expect(reader.status, ReaderSuperResolutionStatus.ready);
    reader.setEnabled(true);
    expect(reader.enabled, isTrue);

    final removal = reader.remove();
    expect(reader.status, ReaderSuperResolutionStatus.removing);
    expect(reader.enabled, isFalse);
    await _flushChannel();
    changes[2].complete();
    await removal;
    expect(reader.status, ReaderSuperResolutionStatus.missing);
    expect(methods, ['status', 'install', 'install', 'remove']);
  });

  test(
    'decodes the current page first and keeps only two matching images',
    () async {
      addTearDown(reader.dispose);
      final requests = _InferenceRequests();
      messenger.setMockMethodCallHandler(channel, requests.handle);
      final original = await _png(1, 2);
      final next = await _png(2, 1);
      final currentImage = await _png(2, 4);
      final nextImage = await _png(4, 2);
      await reader.initialize();
      reader.setEnabled(true);
      reader.setTargets([
        (page: 0, bytes: original),
        (page: 1, bytes: next),
        (page: 2, bytes: original),
      ]);
      expect(reader.processingPage, 0);
      await _flushChannel();
      expect(requests.pending.single.bytes, original);
      requests.pending[0].result.complete(currentImage);
      await _when(reader, () => reader.imageFor(0, original) != null);
      final first = reader.imageFor(0, original)!;
      expect((first.width, first.height), (2, 4));
      expect(reader.imageFor(0, Uint8List.fromList(original)), isNull);
      expect(reader.processingPage, 1);
      await _flushChannel();
      expect(requests.pending[1].bytes, next);
      requests.pending[1].result.complete(nextImage);
      await _when(reader, () => reader.processingPage == null);
      final warmed = reader.imageFor(1, next)!;
      expect((warmed.width, warmed.height), (4, 2));
      expect(reader.imageFor(2, original), isNull);

      final renderHandle = first.clone();
      addTearDown(renderHandle.dispose);
      reader.setTargets([(page: 1, bytes: next)]);
      expect(first.debugDisposed, isTrue);
      expect(renderHandle.debugDisposed, isFalse);
      expect(identical(reader.imageFor(1, next), warmed), isTrue);
      reader.setEnabled(false);
      expect(warmed.debugDisposed, isTrue);
      expect(reader.imageFor(1, next), isNull);
      expect(requests.pending, hasLength(2));
    },
  );

  test(
    'late native replies cannot replace a newer target or reenabled page',
    () async {
      addTearDown(reader.dispose);
      final requests = _InferenceRequests();
      messenger.setMockMethodCallHandler(channel, requests.handle);
      final original = await _png(1, 2);
      final replacement = await _png(2, 1);
      final output = await _png(4, 2);
      await reader.initialize();
      reader.setEnabled(true);
      reader.setTargets([
        (page: 0, bytes: original),
        (page: 1, bytes: original),
      ]);
      await _flushChannel();
      reader.setTargets([(page: 0, bytes: replacement)]);
      expect(reader.processingPage, isNull);
      await _flushChannel();
      expect(requests.pending, hasLength(1));
      requests.pending[0].result.complete(output);
      await _when(reader, () => reader.processingPage == 0);
      expect(reader.imageFor(0, original), isNull);
      expect(reader.imageFor(0, replacement), isNull);

      await _flushChannel();
      expect(requests.pending[1].bytes, replacement);
      reader.setEnabled(false);
      expect(reader.processingPage, isNull);
      reader.setEnabled(true);
      reader.setTargets([(page: 0, bytes: replacement)]);
      expect(requests.pending, hasLength(2));
      requests.pending[1].result.complete(output);
      await _when(reader, () => reader.processingPage == 0);
      await _flushChannel();
      expect(reader.imageFor(0, replacement), isNull);
      expect(requests.pending, hasLength(3));
      requests.pending[2].result.complete(output);
      await _when(reader, () => reader.processingPage == null);
      expect(reader.imageFor(0, replacement)?.width, 4);
    },
  );

  test(
    'ineligible, invalid and failed outputs do not restart a target',
    () async {
      addTearDown(reader.dispose);
      final requests = _InferenceRequests();
      messenger.setMockMethodCallHandler(channel, requests.handle);
      final original = await _png(1, 2);
      await reader.initialize();
      reader.setEnabled(true);
      for (final page in [0, 1, 2]) {
        final targets = [(page: page, bytes: original)];
        reader.setTargets(targets);
        await _flushChannel();
        final response = requests.pending[page].result;
        switch (page) {
          case 0:
            response.complete(null);
          case 1:
            response.complete(Uint8List.fromList([1, 2, 3]));
          case 2:
            response.completeError(PlatformException(code: 'inference_failed'));
        }
        await _when(reader, () => reader.processingPage == null);
        reader.setTargets(targets);
        expect(reader.imageFor(page, original), isNull);
        expect(reader.processingPage, isNull);
      }
      expect(requests.pending, hasLength(3));
    },
  );

  test(
    'disposing during inference drops the reply without notifying',
    () async {
      final requests = _InferenceRequests();
      messenger.setMockMethodCallHandler(channel, requests.handle);
      final input = await _png(1, 2);
      final output = await _png(2, 4);
      await reader.initialize();
      reader.setEnabled(true);
      reader.setTargets([(page: 8, bytes: input)]);
      await _flushChannel();
      var notifications = 0;
      reader.addListener(() => notifications++);
      reader.dispose();
      requests.pending.single.result.complete(output);
      await _flushChannel();
      expect(notifications, 0);
      expect(reader.processingPage, isNull);
      expect(reader.imageFor(8, input), isNull);
    },
  );
}

class _InferenceRequests {
  final pending = <({Uint8List bytes, Completer<Uint8List?> result})>[];

  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'status') return 'ready';
    expect(call.method, 'upscale');
    final result = Completer<Uint8List?>();
    pending.add((bytes: call.arguments as Uint8List, result: result));
    return result.future;
  }
}

Future<void> _when(
  ReaderSuperResolutionController reader,
  bool Function() condition,
) async {
  if (condition()) return;
  final changed = Completer<void>();
  void listener() {
    if (!changed.isCompleted && condition()) changed.complete();
  }

  reader.addListener(listener);
  try {
    await changed.future.timeout(const Duration(seconds: 5));
  } finally {
    reader.removeListener(listener);
  }
}

Future<void> _flushChannel() => Future<void>.delayed(Duration.zero);

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xff1a2937), ui.BlendMode.src);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
