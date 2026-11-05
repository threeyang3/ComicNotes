import 'package:comicnotes/platform/series_web_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only sends web links and preserves the full stored address', () async {
    const channel = MethodChannel('comicnotes/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    expect(await openSeriesWebLink('manjian://series/1'), isFalse);
    expect(await openSeriesWebLink('file:///Users/example/book.cbz'), isFalse);
    const full = 'http://example.org:8080/series/%2f?name=a+b&vol=2#part-3';
    expect(await openSeriesWebLink(full), isTrue);
    expect(calls.single.method, 'openSeriesWebLink');
    expect(calls.single.arguments, {'url': full});
  });
}
