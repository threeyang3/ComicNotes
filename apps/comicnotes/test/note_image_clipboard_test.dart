import 'dart:convert';
import 'package:comicnotes/features/notes/note_image_clipboard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/image-clipboard');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
  );

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test(
    'copies PNG bytes through the native image channel, never text',
    () async {
      MethodCall? received;
      var textClipboardCalls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        received = call;
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method.startsWith('Clipboard.')) textClipboardCalls++;
        return null;
      });

      expect(NoteImageClipboard.supported, isTrue);
      await const NoteImageClipboard().copy(png);

      expect(received!.method, 'writeImage');
      expect(received!.arguments, {'png': png});
      expect(textClipboardCalls, 0);
    },
  );

  test('empty images are rejected before invoking native clipboard', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return null;
    });

    await expectLater(
      const NoteImageClipboard().copy(Uint8List(0)),
      throwsArgumentError,
    );
    expect(calls, 0);
  });

  test('native decoding and clipboard write errors reach the caller', () async {
    for (final code in ['invalid_image', 'clipboard_failed']) {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: code, message: 'copy failed');
      });
      await expectLater(
        const NoteImageClipboard().copy(png),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', code)),
      );
    }
  });

  test('Windows passes the PNG to the system clipboard', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return null;
    });
    expect(NoteImageClipboard.supported, isTrue);
    await const NoteImageClipboard().copy(png);
    expect(received!.method, 'writeImage');
    expect(received!.arguments, {'png': png});
  });

  test('unsupported platforms cannot report a successful copy', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return null;
    });

    expect(NoteImageClipboard.supported, isFalse);
    await expectLater(
      const NoteImageClipboard().copy(png),
      throwsUnsupportedError,
    );
    expect(calls, 0);
  });
}
