import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:test/test.dart';

const phrase = JapaneseLookupRequest(text: '見ちゃった', context: '秘密を見ちゃった。');
const explanation = JapanesePhraseExplanation(
  translation: '不小心看到了',
  reading: 'みちゃった',
  dictionaryForm: '見る',
  partOfSpeech: '动词',
  explanation: '「見てしまった」的口语缩约，可能带有懊悔或意外的语气。',
  example: '例：答えを見ちゃった。／不小心看到了答案。',
  notes: '具体语气仍需结合画面判断。',
);

String envelope(Object? content, {String finish = 'stop'}) => jsonEncode({
  'choices': [
    {
      'finish_reason': finish,
      'message': {'content': content is String ? content : jsonEncode(content)},
    },
  ],
});

final class RecordingTransport implements TranslationHttpTransport {
  RecordingTransport(this.handler);
  final Future<TranslationHttpResponse> Function(Map<String, Object?>) handler;
  final requests = <Map<String, Object?>>[];
  bool closed = false;

  @override
  Future<TranslationHttpResponse> post(
    Uri endpoint, {
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
    required TranslationCancellation cancellation,
  }) {
    final decoded = Map<String, Object?>.from(jsonDecode(body) as Map);
    requests.add(decoded);
    return handler(decoded);
  }

  @override
  void close() => closed = true;
}

ChatCompletionsTranslationProvider create(
  RecordingTransport transport, {
  String endpoint = DeepSeekPreset.endpoint,
  String translationPrompt = TranslationPrompts.defaultTranslation,
  String explanationPrompt = TranslationPrompts.defaultExplanation,
}) => ChatCompletionsTranslationProvider(
  endpoint: Uri.parse(endpoint),
  model: DeepSeekPreset.model,
  apiKey: 'unit-test-placeholder',
  translationPrompt: translationPrompt,
  explanationPrompt: explanationPrompt,
  transport: transport,
);

void main() {
  test(
    'DeepSeek lookup sends only selected text and its supplied context',
    () async {
      final transport = RecordingTransport(
        (_) async =>
            TranslationHttpResponse(200, envelope(explanation.toJson())),
      );
      final provider = create(transport, explanationPrompt: '请面向初学者，简洁解释。');
      addTearDown(provider.close);
      expect(transport.requests, isEmpty);
      final result = await provider.explain(
        phrase,
        cancellation: TranslationCancellation(),
      );
      expect(result.toJson(), explanation.toJson());
      final request = transport.requests.single;
      expect(request['model'], DeepSeekPreset.model);
      expect(request['thinking'], {'type': 'disabled'});
      expect(request['response_format'], {'type': 'json_object'});
      expect(request['max_tokens'], 4096);
      expect(request['stream'], false);
      final messages = request['messages'] as List;
      final system = (messages.first as Map)['content'] as String;
      expect(system, startsWith('请面向初学者，简洁解释。'));
      expect(system, contains('Mandatory response protocol'));
      final data = jsonDecode((messages.last as Map)['content'] as String);
      expect(data, {
        'source_language': 'ja',
        'target_language': 'zh-Hans',
        'text': phrase.text,
        'context': phrase.context,
      });
      expect(request.keys, isNot(contains('tools')));
    },
  );

  test(
    'DeepSeek translation preserves fixed schema after editable prompt',
    () async {
      final transport = RecordingTransport(
        (_) async => TranslationHttpResponse(
          200,
          envelope({
            'translations': [
              {'id': 'a', 'text': '你好'},
            ],
          }),
        ),
      );
      final provider = create(transport, translationPrompt: '请保留角色的敬语。');
      addTearDown(provider.close);
      expect(
        await provider.translate(const [
          TranslationText('a', 'こんにちは'),
        ], cancellation: TranslationCancellation()),
        {'a': '你好'},
      );
      final request = transport.requests.single;
      expect(request['max_tokens'], 16384);
      final system =
          ((request['messages'] as List).first as Map)['content'] as String;
      expect(system, startsWith('请保留角色的敬语。'));
      expect(system, contains('Return every input id exactly once'));
    },
  );

  test(
    'generic endpoints never receive DeepSeek-specific request options',
    () async {
      for (final endpoint in [
        'https://compatible.example/chat/completions',
        'https://api.deepseek.com.attacker.example/chat/completions',
      ]) {
        final transport = RecordingTransport(
          (_) async =>
              TranslationHttpResponse(200, envelope(explanation.toJson())),
        );
        final provider = create(transport, endpoint: endpoint);
        addTearDown(provider.close);
        await provider.explain(phrase, cancellation: TranslationCancellation());
        expect(
          transport.requests.single.keys,
          unorderedEquals(['model', 'stream', 'messages']),
        );
      }
    },
  );

  test(
    'translation identity hashes actual prompt independently of explanation',
    () {
      final transport = RecordingTransport(
        (_) async => throw StateError('idle'),
      );
      final a = create(transport);
      final b = create(transport, translationPrompt: '更口语化地翻译。');
      final c = create(transport, explanationPrompt: '请详解助词。');
      addTearDown(a.close);
      addTearDown(b.close);
      addTearDown(c.close);
      expect(a.engine.cacheKey, isNot(b.engine.cacheKey));
      expect(a.engine.cacheKey, c.engine.cacheKey);
      expect(
        a.engine.cacheKey,
        ChatCompletionsTranslationProvider.engineFor(
          endpoint: Uri.parse(DeepSeekPreset.endpoint),
          model: DeepSeekPreset.model,
        ).cacheKey,
      );
      expect(transport.requests, isEmpty);
    },
  );

  test(
    'explanation identity includes text context endpoint model and prompt',
    () {
      String key({
        String endpoint = DeepSeekPreset.endpoint,
        String model = DeepSeekPreset.model,
        String prompt = TranslationPrompts.defaultExplanation,
        JapaneseLookupRequest request = phrase,
      }) => ChatCompletionsTranslationProvider.explanationCacheKey(
        endpoint: Uri.parse(endpoint),
        model: model,
        request: request,
        explanationPrompt: prompt,
      );
      final baseline = key();
      for (final other in [
        key(endpoint: 'https://other.example/chat/completions'),
        key(model: 'another-model'),
        key(prompt: '用中级日语水平讲解。'),
        key(
          request: const JapaneseLookupRequest(
            text: '見た',
            context: '秘密を見ちゃった。',
          ),
        ),
        key(
          request: const JapaneseLookupRequest(
            text: '見ちゃった',
            context: '見ちゃった！',
          ),
        ),
      ]) {
        expect(other, isNot(baseline));
      }
      expect(key(), baseline);
    },
  );

  test(
    'strict explanation parser rejects missing extra wrong-type and oversized fields',
    () {
      final good = explanation.toJson();
      final missing = Map<String, Object?>.from(good)..remove('reading');
      for (final invalid in [
        missing,
        {...good, 'url': 'invented'},
        {...good, 'reading': 123},
        {...good, 'translation': '   '},
        {...good, 'notes': 'x' * 8001},
        {
          ...good,
          'notes': 'x' * 8000,
          'explanation': 'x' * 8000,
          'example': 'x' * 8000,
        },
      ]) {
        expect(
          () => ChatCompletionsTranslationProvider.decodeExplanationResponse(
            envelope(invalid),
          ),
          throwsA(
            isA<TranslationFailure>().having((e) => e.code, 'code', 'protocol'),
          ),
        );
      }
      expect(JapanesePhraseExplanation.fromJson(good).toJson(), good);
    },
  );

  test(
    'blank JSON-mode content truncated responses and tool responses are rejected',
    () {
      for (final invalid in [
        envelope('   '),
        envelope('```json\n${jsonEncode(explanation.toJson())}\n```'),
        envelope(explanation.toJson(), finish: 'length'),
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {
                'content': jsonEncode(explanation.toJson()),
                'server_tool_calls': [],
              },
            },
          ],
        }),
      ]) {
        expect(
          () => ChatCompletionsTranslationProvider.decodeExplanationResponse(
            invalid,
          ),
          throwsA(isA<TranslationFailure>()),
        );
      }
    },
  );

  test('accepted explanation field bounds remain saveable in vocabulary', () {
    final boundary = const JapanesePhraseExplanation(translation: '译文').toJson()
      ..['reading'] = 'あ' * 4000
      ..['dictionaryForm'] = '辞' * 4000
      ..['partOfSpeech'] = '词' * 1000
      ..['explanation'] = '解' * 8000;
    expect(
      ChatCompletionsTranslationProvider.decodeExplanationResponse(
        envelope(boundary),
      ).toJson(),
      boundary,
    );
    for (final field in ['reading', 'dictionaryForm', 'partOfSpeech']) {
      expect(
        () => ChatCompletionsTranslationProvider.decodeExplanationResponse(
          envelope({...boundary, field: '${boundary[field]}多'}),
        ),
        throwsA(
          isA<TranslationFailure>().having((e) => e.code, 'code', 'protocol'),
        ),
      );
    }
  });

  test(
    'lookup limits and prompt limits fail before any transport work',
    () async {
      final transport = RecordingTransport(
        (_) async => throw StateError('idle'),
      );
      final provider = create(transport);
      addTearDown(provider.close);
      for (final request in [
        const JapaneseLookupRequest(text: '  '),
        JapaneseLookupRequest(text: 'あ' * 1001),
        JapaneseLookupRequest(text: 'あ', context: '文' * 8001),
      ]) {
        await expectLater(
          provider.explain(request, cancellation: TranslationCancellation()),
          throwsA(
            isA<TranslationFailure>().having((e) => e.code, 'code', 'input'),
          ),
        );
      }
      for (final invalid in ['', 'x' * 8001]) {
        expect(
          () => create(transport, explanationPrompt: invalid),
          throwsA(isA<TranslationFailure>()),
        );
        expect(
          () => create(transport, translationPrompt: invalid),
          throwsA(isA<TranslationFailure>()),
        );
      }
      expect(transport.requests, isEmpty);
    },
  );

  test(
    'cancelling lookup suppresses late result and guards simultaneous translation',
    () async {
      final late = Completer<TranslationHttpResponse>();
      final transport = RecordingTransport((_) => late.future);
      final provider = create(transport);
      addTearDown(provider.close);
      final token = TranslationCancellation();
      final pending = provider.explain(phrase, cancellation: token);
      final cancelled = expectLater(
        pending,
        throwsA(isA<TranslationCancelled>()),
      );
      await expectLater(
        provider.translate(const [
          TranslationText('a', '文'),
        ], cancellation: TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>().having((e) => e.code, 'code', 'busy'),
        ),
      );
      token.cancel();
      await cancelled;
      late.complete(
        TranslationHttpResponse(200, envelope(explanation.toJson())),
      );
      await Future<void>.delayed(Duration.zero);
      expect(transport.requests, hasLength(1));
    },
  );

  test(
    'closing provider cancels active lookup and rejects subsequent requests',
    () async {
      final late = Completer<TranslationHttpResponse>();
      final transport = RecordingTransport((_) => late.future);
      final provider = create(transport);
      final pending = provider.explain(
        phrase,
        cancellation: TranslationCancellation(),
      );
      final cancelled = expectLater(
        pending,
        throwsA(isA<TranslationCancelled>()),
      );
      provider.close();
      await cancelled;
      expect(transport.closed, true);
      await expectLater(
        provider.explain(phrase, cancellation: TranslationCancellation()),
        throwsA(isA<TranslationCancelled>()),
      );
      late.complete(
        TranslationHttpResponse(200, envelope(explanation.toJson())),
      );
    },
  );

  test(
    'bad custom-format response is not retried or accepted as an explanation',
    () async {
      final transport = RecordingTransport(
        (_) async => TranslationHttpResponse(
          200,
          envelope({'markdown': 'unstructured answer'}),
        ),
      );
      final provider = create(transport, explanationPrompt: '请用 Markdown 输出。');
      addTearDown(provider.close);
      await expectLater(
        provider.explain(phrase, cancellation: TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>().having((e) => e.code, 'code', 'protocol'),
        ),
      );
      expect(transport.requests, hasLength(1));
    },
  );

  test(
    'lookup reuses sanitized HTTP handling without exposing server text',
    () async {
      final transport = RecordingTransport(
        (_) async =>
            const TranslationHttpResponse(401, 'private key and source text'),
      );
      final provider = create(transport);
      addTearDown(provider.close);
      await expectLater(
        provider.explain(phrase, cancellation: TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>()
              .having((e) => e.code, 'code', 'http_401')
              .having((e) => e.message, 'message', isNot(contains('private'))),
        ),
      );
      expect(transport.requests, hasLength(1));
    },
  );
}
