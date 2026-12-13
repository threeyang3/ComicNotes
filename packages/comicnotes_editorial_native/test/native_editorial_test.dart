import 'dart:async';

import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/editorial/test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late NativeEditorial native;
  setUp(() => native = NativeEditorial(channel: channel));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Map<String, Object?> ocr(MethodCall call) {
    final args = call.arguments as Map;
    return {
      'version': 1,
      'engine': 'apple-vision',
      'requestId': args['requestId'],
      'revision': 3,
      'languages': [args['language']],
      'coordinateSpace': 'normalized-top-left-displayed-page',
      'quarterTurns': args['quarterTurns'],
      'pixelWidth': 1200,
      'pixelHeight': 1800,
      'region': args['region'],
      'lines': [
        {
          'text': '第31話',
          'confidence': 0.93,
          'box': [0.2, 0.3, 0.4, 0.1],
        },
        {
          'text': '帰り道',
          'confidence': 0.85,
          'box': [0.2, 0.4, 0.4, 0.1],
        },
      ],
    };
  }

  test(
    'unavailable platform reports unavailable without starting a worker',
    () async {
      final caps = await native.capabilities();
      expect(caps.available, isFalse);
      expect(caps.cbzCopy, isFalse);
      expect(caps.languages, isEmpty);
      expect(native.busy, isFalse);
    },
  );

  test('PDF distinguishes unchanged, cleared and nested outlines', () async {
    final requests = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'stagePDF');
      final args = call.arguments as Map;
      requests.add(args);
      return {
        'token': args['requestId'],
        'path': '/tmp/new.pdf',
        'sourceBytes': 200,
        'outputBytes': 300,
        'preservedPrefixBytes': 200,
      };
    });
    Future<StagedComicCopy> stage(List<Map<String, Object?>>? chapters) =>
        native.stagePDF(
          source: '/tmp/source.pdf',
          sha256: 'f' * 64,
          pageCount: 2,
          fields: {'title': '标题', 'author': null},
          chapters: chapters,
        );
    await stage(null);
    await stage([]);
    await stage([
      {'id': 'a', 'title': '卷', 'page': 0},
      {'parent': 'a', 'title': '话', 'page': 1},
    ]);
    expect(requests.first['fields'], {'title': '标题', 'author': null});
    expect(requests.first.containsKey('chapters'), isFalse);
    expect(requests[1]['chapters'], isEmpty);
    expect(requests.last['chapters'].last['parent'], 'a');
  });

  test('EPUB passes OPF, NCX, Nav and up to 4096 anchor documents', () async {
    final sizes = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'stageEPUB');
      final args = call.arguments as Map;
      final updates = args['updates'] as Map;
      expect(updates['package.opf'], [1]);
      sizes.add(updates.length);
      return {
        'token': args['requestId'],
        'path': '/tmp/new.epub',
        'sourceBytes': 200,
        'outputBytes': 300,
        'preservedPrefixBytes': 20,
      };
    });
    final part = Uint8List.fromList([1]);
    final updates = {'package.opf': part};
    Future<StagedComicCopy> stage() => native.stageEPUB(
      source: '/tmp/book.epub',
      sha256: 'a' * 64,
      updates: updates,
    );
    await stage();
    updates.addAll({
      'toc.ncx': part,
      'nav.xhtml': part,
      for (var i = 0; i < 4096; i++) 'page$i.xhtml': part,
    });
    await stage();
    updates['overflow.xhtml'] = part;
    expect(stage, throwsFormatException);
    updates.clear();
    updates['oversize.opf'] = Uint8List(8 * 1024 * 1024 + 1);
    expect(stage, throwsFormatException);
    expect(sizes, [1, 4099]);
  });

  test('uses queried platform language and revision capabilities', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'version': 1,
        'available': true,
        'engine': 'apple-vision',
        'onDevice': true,
        'languages': ['ja-JP', 'zh-Hans'],
        'revision': 3,
        'cbzCopy': true,
        'maximumInputBytes': 32 * 1024 * 1024,
        'maximumEdge': 2400,
      },
    );
    final caps = await native.capabilities();
    expect(caps.languages, ['ja-JP', 'zh-Hans']);
    expect(caps.revision, 3);
    expect(caps.cbzCopy, isTrue);
    expect(caps.configurationVersion, 1);
    expect(caps.maximumRegionEdge, 2400);
  });

  test('Windows OCR retains geometry without a confidence estimate', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        ...ocr(call),
        'engine': 'windows-ocr',
        'lines': [
          {
            'text': '第 三 話  Windows 漫 画',
            'box': [0.2, 0.3, 0.4, 0.1],
          },
        ],
      },
    );
    final result = await native.recognize(
      bytes: Uint8List(1),
      language: 'zh-Hans-CN',
    );
    expect(result.text, '第三話  Windows 漫画');
    expect(result.lines.single.confidence, isNull);
    expect(result.lines.single.box, [0.2, 0.3, 0.4, 0.1]);
  });

  test(
    'bounded detailed ROI requires its declared configuration version',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          ...ocr(call),
          'configurationVersion': 2,
          'pixelWidth': 2731,
          'pixelHeight': 4096,
        },
      );
      final result = await native.recognize(
        bytes: Uint8List(1),
        language: 'ja-JP',
        region: [0.2, 0.3, 0.2, 0.2],
      );
      expect(result.configurationVersion, 2);
      expect(result.pixelHeight, 4096);

      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {...ocr(call), 'pixelHeight': 4096},
      );
      await expectLater(
        native.recognize(bytes: Uint8List(1), language: 'ja-JP'),
        throwsFormatException,
      );
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          ...ocr(call),
          'configurationVersion': 2,
          'pixelHeight': 4097,
        },
      );
      await expectLater(
        native.recognize(bytes: Uint8List(1), language: 'ja-JP'),
        throwsFormatException,
      );
    },
  );

  test(
    'OCR retains rotation, crop, text, confidence and display coordinates',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'recognize');
        final args = call.arguments as Map;
        expect(args['quarterTurns'], 1);
        expect(args['region'], [0.1, 0.2, 0.8, 0.7]);
        expect(args['bytes'], Uint8List.fromList([1, 2, 3]));
        return ocr(call);
      });
      final result = await native.recognize(
        bytes: Uint8List.fromList([1, 2, 3]),
        language: 'ja-JP',
        quarterTurns: 1,
        region: [0.1, 0.2, 0.8, 0.7],
      );
      expect(result.text, '第31話\n帰り道');
      expect(result.lines.first.confidence, closeTo(0.93, 0.0001));
      expect(result.lines.first.box, [0.2, 0.3, 0.4, 0.1]);
      expect(result.pixelWidth, 1200);
      expect(result.quarterTurns, 1);
      expect(native.activeRequestId, isNull);
    },
  );

  test(
    'invalid image and crop are rejected before crossing platform channel',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        return null;
      });
      await expectLater(
        native.recognize(bytes: Uint8List(0), language: 'ja-JP'),
        throwsFormatException,
      );
      await expectLater(
        native.recognize(
          bytes: Uint8List(32 * 1024 * 1024 + 1),
          language: 'ja-JP',
        ),
        throwsFormatException,
      );
      await expectLater(
        native.recognize(
          bytes: Uint8List(1),
          language: 'ja-JP',
          region: [0.9, 0, 0.5, 1],
        ),
        throwsFormatException,
      );
      await expectLater(
        native.recognize(
          bytes: Uint8List(1),
          language: 'ja-JP',
          quarterTurns: 4,
        ),
        throwsFormatException,
      );
      expect(calls, 0);
    },
  );

  test('late OCR response is discarded after cancellation intent', () async {
    final pending = Completer<Object?>();
    final started = Completer<MethodCall>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') return null;
      started.complete(call);
      return pending.future;
    });
    final future = native.recognize(bytes: Uint8List(1), language: 'ja-JP');
    final call = await started.future;
    await native.cancel();
    expect(
      native.busy,
      isTrue,
      reason: 'cancelling does not start a second native worker',
    );
    final assertion = expectLater(
      future,
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'cancelled',
        ),
      ),
    );
    pending.complete(ocr(call));
    await assertion;
    expect(native.busy, isFalse);
  });

  test(
    'new task waits until previous request actually releases resources',
    () async {
      final pending = Completer<Object?>();
      final started = Completer<MethodCall>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        started.complete(call);
        return pending.future;
      });
      final first = native.recognize(bytes: Uint8List(1), language: 'ja-JP');
      final call = await started.future;
      await expectLater(
        native.fileDigest('/tmp/book.cbz'),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'busy',
          ),
        ),
      );
      pending.complete(ocr(call));
      await first;
      expect(native.busy, isFalse);
    },
  );

  test(
    'wrong request, language and coordinate space cannot replace current results',
    () async {
      for (final mutation in [
        {'requestId': 'old-request'},
        {
          'languages': ['en-US'],
        },
        {'coordinateSpace': 'normalized-bottom-left-upright'},
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => {...ocr(call), ...mutation},
        );
        await expectLater(
          native.recognize(bytes: Uint8List(1), language: 'ja-JP'),
          throwsFormatException,
        );
        expect(native.busy, isFalse);
      }
    },
  );

  test('invalid OCR boxes and confidence are rejected as a whole', () async {
    for (final line in [
      {
        'text': 'bad',
        'confidence': 1.2,
        'box': [0, 0, 1, 1],
      },
      {
        'text': 'bad',
        'confidence': 0.9,
        'box': [0.8, 0, 0.5, 1],
      },
    ]) {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          ...ocr(call),
          'lines': [line],
        },
      );
      await expectLater(
        native.recognize(bytes: Uint8List(1), language: 'ja-JP'),
        throwsFormatException,
      );
    }
  });

  test('cancelling another request cannot cancel current task', () async {
    final pending = Completer<Object?>();
    final started = Completer<MethodCall>();
    var cancelCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') {
        cancelCalls++;
        return null;
      }
      started.complete(call);
      return pending.future;
    });
    final future = native.recognize(
      bytes: Uint8List(1),
      language: 'ja-JP',
      requestId: 'current',
    );
    final call = await started.future;
    await native.cancel('unrelated');
    pending.complete(ocr(call));
    expect((await future).requestId, 'current');
    expect(cancelCalls, 0);
  });

  test(
    'immediate OCR cancellation stays owned by its request after a new task starts',
    () async {
      final firstReply = Completer<Object?>();
      final secondReply = Completer<Object?>();
      final secondStarted = Completer<MethodCall>();
      MethodCall? firstCall;
      final cancelled = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final id = (call.arguments as Map)['requestId'] as String;
        if (call.method == 'cancel') {
          cancelled.add(id);
          return null;
        }
        if (id == 'first') {
          firstCall = call;
          return firstReply.future;
        }
        secondStarted.complete(call);
        return secondReply.future;
      });
      final first = native.recognize(
        bytes: Uint8List(1),
        language: 'ja-JP',
        requestId: 'first',
      );
      final rejected = expectLater(
        first,
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'cancelled',
          ),
        ),
      );
      // Intent is sent without waiting for the native worker to bind a request.
      await native.cancel('first');
      expect(cancelled, ['first']);
      firstReply.complete(ocr(firstCall!));
      await rejected;
      final second = native.recognize(
        bytes: Uint8List(1),
        language: 'ja-JP',
        requestId: 'second',
      );
      final secondCall = await secondStarted.future;
      await native.cancel('first');
      expect(cancelled, ['first']);
      secondReply.complete(ocr(secondCall));
      expect((await second).requestId, 'second');
      expect(native.busy, isFalse);
    },
  );

  test(
    'staging distinguishes no chapter change from explicit chapter deletion',
    () async {
      final seen = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        seen.add(args);
        return {
          'token': args['requestId'],
          'path': '/tmp/staged.cbz',
          'sourceBytes': 10,
          'outputBytes': 30,
          'preservedPrefixBytes': 8,
        };
      });
      await native.stageCBZ(
        source: '/tmp/book.cbz',
        pageCount: 2,
        fields: {'Title': null},
      );
      await native.stageCBZ(
        source: '/tmp/book.cbz',
        pageCount: 2,
        fields: {},
        chapters: [],
      );
      expect(seen[0].containsKey('chapters'), isFalse);
      expect((seen[0]['fields'] as Map).containsKey('Title'), isTrue);
      expect((seen[0]['fields'] as Map)['Title'], isNull);
      expect(seen[1]['chapters'], isEmpty);
    },
  );

  test(
    'late staged output is explicitly discarded after cancellation',
    () async {
      final pending = Completer<Object?>();
      final started = Completer<MethodCall>();
      final discarded = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') return null;
        if (call.method == 'discard') {
          discarded.add((call.arguments as Map)['token'] as String);
          return null;
        }
        started.complete(call);
        return pending.future;
      });
      final future = native.stageCBZ(
        source: '/tmp/book.cbz',
        pageCount: 2,
        fields: {},
      );
      final call = await started.future;
      await native.cancel();
      final assertion = expectLater(
        future,
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'cancelled',
          ),
        ),
      );
      final token = (call.arguments as Map)['requestId'];
      pending.complete({
        'token': token,
        'path': '/tmp/staged.cbz',
        'sourceBytes': 10,
        'outputBytes': 30,
        'preservedPrefixBytes': 8,
      });
      await assertion;
      expect(discarded, [token]);
    },
  );

  test('errors release the Dart task so a deliberate retry can run', () async {
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (++requests == 1)
        throw PlatformException(code: 'editorial', message: 'failure');
      return ocr(call);
    });
    await expectLater(
      native.recognize(bytes: Uint8List(1), language: 'ja-JP'),
      throwsA(isA<PlatformException>()),
    );
    expect(
      (await native.recognize(bytes: Uint8List(1), language: 'ja-JP')).text,
      contains('第31話'),
    );
    expect(requests, 2);
  });

  test(
    'file hashing requires a complete digest and preserves task availability',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async => 'partial');
      await expectLater(
        native.fileDigest('/tmp/book.cbz'),
        throwsFormatException,
      );
      expect(native.busy, isFalse);
    },
  );

  test(
    'JSON export rejects oversize data before presenting native UI',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        return null;
      });
      await expectLater(
        native.exportJSON('x' * (8 * 1024 * 1024 + 1), name: 'chapters.json'),
        throwsFormatException,
      );
      expect(calls, 0);
    },
  );
}
