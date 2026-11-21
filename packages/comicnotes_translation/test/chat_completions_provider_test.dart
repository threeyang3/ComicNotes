import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:test/test.dart';

const items = [TranslationText('a', 'こんにちは'), TranslationText('b', 'また明日')];

String response(
  List<Map<String, Object?>> translations, {
  String finish = 'stop',
}) => jsonEncode({
  'choices': [
    {
      'finish_reason': finish,
      'message': {
        'content': jsonEncode({'translations': translations}),
      },
    },
  ],
});

final class FakeTransport implements TranslationHttpTransport {
  FakeTransport(this.handler);
  final Future<TranslationHttpResponse> Function(
    Map<String, Object?> body,
    TranslationCancellation cancellation,
  )
  handler;
  int calls = 0;
  bool closed = false;
  Map<String, String>? lastHeaders;

  @override
  Future<TranslationHttpResponse> post(
    Uri endpoint, {
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
    required TranslationCancellation cancellation,
  }) {
    calls++;
    lastHeaders = headers;
    return handler(
      Map<String, Object?>.from(jsonDecode(body) as Map),
      cancellation,
    );
  }

  @override
  void close() => closed = true;
}

ChatCompletionsTranslationProvider provider(
  TranslationHttpTransport transport, {
  Duration timeout = const Duration(seconds: 1),
}) => ChatCompletionsTranslationProvider(
  endpoint: Uri.parse('https://translation.example/v1/chat/completions'),
  model: 'configured-model',
  apiKey: 'unit-test-only',
  transport: transport,
  timeout: timeout,
);

void main() {
  test('matches out-of-order output by ID', () {
    final decoded = ChatCompletionsTranslationProvider.decodeResponse(
      response([
        {'id': 'b', 'text': '明天见'},
        {'id': 'a', 'text': '你好'},
      ]),
      items,
    );
    expect(decoded, {'a': '你好', 'b': '明天见'});
  });

  test(
    'rejects missing, duplicate, unknown and empty output without partial mapping',
    () {
      for (final invalid in [
        [
          {'id': 'a', 'text': '你好'},
        ],
        [
          {'id': 'a', 'text': '你好'},
          {'id': 'a', 'text': '明天见'},
        ],
        [
          {'id': 'a', 'text': '你好'},
          {'id': 'c', 'text': '明天见'},
        ],
        [
          {'id': 'a', 'text': '你好'},
          {'id': 'b', 'text': '  '},
        ],
      ]) {
        expect(
          () => ChatCompletionsTranslationProvider.decodeResponse(
            response(invalid),
            items,
          ),
          throwsA(
            isA<TranslationFailure>().having((e) => e.code, 'code', 'protocol'),
          ),
        );
      }
    },
  );

  test('rejects explanatory text, truncated completion and tool output', () {
    final invalid = [
      'Here is your translation: 你好',
      response([
        {'id': 'a', 'text': '你好'},
        {'id': 'b', 'text': '明天见'},
      ], finish: 'length'),
      jsonEncode({
        'choices': [
          {
            'finish_reason': 'stop',
            'message': {'content': '{"translations":[]}', 'tool_calls': []},
          },
        ],
      }),
    ];
    for (final value in invalid) {
      expect(
        () => ChatCompletionsTranslationProvider.decodeResponse(value, items),
        throwsA(isA<TranslationFailure>()),
      );
    }
  });

  test(
    'sends text and opaque IDs only and remains idle until explicitly used',
    () async {
      Map<String, Object?>? sent;
      final transport = FakeTransport((body, _) async {
        sent = body;
        return TranslationHttpResponse(
          200,
          response([
            {'id': 'a', 'text': '你好'},
            {'id': 'b', 'text': '明天见'},
          ]),
        );
      });
      final engine = provider(transport);
      addTearDown(engine.close);
      expect(transport.calls, 0);
      expect(engine.engine.id, isNot(contains('unit-test-only')));
      await engine.translate(items, cancellation: TranslationCancellation());
      expect(transport.calls, 1);
      expect(sent!['model'], 'configured-model');
      final messages = sent!['messages'] as List;
      final data =
          jsonDecode((messages.last as Map)['content'] as String) as Map;
      expect(
        data.keys,
        unorderedEquals(['source_language', 'target_language', 'items']),
      );
      expect(data['items'], [
        {'id': 'a', 'text': 'こんにちは'},
        {'id': 'b', 'text': 'また明日'},
      ]);
      expect(transport.lastHeaders!['authorization'], 'Bearer unit-test-only');
    },
  );

  test(
    'cancelling while awaiting a late reply suppresses it and further batches',
    () async {
      final reply = Completer<TranslationHttpResponse>();
      final transport = FakeTransport((_, _) => reply.future);
      final engine = provider(transport);
      addTearDown(engine.close);
      final token = TranslationCancellation();
      final request = engine.translate(
        List.generate(25, (index) => TranslationText('id$index', 'こんにちは')),
        cancellation: token,
      );
      final check = expectLater(request, throwsA(isA<TranslationCancelled>()));
      token.cancel();
      await check;
      reply.complete(TranslationHttpResponse(200, response([])));
      await Future<void>.delayed(Duration.zero);
      expect(transport.calls, 1);
    },
  );

  test('timeout is bounded and is not automatically retried', () async {
    final reply = Completer<TranslationHttpResponse>();
    final transport = FakeTransport((_, _) => reply.future);
    final engine = provider(
      transport,
      timeout: const Duration(milliseconds: 15),
    );
    addTearDown(engine.close);
    await expectLater(
      engine.translate(items, cancellation: TranslationCancellation()),
      throwsA(
        isA<TranslationFailure>().having((e) => e.code, 'code', 'timeout'),
      ),
    );
    expect(transport.calls, 1);
    reply.complete(TranslationHttpResponse(200, response([])));
  });

  test(
    'retries one transient HTTP failure but never credentials or protocol failures',
    () async {
      final transport = FakeTransport(
        (_, _) async => const TranslationHttpResponse(503, 'private error'),
      );
      final engine = provider(transport);
      addTearDown(engine.close);
      await expectLater(
        engine.translate(items, cancellation: TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>()
              .having((e) => e.code, 'code', 'http_503')
              .having(
                (e) => e.toString(),
                'sanitized error',
                isNot(contains('private error')),
              ),
        ),
      );
      expect(transport.calls, 2);
      final denied = FakeTransport(
        (_, _) async => const TranslationHttpResponse(401, 'private key'),
      );
      final other = provider(denied);
      addTearDown(other.close);
      await expectLater(
        other.translate(items, cancellation: TranslationCancellation()),
        throwsA(isA<TranslationFailure>()),
      );
      expect(denied.calls, 1);
    },
  );

  test(
    'cancellation during retry delay prevents the second billed request',
    () async {
      final token = TranslationCancellation();
      final transport = FakeTransport((_, _) async {
        Timer(const Duration(milliseconds: 10), token.cancel);
        return const TranslationHttpResponse(429, 'ignored');
      });
      final engine = provider(transport);
      addTearDown(engine.close);
      await expectLater(
        engine.translate(items, cancellation: token),
        throwsA(isA<TranslationCancelled>()),
      );
      expect(transport.calls, 1);
    },
  );

  test(
    'batches a long page with exact IDs and enforces one active request',
    () async {
      final all = List.generate(50, (i) => TranslationText('item$i', '原文'));
      final transport = FakeTransport((body, _) async {
        final messages = body['messages'] as List;
        final payload =
            jsonDecode((messages.last as Map)['content'] as String) as Map;
        final batch = payload['items'] as List;
        expect(batch.length, lessThanOrEqualTo(24));
        return TranslationHttpResponse(
          200,
          response([
            for (final item in batch.reversed)
              {'id': (item as Map)['id'], 'text': '译文'},
          ]),
        );
      });
      final engine = provider(transport);
      addTearDown(engine.close);
      final request = engine.translate(
        all,
        cancellation: TranslationCancellation(),
      );
      await expectLater(
        engine.translate(items, cancellation: TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>().having((e) => e.code, 'code', 'busy'),
        ),
      );
      expect((await request).keys, unorderedEquals(all.map((item) => item.id)));
      expect(transport.calls, 3);
    },
  );

  test('validates endpoint and bounds before transport work', () async {
    for (final endpoint in [
      'http://example.com/v1/chat/completions',
      'https://key@example.com/v1/chat/completions',
      'https://example.com/v1/chat/completions?api_key=secret',
      'https://example.com/v1/chat/completions#fragment',
    ]) {
      expect(
        () => ChatCompletionsTranslationProvider.validateEndpoint(
          Uri.parse(endpoint),
        ),
        throwsA(isA<TranslationFailure>()),
      );
    }
    ChatCompletionsTranslationProvider.validateEndpoint(
      Uri.parse('http://127.0.0.1:8080/v1/chat/completions'),
    );
    final transport = FakeTransport(
      (_, _) async => throw StateError('must remain idle'),
    );
    final engine = provider(transport);
    addTearDown(engine.close);
    await expectLater(
      engine.translate([
        TranslationText('a', 'x' * 8193),
      ], cancellation: TranslationCancellation()),
      throwsA(isA<TranslationFailure>()),
    );
    expect(transport.calls, 0);
  });

  test(
    'translates an intact 8192 UTF-16 EPUB selection in one request',
    () async {
      final text = '${'日' * 8190}😀';
      final transport = FakeTransport((body, _) async {
        final messages = body['messages'] as List;
        final input =
            jsonDecode((messages.last as Map)['content'] as String) as Map;
        expect(input['items'], [
          {'id': 'selection', 'text': text},
        ]);
        return TranslationHttpResponse(
          200,
          response([
            {'id': 'selection', 'text': '完整段落译文'},
          ]),
        );
      });
      final engine = provider(transport);
      addTearDown(engine.close);
      expect(
        await engine.translate([
          TranslationText('selection', text),
        ], cancellation: TranslationCancellation()),
        {'selection': '完整段落译文'},
      );
      expect(transport.calls, 1);
    },
  );

  test('IO transport does not follow a redirect with the key', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var calls = 0;
    final subscription = server.listen((request) async {
      calls++;
      await request.drain<void>();
      request.response.statusCode = 307;
      request.response.headers.set('location', '/redirected');
      await request.response.close();
    });
    addTearDown(subscription.cancel);
    final engine = ChatCompletionsTranslationProvider(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/chat/completions'),
      model: 'test',
      apiKey: 'test-only',
    );
    addTearDown(engine.close);
    await expectLater(
      engine.translate(items, cancellation: TranslationCancellation()),
      throwsA(
        isA<TranslationFailure>().having((e) => e.code, 'code', 'http_307'),
      ),
    );
    expect(calls, 1);
  });
}
