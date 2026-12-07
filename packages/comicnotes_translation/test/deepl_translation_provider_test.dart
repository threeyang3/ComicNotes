import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:test/test.dart';

const _items = [
  TranslationText('region-a', 'こんにちは'),
  TranslationText('region-b', 'また明日'),
];

String _reply(List<String> translations) => jsonEncode({
  'translations': [
    for (final text in translations)
      {'text': text, 'detected_source_language': 'JA'},
  ],
});

final class _Transport implements TranslationHttpTransport {
  _Transport(this.handler);
  final Future<TranslationHttpResponse> Function(
    Map<String, Object?> body,
    TranslationCancellation cancellation,
  )
  handler;
  final requests =
      <({Uri endpoint, Map<String, String> headers, String body})>[];
  int closes = 0;

  @override
  Future<TranslationHttpResponse> post(
    Uri endpoint, {
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
    required TranslationCancellation cancellation,
  }) {
    requests.add((endpoint: endpoint, headers: headers, body: body));
    return handler(
      Map<String, Object?>.from(jsonDecode(body) as Map),
      cancellation,
    );
  }

  @override
  void close() => closes++;
}

DeepLTranslationProvider _provider(
  _Transport transport, {
  Duration timeout = const Duration(seconds: 1),
  String endpoint = DeepLTranslationProvider.apiEndpoint,
  String apiKey = 'test-only-key',
}) => DeepLTranslationProvider(
  endpoint: Uri.parse(endpoint),
  apiKey: apiKey,
  timeout: timeout,
  transport: transport,
);

TypeMatcher<TranslationFailure> _failure(String code) =>
    isA<TranslationFailure>().having((error) => error.code, 'code', code);

void main() {
  test(
    'stays idle and sends only Japanese text with official authentication',
    () async {
      final transport = _Transport(
        (_, _) async => TranslationHttpResponse(200, _reply(['你好', '明天见'])),
      );
      final provider = _provider(transport);
      addTearDown(provider.close);
      expect(transport.requests, isEmpty);
      expect(
        await provider.translate(
          _items,
          cancellation: TranslationCancellation(),
        ),
        {'region-a': '你好', 'region-b': '明天见'},
      );
      final sent = transport.requests.single;
      expect(sent.endpoint.toString(), DeepLTranslationProvider.apiEndpoint);
      expect(sent.headers['authorization'], 'DeepL-Auth-Key test-only-key');
      expect(sent.headers['content-type'], 'application/json; charset=utf-8');
      expect(jsonDecode(sent.body), {
        'text': ['こんにちは', 'また明日'],
        'source_lang': 'JA',
        'target_lang': 'ZH-HANS',
      });
      expect(sent.body, isNot(contains('region-a')));
      expect(sent.body, isNot(contains('test-only-key')));
    },
  );

  test('accepts only the two official HTTPS translation destinations', () {
    for (final endpoint in [
      DeepLTranslationProvider.apiEndpoint,
      DeepLTranslationProvider.freeApiEndpoint,
      'https://api.deepl.com:443/v2/translate',
    ]) {
      DeepLTranslationProvider.validateEndpoint(Uri.parse(endpoint));
    }
    for (final endpoint in [
      'http://api.deepl.com/v2/translate',
      'https://api.deepl.com.attacker.example/v2/translate',
      'https://api.deepl.com:8443/v2/translate',
      'https://secret@api.deepl.com/v2/translate',
      'https://api.deepl.com/v2/translate?key=secret',
      'https://api.deepl.com/v2/translate#fragment',
      'https://api.deepl.com/v2/usage',
      'https://api.deepl.com/v2/translate/',
      'http://localhost:1234/v2/translate',
    ]) {
      expect(
        () => DeepLTranslationProvider.validateEndpoint(Uri.parse(endpoint)),
        throwsA(_failure('configuration')),
      );
    }
  });

  test('rejects invalid header keys and timeout settings before I/O', () {
    final transport = _Transport((_, _) async => throw StateError('unused'));
    for (final key in [
      '',
      ' ',
      'key\nheader',
      'key\rheader',
      '日文密钥',
      'k' * 4097,
    ]) {
      expect(
        () => _provider(transport, apiKey: key),
        throwsA(_failure('configuration')),
      );
    }
    for (final timeout in [Duration.zero, const Duration(minutes: 3)]) {
      expect(
        () => _provider(transport, timeout: timeout),
        throwsA(_failure('configuration')),
      );
    }
    expect(transport.requests, isEmpty);
  });

  test(
    'Free and standard cache identities are separate and contain no key',
    () {
      final transport = _Transport((_, _) async => throw StateError('unused'));
      final standard = _provider(transport);
      final rotatedKey = _provider(transport, apiKey: 'another-key');
      final free = _provider(
        transport,
        endpoint: DeepLTranslationProvider.freeApiEndpoint,
        apiKey: 'free-key:fx',
      );
      expect(standard.engine.cacheKey, rotatedKey.engine.cacheKey);
      expect(standard.engine.cacheKey, isNot(free.engine.cacheKey));
      expect(standard.engine.id, startsWith('deepl:'));
      expect(standard.engine.id, isNot(contains('test-only-key')));
      expect(standard.engine.targetLanguage, 'zh-Hans');
      expect(
        standard.engine.cacheKey,
        DeepLTranslationProvider.engineFor(
          endpoint: Uri.parse(DeepLTranslationProvider.apiEndpoint),
        ).cacheKey,
      );
    },
  );

  test(
    'rejects incomplete or malformed output without shifting source mapping',
    () {
      final invalid = <String>[
        '{}',
        'not JSON',
        _reply(['只有一条']),
        _reply(['一', '二', '多余']),
        _reply(['一', '  ']),
        _reply(['一', '字' * 16001]),
        jsonEncode({'translations': 'wrong type'}),
        jsonEncode({
          'translations': [
            {'text': '一'},
            {'text': 123},
          ],
        }),
        jsonEncode({
          'translations': [
            {'text': '一'},
            null,
          ],
        }),
        jsonEncode({
          'translations': [
            {'text': '一'},
            {'detected_source_language': 'JA'},
          ],
        }),
        ' ' * (IoTranslationHttpTransport.maximumResponseBytes + 1),
      ];
      for (final response in invalid) {
        expect(
          () => DeepLTranslationProvider.decodeResponse(response, _items),
          throwsA(_failure('protocol')),
        );
      }
    },
  );

  test('allows harmless API metadata while matching translations by order', () {
    final result = DeepLTranslationProvider.decodeResponse(
      jsonEncode({
        'translations': [
          {'text': ' 明天见 ', 'billed_characters': 4},
          {'text': '你好', 'model_type_used': 'quality_optimized'},
        ],
      }),
      _items,
    );
    expect(result, {'region-a': '明天见', 'region-b': '你好'});
  });

  test('validates the whole page before sending any billed batch', () async {
    final transport = _Transport((_, _) async => throw StateError('unused'));
    final provider = _provider(transport);
    addTearDown(provider.close);
    final invalid = <List<TranslationText>>[
      [const TranslationText('a', '  ')],
      [const TranslationText('invalid id', '日本語')],
      [const TranslationText('a', '一'), const TranslationText('a', '二')],
      [TranslationText('a', '字' * 8193)],
      List.generate(257, (index) => TranslationText('id$index', '一')),
      List.generate(9, (index) => TranslationText('id$index', '字' * 8000)),
      [
        ...List.generate(25, (index) => TranslationText('id$index', '日本語')),
        const TranslationText('last', ''),
      ],
    ];
    for (final items in invalid) {
      await expectLater(
        provider.translate(items, cancellation: TranslationCancellation()),
        throwsA(_failure('input')),
      );
    }
    expect(transport.requests, isEmpty);
    expect(
      await provider.translate([], cancellation: TranslationCancellation()),
      isEmpty,
    );
    expect(transport.requests, isEmpty);
  });

  test(
    'translates an intact 8192 UTF-16 EPUB selection in one request',
    () async {
      final text = '${'日' * 8190}😀';
      final transport = _Transport((body, _) async {
        expect(body['text'], [text]);
        return TranslationHttpResponse(200, _reply(['完整段落译文']));
      });
      final provider = _provider(transport);
      addTearDown(provider.close);
      expect(
        await provider.translate([
          TranslationText('selection', text),
        ], cancellation: TranslationCancellation()),
        {'selection': '完整段落译文'},
      );
      expect(transport.requests, hasLength(1));
    },
  );

  test(
    'splits sequential batches and bounds encoded Unicode request bytes',
    () async {
      final transport = _Transport((body, _) async {
        final values = (body['text'] as List).cast<String>();
        return TranslationHttpResponse(
          200,
          _reply(values.map((_) => '译文').toList()),
        );
      });
      final provider = _provider(transport);
      addTearDown(provider.close);
      final shortItems = List.generate(
        51,
        (index) => TranslationText('id$index', '日文'),
      );
      final result = await provider.translate(
        shortItems,
        cancellation: TranslationCancellation(),
      );
      expect(result.length, 51);
      expect(
        transport.requests.map(
          (request) => (jsonDecode(request.body)['text'] as List).length,
        ),
        [24, 24, 3],
      );
      transport.requests.clear();
      await provider.translate([
        for (var index = 0; index < 4; index++)
          TranslationText('long$index', 'あ\n' * 4000),
      ], cancellation: TranslationCancellation());
      expect(transport.requests, hasLength(4));
      for (final request in transport.requests) {
        expect(
          utf8.encode(request.body).length,
          lessThanOrEqualTo(DeepLTranslationProvider.maximumRequestBytes),
        );
      }
    },
  );

  test(
    'snapshots inputs so caller mutations cannot change later batches',
    () async {
      final first = Completer<TranslationHttpResponse>();
      final transport = _Transport((body, _) async {
        final texts = body['text'] as List;
        if (texts.length == 24) return first.future;
        expect(texts, ['最後']);
        return TranslationHttpResponse(200, _reply(['最后']));
      });
      final provider = _provider(transport);
      addTearDown(provider.close);
      final input = [
        ...List.generate(24, (index) => TranslationText('id$index', '前')),
        const TranslationText('last', '最後'),
      ];
      final pending = provider.translate(
        input,
        cancellation: TranslationCancellation(),
      );
      input.last = const TranslationText('changed', '別の文');
      input.clear();
      first.complete(
        TranslationHttpResponse(200, _reply(List.filled(24, '前面'))),
      );
      expect((await pending)['last'], '最后');
    },
  );

  for (final status in [403, 413, 429, 456, 503, 302]) {
    test('HTTP $status is sanitized and never automatically retried', () async {
      final transport = _Transport(
        (_, _) async =>
            TranslationHttpResponse(status, 'echo-private-key-and-text'),
      );
      final provider = _provider(transport);
      addTearDown(provider.close);
      await expectLater(
        provider.translate(_items, cancellation: TranslationCancellation()),
        throwsA(
          _failure('http_$status').having(
            (TranslationFailure error) => error.message,
            'redacted message',
            isNot(contains('echo-private-key-and-text')),
          ),
        ),
      );
      expect(transport.requests, hasLength(1));
    });
  }

  test(
    'cancellation rejects late replies and prevents later batches',
    () async {
      final late = Completer<TranslationHttpResponse>();
      final transport = _Transport((_, _) => late.future);
      final provider = _provider(transport);
      addTearDown(provider.close);
      final token = TranslationCancellation();
      final pending = provider.translate(
        List.generate(25, (index) => TranslationText('id$index', '一')),
        cancellation: token,
      );
      final check = expectLater(pending, throwsA(isA<TranslationCancelled>()));
      token.cancel();
      await check;
      late.complete(
        TranslationHttpResponse(200, _reply(List.filled(24, '译文'))),
      );
      await Future<void>.delayed(Duration.zero);
      expect(transport.requests, hasLength(1));
      await expectLater(
        provider.translate(_items, cancellation: token),
        throwsA(isA<TranslationCancelled>()),
      );
      expect(transport.requests, hasLength(1));
    },
  );

  test(
    'timeout cancels the attempt without retrying or cancelling the caller',
    () async {
      final late = Completer<TranslationHttpResponse>();
      var calls = 0;
      late TranslationCancellation attemptToken;
      final transport = _Transport((_, cancellation) {
        calls++;
        if (calls == 1) {
          attemptToken = cancellation;
          return late.future;
        }
        return Future.value(TranslationHttpResponse(200, _reply(['一', '二'])));
      });
      final provider = _provider(
        transport,
        timeout: const Duration(milliseconds: 10),
      );
      addTearDown(provider.close);
      final token = TranslationCancellation();
      await expectLater(
        provider.translate(_items, cancellation: token),
        throwsA(_failure('timeout')),
      );
      expect(token.isCancelled, isFalse);
      expect(attemptToken.isCancelled, isTrue);
      expect(transport.closes, 0);
      expect(transport.requests, hasLength(1));
      expect(
        await provider.translate(
          _items,
          cancellation: TranslationCancellation(),
        ),
        {'region-a': '一', 'region-b': '二'},
      );
      late.complete(TranslationHttpResponse(200, _reply(['一', '二'])));
    },
  );

  test(
    'timeout remains visible when a caller races against cancellation',
    () async {
      final late = Completer<TranslationHttpResponse>();
      var calls = 0;
      late TranslationCancellation firstAttemptToken;
      final transport = _Transport((_, cancellation) {
        calls++;
        if (calls == 1) {
          firstAttemptToken = cancellation;
          return late.future;
        }
        return Future.value(TranslationHttpResponse(200, _reply(['一', '二'])));
      });
      final provider = _provider(
        transport,
        timeout: const Duration(milliseconds: 10),
      );
      addTearDown(provider.close);
      final token = TranslationCancellation();
      final request = Future.any([
        provider.translate(_items, cancellation: token),
        token.whenCancelled.then<Map<String, String>>(
          (_) => throw const TranslationCancelled(),
        ),
      ]);
      await expectLater(
        request,
        throwsA(
          _failure('timeout').having(
            (TranslationFailure error) => error.retryable,
            'can retry explicitly',
            isTrue,
          ),
        ),
      );
      expect(token.isCancelled, isFalse);
      expect(firstAttemptToken.isCancelled, isTrue);
      expect(transport.closes, 0);
      expect(transport.requests, hasLength(1));
      late.complete(TranslationHttpResponse(200, _reply(['一', '二'])));
      expect(await provider.translate(_items, cancellation: token), {
        'region-a': '一',
        'region-b': '二',
      });
    },
  );

  test(
    'closing cancels active work and prevents reuse; parallel calls are rejected',
    () async {
      final late = Completer<TranslationHttpResponse>();
      final transport = _Transport((_, _) => late.future);
      final provider = _provider(transport);
      final pending = provider.translate(
        _items,
        cancellation: TranslationCancellation(),
      );
      final check = expectLater(pending, throwsA(isA<TranslationCancelled>()));
      await expectLater(
        provider.translate(_items, cancellation: TranslationCancellation()),
        throwsA(_failure('busy')),
      );
      provider.close();
      provider.close();
      await check;
      expect(transport.closes, 1);
      await expectLater(
        provider.translate(_items, cancellation: TranslationCancellation()),
        throwsA(isA<TranslationCancelled>()),
      );
      late.complete(TranslationHttpResponse(200, _reply(['一', '二'])));
      expect(transport.requests, hasLength(1));
    },
  );

  test('unknown transport failures cannot expose private details', () async {
    final transport = _Transport(
      (_, _) async => throw StateError('private-key / private-text'),
    );
    final provider = _provider(transport);
    addTearDown(provider.close);
    await expectLater(
      provider.translate(_items, cancellation: TranslationCancellation()),
      throwsA(
        _failure('network').having(
          (TranslationFailure error) => error.message,
          'safe error',
          isNot(contains('private')),
        ),
      ),
    );
    expect(transport.requests, hasLength(1));
  });
}
