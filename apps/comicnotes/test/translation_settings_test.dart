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
      expect((jsonDecode(file.readAsStringSync()) as Map)['version'], 2);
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
