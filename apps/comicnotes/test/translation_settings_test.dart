import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/translation/translation_configuration.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter_test/flutter_test.dart';

const _configured = TranslationSettings(
  provider: ReadingTranslationProvider.online,
  endpoint: DeepSeekPreset.endpoint,
  model: DeepSeekPreset.model,
  translationPrompt: '保留人物口吻和敬语。',
  explanationPrompt: '面向初学者，讲解活用和省略。',
);

void main() {
  test(
    'v1 settings retain destination and gain default prompts without network',
    () {
      final file = _temporarySettings();
      file.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'provider': 'online',
          'endpoint': DeepSeekPreset.endpoint,
          'model': DeepSeekPreset.model,
        }),
      );
      final settings = TranslationSettingsStore(file: file);
      expect(settings.loadWarning, isNull);
      expect(settings.value.provider, ReadingTranslationProvider.online);
      expect(settings.value.endpoint, DeepSeekPreset.endpoint);
      expect(
        settings.value.translationPrompt,
        TranslationPrompts.defaultTranslation,
      );
      expect(
        settings.value.explanationPrompt,
        TranslationPrompts.defaultExplanation,
      );
      expect((jsonDecode(file.readAsStringSync()) as Map)['version'], 1);
      settings.save(settings.value);
      expect((jsonDecode(file.readAsStringSync()) as Map)['version'], 3);
      expect(
        settings.value.deeplEndpoint,
        DeepLTranslationProvider.apiEndpoint,
      );
    },
  );

  test(
    'custom prompts persist exactly and remain distinct from provider choice',
    () {
      final file = _temporarySettings();
      final original = _configured.copyWith(
        translationPrompt: '保留敬语。\n原文有疑点时不要编造。',
        explanationPrompt: '先解释语境，再给一个例句。\n例句须有中文。',
      );
      final settings = TranslationSettingsStore(file: file)..save(original);
      settings.save(
        settings.value.copyWith(provider: ReadingTranslationProvider.apple),
      );
      final reopened = TranslationSettingsStore(file: file);
      expect(reopened.loadWarning, isNull);
      expect(reopened.value.translationPrompt, original.translationPrompt);
      expect(reopened.value.explanationPrompt, original.explanationPrompt);
      expect(reopened.value.provider, ReadingTranslationProvider.apple);
      expect(reopened.value.endpoint, original.endpoint);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    },
  );

  test('maximum-size non-ASCII prompt settings can be read after saving', () {
    final file = _temporarySettings();
    final original = _configured.copyWith(
      translationPrompt: '译' * TranslationPrompts.maximumCharacters,
      explanationPrompt: '解' * TranslationPrompts.maximumCharacters,
    );
    TranslationSettingsStore(file: file).save(original);
    final reopened = TranslationSettingsStore(file: file);
    expect(reopened.loadWarning, isNull);
    expect(reopened.value.translationPrompt, original.translationPrompt);
    expect(reopened.value.explanationPrompt, original.explanationPrompt);
  });

  test(
    'invalid saved prompt reports warning and loads safe built-in defaults',
    () {
      final file = _temporarySettings();
      file.writeAsStringSync(
        jsonEncode({..._configured.toJson(), 'explanationPrompt': ''}),
      );
      final settings = TranslationSettingsStore(file: file);
      expect(settings.loadWarning, isNotNull);
      expect(settings.value.onlineConfigured, isFalse);
      expect(
        settings.value.explanationPrompt,
        TranslationPrompts.defaultExplanation,
      );
    },
  );

  test(
    'prompt changes invalidate only the matching machine translation identity',
    () {
      final baseline = _configured.engine.cacheKey;
      expect(
        _configured.copyWith(translationPrompt: '请自然地翻译。').engine.cacheKey,
        isNot(baseline),
      );
      expect(
        _configured.copyWith(explanationPrompt: '请详细讲解。').engine.cacheKey,
        baseline,
      );
      expect(
        _configured.engine.cacheKey,
        ChatCompletionsTranslationProvider.engineFor(
          endpoint: Uri.parse(_configured.endpoint),
          model: _configured.model,
          translationPrompt: _configured.translationPrompt,
        ).cacheKey,
      );
      final apple = _configured.copyWith(
        provider: ReadingTranslationProvider.apple,
      );
      expect(
        apple.copyWith(translationPrompt: '另一套提示词。').engine.cacheKey,
        apple.engine.cacheKey,
      );
      expect(
        _configured.copyWith(translationPrompt: '另一套提示词。').credentialReference,
        _configured.credentialReference,
      );
    },
  );

  test('malformed saved endpoint does not break cache engine selection', () {
    final file = _temporarySettings();
    file.writeAsStringSync(
      jsonEncode({..._configured.toJson(), 'endpoint': 'https://['}),
    );
    final settings = TranslationSettingsStore(file: file);
    expect(settings.loadWarning, isNotNull);
    expect(settings.value.onlineConfigured, isFalse);
    expect(settings.value.engine.id, 'apple-translation');
  });

  test('invalid prompt cannot replace in-memory or persisted settings', () {
    final file = _temporarySettings();
    final settings = TranslationSettingsStore(file: file)..save(_configured);
    final saved = file.readAsStringSync();
    for (final invalid in [
      _configured.copyWith(translationPrompt: '   '),
      _configured.copyWith(explanationPrompt: 'x' * 8001),
    ]) {
      expect(() => settings.save(invalid), throwsA(isA<TranslationFailure>()));
      expect(settings.value.toJson(), _configured.toJson());
      expect(file.readAsStringSync(), saved);
    }
  });

  test(
    'configuration persists editable prompts and keeps API key out of JSON',
    () async {
      final file = _temporarySettings();
      final settings = TranslationSettingsStore(file: file);
      final credentials = _Credentials();
      await configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: const OnlineTranslationConfiguration(
          endpoint: '  ${DeepSeekPreset.endpoint}  ',
          model: '  ${DeepSeekPreset.model}  ',
          translationPrompt: '保留敬语。\n译文自然。',
          explanationPrompt: '用简短例句讲解缩约。',
          apiKey: 'test-only-saved-secret',
        ),
      );
      expect(settings.value.endpoint, DeepSeekPreset.endpoint);
      expect(settings.value.model, DeepSeekPreset.model);
      expect(settings.value.provider, ReadingTranslationProvider.apple);
      expect(settings.value.translationPrompt, '保留敬语。\n译文自然。');
      expect(settings.value.explanationPrompt, '用简短例句讲解缩约。');
      expect(credentials.values, {
        settings.value.credentialReference: 'test-only-saved-secret',
      });
      expect(
        file.readAsStringSync(),
        isNot(contains('test-only-saved-secret')),
      );
      expect(
        settings.value.toJson().keys,
        unorderedEquals([
          'version',
          'provider',
          'endpoint',
          'model',
          'deeplEndpoint',
          'translationPrompt',
          'explanationPrompt',
        ]),
      );
      final reopened = TranslationSettingsStore(file: file);
      expect(reopened.value.toJson(), settings.value.toJson());
    },
  );

  test('new endpoint cannot silently reuse old destination key', () async {
    final settings = TranslationSettingsStore()..save(_configured);
    final credentials = _Credentials()
      ..values[_configured.credentialReference] = 'old-server-test-key';
    const nextEndpoint = 'https://another.example/v1/chat/completions';
    final next = _configured.copyWith(endpoint: nextEndpoint);
    await expectLater(
      configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: _edit(next),
      ),
      throwsA(
        isA<TranslationFailure>().having(
          (e) => e.code,
          'code',
          'configuration',
        ),
      ),
    );
    expect(settings.value.endpoint, DeepSeekPreset.endpoint);
    expect(credentials.reads, [next.credentialReference]);
    expect(credentials.writes, isEmpty);
    await configureTranslationService(
      settings: settings,
      credentials: credentials,
      edit: _edit(next, apiKey: 'new-server-test-key'),
    );
    expect(
      credentials.values[_configured.credentialReference],
      'old-server-test-key',
    );
    expect(credentials.values[next.credentialReference], 'new-server-test-key');
    expect(settings.value.translationPrompt, _configured.translationPrompt);
    expect(settings.value.explanationPrompt, _configured.explanationPrompt);
  });

  test(
    'editing prompts reuses scoped key and preserves both prompt edits',
    () async {
      final settings = TranslationSettingsStore()..save(_configured);
      final credentials = _Credentials()
        ..values[_configured.credentialReference] = 'existing-test-key';
      final edited = _configured.copyWith(
        translationPrompt: '人名保留原文，译文自然。',
        explanationPrompt: '先说明词义，再讲解语法。',
      );
      await configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: _edit(edited),
      );
      expect(settings.value.toJson(), edited.toJson());
      expect(credentials.writes, isEmpty);
      expect(credentials.reads, [_configured.credentialReference]);
    },
  );

  test(
    'saving AI settings retains a provider choice made during credential lookup',
    () async {
      final settings = TranslationSettingsStore()..save(_configured);
      final credentials = _Credentials()..pendingRead = Completer<String?>();
      final operation = configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: _edit(_configured.copyWith(explanationPrompt: '优先说明语境。')),
      );
      settings.save(
        settings.value.copyWith(provider: ReadingTranslationProvider.apple),
      );
      credentials.pendingRead!.complete('saved-test-key');
      await operation;
      expect(settings.value.provider, ReadingTranslationProvider.apple);
      expect(settings.value.explanationPrompt, '优先说明语境。');
    },
  );

  test(
    'deleting a saved key targets the opened settings form destination',
    () async {
      final newer = _configured.copyWith(
        endpoint: 'https://another.example/v1/chat/completions',
      );
      final settings = TranslationSettingsStore()..save(newer);
      final credentials = _Credentials()
        ..values[_configured.credentialReference] = 'original-test-key'
        ..values[newer.credentialReference] = 'newer-test-key';
      await configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: OnlineTranslationConfiguration(
          endpoint: _configured.endpoint,
          model: _configured.model,
          translationPrompt: _configured.translationPrompt,
          explanationPrompt: _configured.explanationPrompt,
          deleteKey: true,
        ),
      );
      expect(
        credentials.values.containsKey(_configured.credentialReference),
        isFalse,
      );
      expect(credentials.values[newer.credentialReference], 'newer-test-key');
      expect(settings.value.toJson(), newer.toJson());
    },
  );

  test(
    'invalid configuration prompt cannot save key or change settings',
    () async {
      final settings = TranslationSettingsStore()..save(_configured);
      final credentials = _Credentials();
      await expectLater(
        configureTranslationService(
          settings: settings,
          credentials: credentials,
          edit: _edit(
            _configured.copyWith(explanationPrompt: ''),
            apiKey: 'must-not-save',
          ),
        ),
        throwsA(isA<TranslationFailure>()),
      );
      expect(settings.value.toJson(), _configured.toJson());
      expect(credentials.writes, isEmpty);
      expect(credentials.reads, isEmpty);
    },
  );

  test(
    'closed settings view does not apply late credential response',
    () async {
      final settings = TranslationSettingsStore()..save(_configured);
      final credentials = _Credentials()..pendingRead = Completer<String?>();
      var current = true;
      final operation = configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: _edit(_configured.copyWith(translationPrompt: '尚未保存的修改。')),
        isCurrent: () => current,
      );
      current = false;
      credentials.pendingRead!.complete('existing-test-key');
      await operation;
      expect(settings.value.toJson(), _configured.toJson());
      expect(credentials.writes, isEmpty);
    },
  );

  test(
    'preferences file factory keeps tests in their explicitly supplied directory',
    () {
      final file = _temporarySettings();
      final preferences = File('${file.parent.path}/reader-preferences.json');
      final settings = TranslationSettingsStore.forPreferencesFile(preferences);
      expect(settings.file!.parent.path, file.parent.path);
      expect(settings.file!.path, endsWith('/translation-settings.json'));
      final memory = TranslationSettingsStore.forPreferencesFile(null);
      memory.save(_configured);
      expect(memory.file, isNull);
    },
  );

  test(
    'v2 migration preserves AI settings and starts with a separate DeepL endpoint',
    () {
      final file = _temporarySettings();
      final old = {..._configured.toJson(), 'version': 2}
        ..remove('deeplEndpoint');
      file.writeAsStringSync(jsonEncode(old));
      final settings = TranslationSettingsStore(file: file);
      expect(settings.loadWarning, isNull);
      expect(settings.value.provider, ReadingTranslationProvider.online);
      expect(settings.value.endpoint, _configured.endpoint);
      expect(settings.value.model, _configured.model);
      expect(settings.value.translationPrompt, _configured.translationPrompt);
      expect(settings.value.explanationPrompt, _configured.explanationPrompt);
      expect(
        settings.value.deeplEndpoint,
        DeepLTranslationProvider.apiEndpoint,
      );
      expect(
        settings.value.credentialReference,
        _configured.credentialReference,
      );
      expect((jsonDecode(file.readAsStringSync()) as Map)['version'], 2);
      settings.save(
        settings.value.copyWith(provider: ReadingTranslationProvider.deepl),
      );
      final reopened = TranslationSettingsStore(file: file);
      expect(reopened.value.provider, ReadingTranslationProvider.deepl);
      expect(reopened.value.endpoint, _configured.endpoint);
      expect((jsonDecode(file.readAsStringSync()) as Map)['version'], 3);
    },
  );

  test('DeepL engine and key identity are independent of AI settings', () {
    final standard = _configured.copyWith(
      provider: ReadingTranslationProvider.deepl,
    );
    final changedAi = standard.copyWith(
      endpoint: 'https://another.example/v1/chat/completions',
      model: 'another-model',
      translationPrompt: '另一套翻译提示词。',
      explanationPrompt: '另一套讲解提示词。',
    );
    expect(changedAi.engine.cacheKey, standard.engine.cacheKey);
    expect(
      changedAi.deeplCredentialReference,
      standard.deeplCredentialReference,
    );
    expect(standard.engine.cacheKey, isNot(_configured.engine.cacheKey));
    expect(
      standard.engine.cacheKey,
      isNot(const TranslationSettings().engine.cacheKey),
    );
    expect(
      standard.engine.cacheKey,
      DeepLTranslationProvider.engineFor(
        endpoint: Uri.parse(standard.deeplEndpoint),
      ).cacheKey,
    );
    final free = standard.copyWith(
      deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
    );
    expect(free.engine.cacheKey, isNot(standard.engine.cacheKey));
    expect(
      free.deeplCredentialReference,
      isNot(standard.deeplCredentialReference),
    );
    final sameUrl = standard.copyWith(endpoint: standard.deeplEndpoint);
    expect(
      sameUrl.deeplCredentialReference,
      isNot(sameUrl.credentialReference),
    );
  });

  test('DeepL endpoint validation protects saved and loaded settings', () {
    final file = _temporarySettings();
    final settings = TranslationSettingsStore(file: file)..save(_configured);
    final saved = file.readAsStringSync();
    for (final endpoint in [
      'https://api.deepl.com.evil.example/v2/translate',
      'http://api.deepl.com/v2/translate',
      'https://api.deepl.com/v2/translate?auth_key=secret',
      'https://[',
    ]) {
      expect(
        () => settings.save(_configured.copyWith(deeplEndpoint: endpoint)),
        throwsA(isA<TranslationFailure>()),
      );
      expect(settings.value.toJson(), _configured.toJson());
      expect(file.readAsStringSync(), saved);
      file.writeAsStringSync(
        jsonEncode({..._configured.toJson(), 'deeplEndpoint': endpoint}),
      );
      final invalid = TranslationSettingsStore(file: file);
      expect(invalid.loadWarning, isNotNull);
      expect(invalid.value.provider, ReadingTranslationProvider.apple);
      expect(invalid.value.deeplEndpoint, DeepLTranslationProvider.apiEndpoint);
      file.writeAsStringSync(saved);
    }
  });

  test(
    'DeepL configuration persists only its endpoint and scoped key',
    () async {
      final file = _temporarySettings();
      final settings = TranslationSettingsStore(file: file)..save(_configured);
      final credentials = _Credentials()
        ..values[_configured.credentialReference] = 'ai-test-key';
      await configureDeepLService(
        settings: settings,
        credentials: credentials,
        edit: const DeepLTranslationConfiguration(
          endpoint: '  ${DeepLTranslationProvider.freeApiEndpoint}  ',
          apiKey: '  deepl-test-key:fx  ',
        ),
      );
      final expected = _configured.copyWith(
        deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
      );
      expect(settings.value.toJson(), expected.toJson());
      expect(credentials.values, {
        _configured.credentialReference: 'ai-test-key',
        expected.deeplCredentialReference: 'deepl-test-key:fx',
      });
      expect(await hasDeepLCredential(settings.value, credentials), isTrue);
      expect(file.readAsStringSync(), isNot(contains('deepl-test-key')));
      expect(file.readAsStringSync(), isNot(contains('ai-test-key')));
      final reopened = TranslationSettingsStore(file: file);
      expect(reopened.loadWarning, isNull);
      expect(reopened.value.toJson(), expected.toJson());
    },
  );

  test('DeepL cannot reuse the other endpoint or AI key', () async {
    final settings = TranslationSettingsStore()..save(_configured);
    final free = _configured.copyWith(
      deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
    );
    final credentials = _Credentials()
      ..values[_configured.credentialReference] = 'ai-test-key'
      ..values[free.deeplCredentialReference] = 'free-test-key:fx';
    await expectLater(
      configureDeepLService(
        settings: settings,
        credentials: credentials,
        edit: const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.apiEndpoint,
        ),
      ),
      throwsA(isA<TranslationFailure>()),
    );
    expect(credentials.reads, [_configured.deeplCredentialReference]);
    expect(credentials.writes, isEmpty);
    expect(settings.value.toJson(), _configured.toJson());
    await configureDeepLService(
      settings: settings,
      credentials: credentials,
      edit: const DeepLTranslationConfiguration(
        endpoint: DeepLTranslationProvider.freeApiEndpoint,
      ),
    );
    expect(
      settings.value.deeplEndpoint,
      DeepLTranslationProvider.freeApiEndpoint,
    );
    expect(credentials.writes, isEmpty);
  });

  test('deleting a DeepL key targets only the form endpoint', () async {
    final free = _configured.copyWith(
      deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
    );
    final settings = TranslationSettingsStore()..save(free);
    final credentials = _Credentials()
      ..values[_configured.credentialReference] = 'ai-test-key'
      ..values[_configured.deeplCredentialReference] = 'standard-test-key'
      ..values[free.deeplCredentialReference] = 'free-test-key:fx';
    await configureDeepLService(
      settings: settings,
      credentials: credentials,
      edit: const DeepLTranslationConfiguration(
        endpoint: DeepLTranslationProvider.apiEndpoint,
        deleteKey: true,
      ),
    );
    expect(credentials.values, {
      _configured.credentialReference: 'ai-test-key',
      free.deeplCredentialReference: 'free-test-key:fx',
    });
    expect(settings.value.toJson(), free.toJson());
  });

  test(
    'an AI save merges without overwriting a concurrent DeepL edit',
    () async {
      final settings = TranslationSettingsStore()..save(_configured);
      final credentials = _Credentials()..pendingRead = Completer<String?>();
      final pendingAi = configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: _edit(_configured.copyWith(translationPrompt: '新 AI 翻译提示词。')),
      );
      await configureDeepLService(
        settings: settings,
        credentials: credentials,
        edit: const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.freeApiEndpoint,
          apiKey: 'free-test-key:fx',
        ),
      );
      settings.save(
        settings.value.copyWith(provider: ReadingTranslationProvider.deepl),
      );
      credentials.pendingRead!.complete('ai-test-key');
      await pendingAi;
      expect(settings.value.provider, ReadingTranslationProvider.deepl);
      expect(
        settings.value.deeplEndpoint,
        DeepLTranslationProvider.freeApiEndpoint,
      );
      expect(settings.value.translationPrompt, '新 AI 翻译提示词。');
      expect(
        credentials.values[settings.value.deeplCredentialReference],
        'free-test-key:fx',
      );
    },
  );

  test(
    'a DeepL save merges without overwriting a concurrent AI edit',
    () async {
      final settings = TranslationSettingsStore()..save(_configured);
      final credentials = _Credentials()..pendingRead = Completer<String?>();
      final pendingDeepL = configureDeepLService(
        settings: settings,
        credentials: credentials,
        edit: const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.freeApiEndpoint,
        ),
      );
      final nextAi = _configured.copyWith(
        endpoint: 'https://another.example/v1/chat/completions',
        model: 'new-ai-model',
        translationPrompt: '新的翻译规则。',
        explanationPrompt: '新的讲解规则。',
      );
      await configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: _edit(nextAi, apiKey: 'new-ai-test-key'),
      );
      settings.save(
        settings.value.copyWith(provider: ReadingTranslationProvider.apple),
      );
      credentials.pendingRead!.complete('free-test-key:fx');
      await pendingDeepL;
      expect(
        settings.value.toJson(),
        nextAi
            .copyWith(
              provider: ReadingTranslationProvider.apple,
              deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
            )
            .toJson(),
      );
    },
  );

  test('closed DeepL settings do not apply a late credential result', () async {
    final settings = TranslationSettingsStore()..save(_configured);
    final credentials = _Credentials()..pendingRead = Completer<String?>();
    var current = true;
    final pending = configureDeepLService(
      settings: settings,
      credentials: credentials,
      edit: const DeepLTranslationConfiguration(
        endpoint: DeepLTranslationProvider.freeApiEndpoint,
      ),
      isCurrent: () => current,
    );
    current = false;
    credentials.pendingRead!.complete('free-test-key:fx');
    await pending;
    expect(settings.value.toJson(), _configured.toJson());
    expect(credentials.writes, isEmpty);
    final reads = credentials.reads.length;
    await configureDeepLService(
      settings: settings,
      credentials: credentials,
      edit: const DeepLTranslationConfiguration(
        endpoint: DeepLTranslationProvider.apiEndpoint,
        apiKey: 'must-not-save',
      ),
      isCurrent: () => false,
    );
    expect(credentials.writes, isEmpty);
    expect(credentials.reads, hasLength(reads));
  });

  test(
    'invalid DeepL endpoint or key cannot mutate credentials or settings',
    () async {
      final settings = TranslationSettingsStore()..save(_configured);
      final credentials = _Credentials();
      for (final edit in [
        const DeepLTranslationConfiguration(
          endpoint: 'https://api.deepl.com.evil.example/v2/translate',
          apiKey: 'must-not-send',
        ),
        const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.apiEndpoint,
          apiKey: 'bad\nkey',
        ),
        const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.apiEndpoint,
          apiKey: 'bad key',
        ),
        const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.apiEndpoint,
          apiKey: '非密钥',
        ),
        DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.apiEndpoint,
          apiKey: 'x' * 4097,
        ),
      ]) {
        await expectLater(
          configureDeepLService(
            settings: settings,
            credentials: credentials,
            edit: edit,
          ),
          throwsA(isA<TranslationFailure>()),
        );
      }
      expect(credentials.reads, isEmpty);
      expect(credentials.writes, isEmpty);
      expect(settings.value.toJson(), _configured.toJson());
    },
  );

  test(
    'equivalent official DeepL URLs share keys and cache identities',
    () async {
      for (final (address, canonical) in [
        (
          'HTTPS://API.DEEPL.COM/v2/translate',
          DeepLTranslationProvider.apiEndpoint,
        ),
        (
          'https://api.deepl.com:443/v2/translate',
          DeepLTranslationProvider.apiEndpoint,
        ),
        (
          'HTTPS://API-FREE.DEEPL.COM:443/v2/translate',
          DeepLTranslationProvider.freeApiEndpoint,
        ),
      ]) {
        final canonicalSettings = _configured.copyWith(
          provider: ReadingTranslationProvider.deepl,
          deeplEndpoint: canonical,
        );
        final equivalent = canonicalSettings.copyWith(deeplEndpoint: address);
        expect(TranslationSettings.canonicalDeepLEndpoint(address), canonical);
        expect(
          equivalent.deeplCredentialReference,
          canonicalSettings.deeplCredentialReference,
        );
        expect(equivalent.engine.cacheKey, canonicalSettings.engine.cacheKey);

        final settings = TranslationSettingsStore()..save(_configured);
        final credentials = _Credentials()
          ..values[canonicalSettings.deeplCredentialReference] =
              'deepl-existing-key'
          ..values[_configured.credentialReference] = 'ai-existing-key';
        await configureDeepLService(
          settings: settings,
          credentials: credentials,
          edit: DeepLTranslationConfiguration(endpoint: address),
        );
        expect(credentials.reads, [canonicalSettings.deeplCredentialReference]);
        expect(credentials.writes, isEmpty);
        expect(settings.value.deeplEndpoint, canonical);
        expect(settings.value.provider, _configured.provider);
        await configureDeepLService(
          settings: settings,
          credentials: credentials,
          edit: DeepLTranslationConfiguration(
            endpoint: address,
            deleteKey: true,
          ),
        );
        expect(
          credentials.values.containsKey(
            canonicalSettings.deeplCredentialReference,
          ),
          isFalse,
        );
        expect(
          credentials.values[_configured.credentialReference],
          'ai-existing-key',
        );
      }
    },
  );

  test('v3 reading and saving normalize equivalent DeepL endpoint URLs', () {
    for (final (address, canonical) in [
      (
        'HTTPS://API.DEEPL.COM:443/v2/translate',
        DeepLTranslationProvider.apiEndpoint,
      ),
      (
        'HTTPS://API-FREE.DEEPL.COM:443/v2/translate',
        DeepLTranslationProvider.freeApiEndpoint,
      ),
    ]) {
      final file = _temporarySettings();
      final raw = _configured.copyWith(
        provider: ReadingTranslationProvider.deepl,
        deeplEndpoint: address,
      );
      file.writeAsStringSync(jsonEncode(raw.toJson()));
      final settings = TranslationSettingsStore(file: file);
      expect(settings.loadWarning, isNull);
      expect(settings.value.deeplEndpoint, canonical);
      expect(settings.value.provider, ReadingTranslationProvider.deepl);
      expect(settings.value.translationPrompt, raw.translationPrompt);
      expect(settings.value.explanationPrompt, raw.explanationPrompt);

      settings.save(raw);
      expect(settings.value.deeplEndpoint, canonical);
      final persisted = jsonDecode(file.readAsStringSync()) as Map;
      expect(persisted['version'], 3);
      expect(persisted['deeplEndpoint'], canonical);
      final reopened = TranslationSettingsStore(file: file);
      expect(reopened.loadWarning, isNull);
      expect(reopened.value.deeplEndpoint, canonical);
      expect(
        reopened.value.deeplCredentialReference,
        raw.deeplCredentialReference,
      );
      expect(reopened.value.engine.cacheKey, raw.engine.cacheKey);
    }
  });
  test(
    'reload preserves in-memory previews and refreshes an existing file-backed store',
    () {
      final memory = TranslationSettingsStore()..save(_configured);
      memory.reload();
      expect(memory.value.toJson(), _configured.toJson());

      final file = _temporarySettings();
      final first = TranslationSettingsStore(file: file)..save(_configured);
      final second = TranslationSettingsStore(file: file);
      final latest = _configured.copyWith(
        provider: ReadingTranslationProvider.deepl,
        endpoint: 'https://new.example/v1/chat/completions',
        model: 'new-model',
        translationPrompt: '新窗口的翻译提示词。',
      );
      second.save(latest);
      expect(first.value.endpoint, _configured.endpoint);
      first.reload();
      expect(first.value.toJson(), latest.toJson());
      expect(first.loadWarning, isNull);
      file.deleteSync();
      first.reload();
      expect(first.value.toJson(), const TranslationSettings().toJson());
      expect(first.loadWarning, isNull);
    },
  );

  test(
    'corrupt reload retains the last valid snapshot and reports repair warning',
    () {
      final file = _temporarySettings();
      final settings = TranslationSettingsStore(file: file)..save(_configured);
      file.writeAsStringSync('{broken');
      settings.reload();
      expect(settings.loadWarning, isNotNull);
      expect(settings.value.toJson(), _configured.toJson());
      expect(file.readAsStringSync(), '{broken');
      settings.save(settings.value);
      settings.reload();
      expect(settings.loadWarning, isNull);
      expect(settings.value.toJson(), _configured.toJson());
    },
  );

  test(
    'stale file-backed DeepL configuration starts from latest AI settings',
    () async {
      final file = _temporarySettings();
      final first = TranslationSettingsStore(file: file)..save(_configured);
      final second = TranslationSettingsStore(file: file);
      final latest = _configured.copyWith(
        endpoint: 'https://new.example/v1/chat/completions',
        model: 'new-model',
        translationPrompt: '新窗口的翻译提示词。',
        explanationPrompt: '新窗口的讲解提示词。',
      );
      first.save(latest);
      await configureDeepLService(
        settings: second,
        credentials: _Credentials(),
        edit: const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.freeApiEndpoint,
          apiKey: 'free-test-key:fx',
        ),
      );
      final persisted = TranslationSettingsStore(file: file).value;
      expect(
        persisted.toJson(),
        latest
            .copyWith(deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint)
            .toJson(),
      );
    },
  );

  test(
    'AI save reloads other-window DeepL and provider changes after waiting for Keychain',
    () async {
      final file = _temporarySettings();
      final first = TranslationSettingsStore(file: file)..save(_configured);
      final second = TranslationSettingsStore(file: file);
      final credentials = _Credentials()..pendingRead = Completer<String?>();
      final pending = configureTranslationService(
        settings: first,
        credentials: credentials,
        edit: _edit(_configured.copyWith(translationPrompt: '此窗口的显式修改。')),
      );
      await configureDeepLService(
        settings: second,
        credentials: _Credentials(),
        edit: const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.freeApiEndpoint,
          apiKey: 'free-test-key:fx',
        ),
      );
      second.save(
        second.value.copyWith(provider: ReadingTranslationProvider.deepl),
      );
      credentials.pendingRead!.complete('ai-test-key');
      await pending;
      final persisted = TranslationSettingsStore(file: file).value;
      expect(persisted.provider, ReadingTranslationProvider.deepl);
      expect(persisted.deeplEndpoint, DeepLTranslationProvider.freeApiEndpoint);
      expect(persisted.translationPrompt, '此窗口的显式修改。');
      expect(persisted.explanationPrompt, _configured.explanationPrompt);
    },
  );

  test(
    'DeepL save reloads another window AI configuration after waiting for Keychain',
    () async {
      final file = _temporarySettings();
      final first = TranslationSettingsStore(file: file)..save(_configured);
      final second = TranslationSettingsStore(file: file);
      final credentials = _Credentials()..pendingRead = Completer<String?>();
      final pending = configureDeepLService(
        settings: first,
        credentials: credentials,
        edit: const DeepLTranslationConfiguration(
          endpoint: DeepLTranslationProvider.freeApiEndpoint,
        ),
      );
      final latest = _configured.copyWith(
        endpoint: 'https://new.example/v1/chat/completions',
        model: 'new-model',
        translationPrompt: '新窗口的翻译提示词。',
        explanationPrompt: '新窗口的讲解提示词。',
      );
      await configureTranslationService(
        settings: second,
        credentials: _Credentials(),
        edit: _edit(latest, apiKey: 'new-ai-key'),
      );
      credentials.pendingRead!.complete('free-test-key:fx');
      await pending;
      final persisted = TranslationSettingsStore(file: file).value;
      expect(
        persisted.toJson(),
        latest
            .copyWith(deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint)
            .toJson(),
      );
    },
  );
}

File _temporarySettings() {
  final directory = Directory.systemTemp.createTempSync(
    'comicnotes-translation-settings-',
  );
  addTearDown(() => directory.deleteSync(recursive: true));
  return File('${directory.path}/translation-settings.json');
}

OnlineTranslationConfiguration _edit(
  TranslationSettings settings, {
  String? apiKey,
}) => OnlineTranslationConfiguration(
  endpoint: settings.endpoint,
  model: settings.model,
  translationPrompt: settings.translationPrompt,
  explanationPrompt: settings.explanationPrompt,
  apiKey: apiKey,
);

final class _Credentials extends KeychainCredentialStore {
  final values = <String, String>{};
  final reads = <String>[];
  final writes = <String>[];
  Completer<String?>? pendingRead;

  @override
  Future<String?> readSecret(String reference) {
    reads.add(reference);
    return pendingRead?.future ?? Future.value(values[reference]);
  }

  @override
  Future<void> writeSecret(String reference, String value) async {
    writes.add(reference);
    values[reference] = value;
  }

  @override
  Future<void> delete(String reference) async => values.remove(reference);
}
