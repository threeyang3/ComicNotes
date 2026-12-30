import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/translation/japanese_reading_service.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _phrase = JapaneseLookupRequest(text: '見ちゃった', context: '秘密を見ちゃった。');
const _answer = JapanesePhraseExplanation(
  translation: '不小心看到了',
  reading: 'みちゃった',
  explanation: '「見てしまった」的口语缩约。',
);

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'missing resources point to the visible $platform button',
      (_) async {
        final fixture = _Fixture()
          ..apple.status = NativeTranslationStatus.supported;
        addTearDown(fixture.service.close);
        expect(
          prepareTranslationLabel,
          platform == TargetPlatform.android ? '下载本机翻译语言包' : '准备系统语言资源',
        );
        await expectLater(
          fixture.service.translate('去年', TranslationCancellation()),
          throwsA(
            isA<TranslationFailure>().having(
              (error) => error.message,
              'resource action',
              contains(prepareTranslationLabel),
            ),
          ),
        );
        expect(fixture.credentials.reads, isEmpty);
        expect(fixture.apple.translationCalls, 0);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  test(
    'constructing configured service performs no native or paid operation',
    () {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      expect(fixture.credentials.reads, isEmpty);
      expect(fixture.factories, 0);
      expect(fixture.apple.availabilityCalls, 0);
      expect(fixture.apple.translationCalls, 0);
      expect(fixture.apple.prepareCalls, 0);
      expect(fixture.online.calls, 0);
      expect(fixture.deeplFactories, 0);
      expect(fixture.deepl.calls, 0);
      expect(fixture.translationFactories, 0);
      expect(fixture.aiTranslation.calls, 0);
    },
  );

  test(
    'ordinary translation uses native text path even with AI selected',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      expect(
        await fixture.service.translate('見ちゃった', TranslationCancellation()),
        '不小心看到了',
      );
      expect(fixture.apple.lastItems, {'selection': '見ちゃった'});
      expect(fixture.apple.lastRequestId, startsWith('study-'));
      expect(fixture.apple.availabilityCalls, 1);
      expect(fixture.apple.translationCalls, 1);
      expect(fixture.apple.prepareCalls, 0);
      expect(fixture.credentials.reads, isEmpty);
      expect(fixture.factories, 0);
    },
  );

  test(
    'unsupported or unprepared native resources never trigger AI fallback',
    () async {
      for (final status in [
        NativeTranslationStatus.unsupported,
        NativeTranslationStatus.supported,
      ]) {
        final fixture = _Fixture()..apple.status = status;
        addTearDown(fixture.service.close);
        await expectLater(
          fixture.service.translate('見た', TranslationCancellation()),
          throwsA(
            isA<TranslationFailure>().having(
              (e) => e.code,
              'code',
              status == NativeTranslationStatus.supported
                  ? 'resources_not_ready'
                  : 'unsupported',
            ),
          ),
        );
        expect(fixture.apple.translationCalls, 0);
        expect(fixture.apple.prepareCalls, 0);
        expect(fixture.credentials.reads, isEmpty);
        expect(fixture.factories, 0);
      }
    },
  );

  test('explicit preparation is separate from translation and AI', () async {
    final fixture = _Fixture();
    addTearDown(fixture.service.close);
    await fixture.service.prepare(TranslationCancellation());
    expect(fixture.apple.prepareCalls, 1);
    expect(fixture.apple.lastRequestId, startsWith('study-prepare-'));
    expect(fixture.apple.translationCalls, 0);
    expect(fixture.factories, 0);
  });

  test(
    'explicit lookup captures prompts and scoped key then closes provider',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      final result = await fixture.service.explain(
        _phrase,
        TranslationCancellation(),
      );
      expect(result.translation, _answer.translation);
      expect(fixture.factories, 1);
      expect(fixture.factoryConfig!.translationPrompt, '保留敬语层次。');
      expect(fixture.factoryConfig!.explanationPrompt, '解释省略和口语缩约。');
      expect(fixture.factoryKey, 'test-only-secret');
      expect(fixture.credentials.reads, [
        fixture.settings.value.credentialReference,
      ]);
      expect(fixture.online.lastRequest, same(_phrase));
      expect(fixture.online.closed, isTrue);
      expect(fixture.apple.translationCalls, 0);
    },
  );

  test(
    'missing configuration and key stop before constructing paid provider',
    () async {
      final unconfigured = _Fixture(configured: false);
      addTearDown(unconfigured.service.close);
      await expectLater(
        unconfigured.service.explain(_phrase, TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>().having(
            (e) => e.code,
            'code',
            'configuration',
          ),
        ),
      );
      expect(unconfigured.credentials.reads, isEmpty);
      expect(unconfigured.factories, 0);

      final missingKey = _Fixture()..credentials.secret = null;
      addTearDown(missingKey.service.close);
      await expectLater(
        missingKey.service.explain(_phrase, TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>().having(
            (e) => e.code,
            'code',
            'configuration',
          ),
        ),
      );
      expect(missingKey.factories, 0);
    },
  );

  test(
    'closing during credential lookup cannot start a late paid request',
    () async {
      final fixture = _Fixture();
      fixture.credentials.pending = Completer<String?>();
      final operation = fixture.service.explain(
        _phrase,
        TranslationCancellation(),
      );
      final checked = expectLater(
        operation,
        throwsA(isA<TranslationCancelled>()),
      );
      expect(fixture.credentials.reads, hasLength(1));
      fixture.service.close();
      await checked;
      fixture.credentials.pending!.complete('late-test-secret');
      await Future<void>.delayed(Duration.zero);
      expect(fixture.factories, 0);
      await expectLater(
        fixture.service.explain(_phrase, TranslationCancellation()),
        throwsA(isA<TranslationCancelled>()),
      );
    },
  );

  test(
    'cancelled lookup closes provider and ignores its late explanation',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      fixture.online.pending = Completer<JapanesePhraseExplanation>();
      final token = TranslationCancellation();
      final operation = fixture.service.explain(_phrase, token);
      final checked = expectLater(
        operation,
        throwsA(isA<TranslationCancelled>()),
      );
      await fixture.online.started.future;
      token.cancel();
      await checked;
      expect(fixture.online.closed, isTrue);
      fixture.online.pending!.complete(_answer);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.online.calls, 1);
    },
  );

  test(
    'page invalidation rejects late lookup and still closes provider',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      fixture.online.pending = Completer<JapanesePhraseExplanation>();
      final operation = fixture.service.explain(
        _phrase,
        TranslationCancellation(),
      );
      final checked = expectLater(
        operation,
        throwsA(isA<TranslationCancelled>()),
      );
      await fixture.online.started.future;
      fixture.current = false;
      fixture.online.pending!.complete(_answer);
      await checked;
      expect(fixture.online.closed, isTrue);
    },
  );

  test(
    'cancelling native result sends matching cancellation and ignores late text',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      fixture.apple.pendingTranslation = Completer<Map<String, String>>();
      final token = TranslationCancellation();
      final operation = fixture.service.translate('見た', token);
      final checked = expectLater(
        operation,
        throwsA(isA<TranslationCancelled>()),
      );
      await fixture.apple.started.future;
      final requestId = fixture.apple.lastRequestId;
      fixture.service.close();
      await checked;
      expect(token.isCancelled, isTrue);
      expect(fixture.apple.cancelledIds, [requestId]);
      fixture.apple.pendingTranslation!.complete({'selection': '迟到的译文'});
      await Future<void>.delayed(Duration.zero);
      expect(fixture.factories, 0);
    },
  );

  test(
    'invalid text and cancelled tokens never read credentials or native state',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      await expectLater(
        fixture.service.explain(
          const JapaneseLookupRequest(text: '  '),
          TranslationCancellation(),
        ),
        throwsA(isA<TranslationFailure>()),
      );
      final token = TranslationCancellation()..cancel();
      await expectLater(
        fixture.service.explain(_phrase, token),
        throwsA(isA<TranslationCancelled>()),
      );
      await expectLater(
        fixture.service.translate('見る', token),
        throwsA(isA<TranslationCancelled>()),
      );
      await expectLater(
        fixture.service.translateDeepL('見る', token),
        throwsA(isA<TranslationCancelled>()),
      );
      await expectLater(
        fixture.service.translateDeepL('  ', TranslationCancellation()),
        throwsA(isA<TranslationFailure>()),
      );
      expect(fixture.credentials.reads, isEmpty);
      expect(fixture.apple.availabilityCalls, 0);
      expect(fixture.factories, 0);
      expect(fixture.deeplFactories, 0);
    },
  );

  test(
    'explicit DeepL phrase translation uses its own key and selected text',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      fixture.settings.save(
        fixture.settings.value.copyWith(
          deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
        ),
      );
      final token = TranslationCancellation();
      final result = await fixture.service.translateDeepL(_phrase.text, token);
      expect(result, 'DeepL 词句译文');
      expect(fixture.deeplFactories, 1);
      expect(
        fixture.deeplConfig!.deeplEndpoint,
        DeepLTranslationProvider.freeApiEndpoint,
      );
      expect(fixture.deeplKey, 'deepl-test-secret');
      expect(fixture.credentials.reads, [
        fixture.settings.value.deeplCredentialReference,
      ]);
      expect(fixture.deepl.lastItems!.single.id, 'selection');
      expect(fixture.deepl.lastItems!.single.text, _phrase.text);
      expect(fixture.deepl.lastCancellation, same(token));
      expect(fixture.deepl.closed, isTrue);
      expect(
        fixture.settings.value.provider,
        ReadingTranslationProvider.online,
      );
      expect(fixture.factories, 0);
      expect(fixture.online.calls, 0);
      expect(fixture.apple.availabilityCalls, 0);
      expect(fixture.apple.translationCalls, 0);
      expect(fixture.apple.prepareCalls, 0);
    },
  );

  test('missing DeepL key never reuses the AI key or falls back', () async {
    for (final key in [null, '   ']) {
      final fixture = _Fixture()..credentials.deeplSecret = key;
      addTearDown(fixture.service.close);
      await expectLater(
        fixture.service.translateDeepL(_phrase.text, TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>().having(
            (error) => error.code,
            'code',
            'configuration',
          ),
        ),
      );
      expect(fixture.credentials.reads, [
        fixture.settings.value.deeplCredentialReference,
      ]);
      expect(fixture.deeplFactories, 0);
      expect(fixture.factories, 0);
      expect(fixture.apple.availabilityCalls, 0);
      expect(fixture.apple.translationCalls, 0);
    }
  });

  test(
    'cancelling or closing during DeepL key lookup rejects its late key',
    () async {
      for (final close in [false, true]) {
        final fixture = _Fixture();
        addTearDown(fixture.service.close);
        fixture.credentials.pending = Completer<String?>();
        final token = TranslationCancellation();
        final operation = fixture.service.translateDeepL(_phrase.text, token);
        final checked = expectLater(
          operation,
          throwsA(isA<TranslationCancelled>()),
        );
        expect(fixture.credentials.reads, [
          fixture.settings.value.deeplCredentialReference,
        ]);
        if (close) {
          fixture.service.close();
        } else {
          token.cancel();
        }
        await checked;
        fixture.credentials.pending!.complete('late-deepl-key');
        await Future<void>.delayed(Duration.zero);
        expect(token.isCancelled, isTrue);
        expect(fixture.deeplFactories, 0);
        expect(fixture.factories, 0);
        expect(fixture.apple.translationCalls, 0);
      }
    },
  );

  test(
    'cancelling or closing DeepL closes provider and rejects late text',
    () async {
      for (final close in [false, true]) {
        final fixture = _Fixture();
        addTearDown(fixture.service.close);
        fixture.deepl.pending = Completer<Map<String, String>>();
        final token = TranslationCancellation();
        final operation = fixture.service.translateDeepL(_phrase.text, token);
        final checked = expectLater(
          operation,
          throwsA(isA<TranslationCancelled>()),
        );
        await fixture.deepl.started.future;
        if (close) {
          fixture.service.close();
        } else {
          token.cancel();
        }
        await checked;
        expect(token.isCancelled, isTrue);
        expect(fixture.deepl.closed, isTrue);
        fixture.deepl.pending!.complete({'selection': '迟到的 DeepL 译文'});
        await Future<void>.delayed(Duration.zero);
        expect(fixture.deepl.calls, 1);
        expect(fixture.factories, 0);
        expect(fixture.apple.translationCalls, 0);
      }
    },
  );

  test(
    'invalidated phrase source rejects DeepL result and releases provider',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      fixture.deepl.pending = Completer<Map<String, String>>();
      final operation = fixture.service.translateDeepL(
        _phrase.text,
        TranslationCancellation(),
      );
      final checked = expectLater(
        operation,
        throwsA(isA<TranslationCancelled>()),
      );
      await fixture.deepl.started.future;
      fixture.current = false;
      fixture.deepl.pending!.complete({'selection': '旧来源的 DeepL 译文'});
      await checked;
      expect(fixture.deepl.closed, isTrue);
      expect(fixture.deepl.calls, 1);
    },
  );

  test(
    'AI explanation keeps its own service and key with DeepL selected for pages',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      fixture.settings.save(
        fixture.settings.value.copyWith(
          provider: ReadingTranslationProvider.deepl,
        ),
      );
      final result = await fixture.service.explain(
        _phrase,
        TranslationCancellation(),
      );
      expect(result.translation, _answer.translation);
      expect(fixture.factoryKey, 'test-only-secret');
      expect(fixture.factoryConfig!.endpoint, DeepSeekPreset.endpoint);
      expect(fixture.factoryConfig!.explanationPrompt, '解释省略和口语缩约。');
      expect(fixture.credentials.reads, [
        fixture.settings.value.credentialReference,
      ]);
      expect(fixture.online.lastRequest, same(_phrase));
      expect(fixture.online.closed, isTrue);
      expect(fixture.deeplFactories, 0);
      expect(fixture.deepl.calls, 0);
      expect(fixture.apple.translationCalls, 0);
      expect(fixture.settings.value.provider, ReadingTranslationProvider.deepl);
    },
  );

  test(
    'AI plain translation reuses the configured model, prompt and AI key',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      fixture.settings.save(
        fixture.settings.value.copyWith(
          provider: ReadingTranslationProvider.deepl,
        ),
      );
      expect(
        await fixture.service.translateAi(
          '静かな朝だった。',
          TranslationCancellation(),
        ),
        'AI 段落译文',
      );
      expect(fixture.translationFactories, 1);
      expect(fixture.translationConfig!.endpoint, DeepSeekPreset.endpoint);
      expect(fixture.translationConfig!.model, DeepSeekPreset.model);
      expect(fixture.translationConfig!.translationPrompt, '保留敬语层次。');
      expect(fixture.translationKey, 'test-only-secret');
      expect(fixture.credentials.reads, [
        fixture.settings.value.credentialReference,
      ]);
      expect(fixture.aiTranslation.lastItems!.single.text, '静かな朝だった。');
      expect(fixture.aiTranslation.closed, isTrue);
      expect(fixture.online.calls, 0);
      expect(fixture.deepl.calls, 0);
      expect(fixture.apple.translationCalls, 0);
      expect(fixture.settings.value.provider, ReadingTranslationProvider.deepl);
    },
  );

  test(
    'paragraph translation retains the complete 8192 UTF-16 selection',
    () async {
      final text = '${'日' * 8190}😀';
      expect(text.length, 8192);
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      await fixture.service.translate(text, TranslationCancellation());
      await fixture.service.translateDeepL(text, TranslationCancellation());
      await fixture.service.translateAi(text, TranslationCancellation());
      expect(fixture.apple.lastItems, {'selection': text});
      expect(fixture.deepl.lastItems!.single.text, text);
      expect(fixture.aiTranslation.lastItems!.single.text, text);
      expect(fixture.online.calls, 0);
    },
  );

  test(
    'oversized selections and phrase explanations stop before any service access',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.service.close);
      final text = '日' * 8193;
      for (final operation in [
        fixture.service.translate,
        fixture.service.translateDeepL,
        fixture.service.translateAi,
      ]) {
        await expectLater(
          operation(text, TranslationCancellation()),
          throwsA(
            isA<TranslationFailure>().having(
              (error) => error.code,
              'code',
              'input',
            ),
          ),
        );
      }
      await expectLater(
        fixture.service.explain(
          JapaneseLookupRequest(text: '日' * 1001),
          TranslationCancellation(),
        ),
        throwsA(
          isA<TranslationFailure>().having(
            (error) => error.code,
            'code',
            'input',
          ),
        ),
      );
      expect(fixture.credentials.reads, isEmpty);
      expect(fixture.apple.availabilityCalls, 0);
      expect(fixture.translationFactories, 0);
      expect(fixture.factories, 0);
      expect(fixture.deeplFactories, 0);
    },
  );

  test(
    'AI plain translation never falls back when configuration or key is missing',
    () async {
      for (final configured in [false, true]) {
        final fixture = _Fixture(configured: configured)
          ..credentials.secret = null;
        addTearDown(fixture.service.close);
        await expectLater(
          fixture.service.translateAi('日本語', TranslationCancellation()),
          throwsA(
            isA<TranslationFailure>().having(
              (error) => error.code,
              'code',
              'configuration',
            ),
          ),
        );
        expect(fixture.credentials.reads.length, configured ? 1 : 0);
        expect(fixture.translationFactories, 0);
        expect(fixture.deeplFactories, 0);
        expect(fixture.apple.availabilityCalls, 0);
      }
    },
  );

  test(
    'closing while AI translation waits for its key prevents a paid call',
    () async {
      final fixture = _Fixture();
      fixture.credentials.pending = Completer<String?>();
      final token = TranslationCancellation();
      final checked = expectLater(
        fixture.service.translateAi('日本語', token),
        throwsA(isA<TranslationCancelled>()),
      );
      expect(fixture.credentials.reads, hasLength(1));
      fixture.service.close();
      await checked;
      fixture.credentials.pending!.complete('late-secret');
      await Future<void>.delayed(Duration.zero);
      expect(fixture.translationFactories, 0);
      expect(token.isCancelled, isTrue);
    },
  );

  test(
    'cancellation and source invalidation reject late AI paragraph results',
    () async {
      for (final cancel in [false, true]) {
        final fixture = _Fixture();
        addTearDown(fixture.service.close);
        fixture.aiTranslation.pending = Completer<Map<String, String>>();
        final token = TranslationCancellation();
        final checked = expectLater(
          fixture.service.translateAi('日本語', token),
          throwsA(isA<TranslationCancelled>()),
        );
        await fixture.aiTranslation.started.future;
        if (cancel) {
          token.cancel();
        } else {
          fixture.current = false;
        }
        fixture.aiTranslation.pending!.complete({'selection': '迟到的译文'});
        await checked;
        expect(fixture.aiTranslation.closed, isTrue);
        expect(fixture.aiTranslation.calls, 1);
        expect(fixture.deepl.calls, 0);
      }
    },
  );
  test(
    'explicit online operations reload destination prompts and scoped key from another reader',
    () async {
      final work = Directory.systemTemp.createTempSync('manjian-study-reload-');
      final fixture = _Fixture(
        settingsFile: File('${work.path}/translation-settings.json'),
      );
      addTearDown(() {
        fixture.service.close();
        work.deleteSync(recursive: true);
      });
      final other = TranslationSettingsStore(file: fixture.settings.file);
      final latest = other.value.copyWith(
        endpoint: 'https://updated.example/v1/chat/completions',
        model: 'updated-model',
        translationPrompt: '另一阅读器的译文规则。',
        explanationPrompt: '另一阅读器的讲解规则。',
        deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
      );
      other.save(latest);
      expect(fixture.credentials.reads, isEmpty);
      await fixture.service.translateAi('日本語', TranslationCancellation());
      await fixture.service.explain(_phrase, TranslationCancellation());
      await fixture.service.translateDeepL('日本語', TranslationCancellation());
      expect(fixture.translationConfig!.toJson(), latest.toJson());
      expect(fixture.factoryConfig!.toJson(), latest.toJson());
      expect(fixture.deeplConfig!.toJson(), latest.toJson());
      expect(fixture.credentials.reads, [
        latest.credentialReference,
        latest.credentialReference,
        latest.deeplCredentialReference,
      ]);
    },
  );

  test(
    'corrupt shared settings block online operations before any credential lookup',
    () async {
      final work = Directory.systemTemp.createTempSync(
        'manjian-study-corrupt-',
      );
      final file = File('${work.path}/translation-settings.json');
      final fixture = _Fixture(settingsFile: file);
      addTearDown(() {
        fixture.service.close();
        work.deleteSync(recursive: true);
      });
      final previous = fixture.settings.value;
      file.writeAsStringSync('{broken');
      for (final operation in [
        fixture.service.translateAi,
        fixture.service.translateDeepL,
      ]) {
        await expectLater(
          operation('日本語', TranslationCancellation()),
          throwsA(
            isA<TranslationFailure>().having(
              (error) => error.code,
              'code',
              'configuration',
            ),
          ),
        );
      }
      await expectLater(
        fixture.service.explain(_phrase, TranslationCancellation()),
        throwsA(
          isA<TranslationFailure>().having(
            (error) => error.code,
            'code',
            'configuration',
          ),
        ),
      );
      expect(fixture.credentials.reads, isEmpty);
      expect(fixture.translationFactories, 0);
      expect(fixture.factories, 0);
      expect(fixture.deeplFactories, 0);
      expect(fixture.settings.value.toJson(), previous.toJson());
      expect(fixture.settings.loadWarning, isNotNull);
    },
  );
}

final class _Fixture {
  _Fixture({bool configured = true, File? settingsFile})
    : settings = TranslationSettingsStore(file: settingsFile) {
    if (configured) {
      settings.save(
        const TranslationSettings(
          provider: ReadingTranslationProvider.online,
          endpoint: DeepSeekPreset.endpoint,
          model: DeepSeekPreset.model,
          translationPrompt: '保留敬语层次。',
          explanationPrompt: '解释省略和口语缩约。',
        ),
      );
    }
    service = JapaneseReadingService(
      settings: settings,
      credentials: credentials,
      apple: apple,
      isCurrent: () => current,
      lookupFactory: (config, key) {
        factories++;
        factoryConfig = config;
        factoryKey = key;
        return online;
      },
      translationFactory: (config, key) {
        translationFactories++;
        translationConfig = config;
        translationKey = key;
        return aiTranslation;
      },
      deeplFactory: (config, key) {
        deeplFactories++;
        deeplConfig = config;
        deeplKey = key;
        return deepl;
      },
    );
  }

  final TranslationSettingsStore settings;
  final credentials = _Credentials();
  final apple = _Apple();
  final online = _Lookup();
  final deepl = _DeepL();
  final aiTranslation = _DeepL(result: 'AI 段落译文');
  late final JapaneseReadingService service;
  bool current = true;
  int factories = 0;
  TranslationSettings? factoryConfig;
  String? factoryKey;
  int deeplFactories = 0;
  TranslationSettings? deeplConfig;
  String? deeplKey;
  int translationFactories = 0;
  TranslationSettings? translationConfig;
  String? translationKey;
}

final class _Credentials extends KeychainCredentialStore {
  String? secret = 'test-only-secret';
  String? deeplSecret = 'deepl-test-secret';
  Completer<String?>? pending;
  final reads = <String>[];

  @override
  Future<String?> readSecret(String reference) {
    reads.add(reference);
    return pending?.future ??
        Future.value(
          reference.startsWith('comicnotes/translation/deepl/')
              ? deeplSecret
              : secret,
        );
  }
}

final class _Lookup implements JapaneseLookupProvider {
  Completer<JapanesePhraseExplanation>? pending;
  final started = Completer<void>();
  JapaneseLookupRequest? lastRequest;
  int calls = 0;
  bool closed = false;

  @override
  Future<JapanesePhraseExplanation> explain(
    JapaneseLookupRequest request, {
    required TranslationCancellation cancellation,
  }) {
    calls++;
    lastRequest = request;
    if (!started.isCompleted) started.complete();
    return pending?.future ?? Future.value(_answer);
  }

  @override
  void close() => closed = true;
}

final class _DeepL implements TranslationProvider {
  _DeepL({this.result = 'DeepL 词句译文'});
  final String result;
  @override
  final engine = const TranslationEngine(
    id: 'deepl-test',
    model: 'test',
    promptVersion: '1',
  );
  Completer<Map<String, String>>? pending;
  final started = Completer<void>();
  List<TranslationText>? lastItems;
  TranslationCancellation? lastCancellation;
  int calls = 0;
  bool closed = false;

  @override
  Future<Map<String, String>> translate(
    List<TranslationText> items, {
    required TranslationCancellation cancellation,
  }) {
    calls++;
    lastItems = List.of(items);
    lastCancellation = cancellation;
    if (!started.isCompleted) started.complete();
    return pending?.future ?? Future.value({'selection': result});
  }

  @override
  void close() => closed = true;
}

final class _Apple extends NativeTranslation {
  NativeTranslationStatus status = NativeTranslationStatus.installed;
  int availabilityCalls = 0, translationCalls = 0, prepareCalls = 0;
  Map<String, String>? lastItems;
  String? lastRequestId;
  final cancelledIds = <String?>[];
  final started = Completer<void>();
  Completer<Map<String, String>>? pendingTranslation;

  @override
  Future<NativeTranslationAvailability> availability({
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
  }) async {
    availabilityCalls++;
    return NativeTranslationAvailability(status: status, message: '测试系统不支持');
  }

  @override
  Future<Map<String, String>> translate({
    required Map<String, String> items,
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
    String? requestId,
  }) {
    translationCalls++;
    lastItems = items;
    lastRequestId = requestId;
    if (!started.isCompleted) started.complete();
    return pendingTranslation?.future ?? Future.value({'selection': '不小心看到了'});
  }

  @override
  Future<void> prepare({
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
    String? requestId,
  }) async {
    prepareCalls++;
    lastRequestId = requestId;
  }

  @override
  Future<void> cancel([String? requestId]) async => cancelledIds.add(requestId);
}
