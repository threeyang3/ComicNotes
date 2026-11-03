import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reader window enters and exits native macOS fullscreen', (
    tester,
  ) async {
    const window = MethodChannel('comicnotes/reader-window');
    final events = StreamController<bool>();
    final changes = StreamIterator(events.stream);
    var nextChange = changes.moveNext();
    window.setMethodCallHandler((call) async {
      if (call.method == 'fullscreenChanged') {
        events.add(call.arguments as bool);
      }
    });
    addTearDown(() async {
      window.setMethodCallHandler(null);
      await window.invokeMethod<bool>('exitFullscreen');
      await changes.cancel();
      await events.close();
    });

    Future<void> expectFullscreen(bool expected) async {
      expect(await nextChange.timeout(const Duration(seconds: 15)), isTrue);
      expect(changes.current, expected);
      nextChange = changes.moveNext();
    }

    await tester.pumpWidget(const SizedBox.expand());
    if (await window.invokeMethod<bool>('exitFullscreen') == true) {
      await expectFullscreen(false);
    }
    expect(await window.invokeMethod<bool>('enterFullscreen'), isTrue);
    await expectFullscreen(true);
    expect(await window.invokeMethod<bool>('enterFullscreen'), isFalse);
    expect(await window.invokeMethod<bool>('exitFullscreen'), isTrue);
    await expectFullscreen(false);
    expect(await window.invokeMethod<bool>('exitFullscreen'), isFalse);

    // Releasing the mode during the enter animation must still restore windowed.
    expect(await window.invokeMethod<bool>('enterFullscreen'), isTrue);
    expect(await window.invokeMethod<bool>('exitFullscreen'), isTrue);
    await expectFullscreen(false);
  });
}
