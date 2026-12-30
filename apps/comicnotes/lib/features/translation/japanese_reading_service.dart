import 'dart:async';

import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';

import '../../platform/keychain_credential_store.dart';
import 'translation_settings.dart';

/// An explicitly invoked phrase or paragraph operation. It never reads a page,
/// writes vocabulary, or silently falls back from system translation to AI.
final class JapaneseReadingService {
  JapaneseReadingService({
    required this.settings,
    this.credentials = const KeychainCredentialStore(),
    NativeTranslation? apple,
    this.lookupFactory = _online,
    this.translationFactory = _online,
    this.deeplFactory = _deepl,
    this.isCurrent,
  }) : apple = apple ?? NativeTranslation();

  final TranslationSettingsStore settings;
  final KeychainCredentialStore credentials;
  final NativeTranslation apple;
  final JapaneseLookupProvider Function(TranslationSettings, String)
  lookupFactory;
  final TranslationProvider Function(TranslationSettings, String)
  translationFactory;
  final TranslationProvider Function(TranslationSettings, String) deeplFactory;
  final bool Function()? isCurrent;
  final _active = <TranslationCancellation>{};
  bool _closed = false;
  static int _sequence = 0;

  static TranslationProvider _deepl(TranslationSettings value, String key) =>
      DeepLTranslationProvider(
        endpoint: Uri.parse(value.deeplEndpoint),
        apiKey: key,
      );

  static ChatCompletionsTranslationProvider _online(
    TranslationSettings value,
    String key,
  ) => ChatCompletionsTranslationProvider(
    endpoint: Uri.parse(value.endpoint),
    model: value.model,
    apiKey: key,
    translationPrompt: value.translationPrompt,
    explanationPrompt: value.explanationPrompt,
  );

  void _check(TranslationCancellation token) {
    token.throwIfCancelled();
    if (_closed || !(isCurrent?.call() ?? true)) {
      throw TranslationCancelled();
    }
  }

  TranslationSettings _currentSettings() {
    settings.reload();
    if (settings.loadWarning case final warning?) {
      // An unreadable destination cannot authorize forwarding a saved key.
      // Explicit settings repair remains available in the shared dialog.
      throw TranslationFailure('configuration', warning);
    }
    return settings.value;
  }

  Future<T> _wait<T>(Future<T> work, TranslationCancellation token) async {
    _check(token);
    final result = await Future.any([
      work,
      token.whenCancelled.then<T>((_) => throw TranslationCancelled()),
    ]);
    _check(token);
    return result;
  }

  Future<String> translate(String text, TranslationCancellation token) async {
    JapaneseLookupRequest(text: text).validateTranslation();
    _check(token);
    _active.add(token);
    final id = 'study-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
    final unsubscribe = token.onCancel(
      () => unawaited(apple.cancel(id).catchError((Object _) {})),
    );
    try {
      final availability = await _wait(
        apple.availability().timeout(const Duration(seconds: 20)),
        token,
      );
      if (!availability.ready) {
        throw TranslationFailure(
          availability.available ? 'resources_not_ready' : 'unsupported',
          !availability.available
              ? availability.message
              : usesGoogleReadingTranslation
              ? tr('请先点击“下载本机翻译语言包”，再使用 Google 翻译。')
              : tr('请先点击“准备系统语言资源”，再使用普通翻译。'),
        );
      }
      final result = await _wait(
        apple
            .translate(items: {'selection': text}, requestId: id)
            .timeout(const Duration(seconds: 60)),
        token,
      );
      final translated = result['selection'];
      if (translated == null || translated.trim().isEmpty) {
        throw TranslationFailure('response', tr('系统没有返回此词句的译文。'));
      }
      return translated;
    } on TimeoutException {
      unawaited(apple.cancel(id).catchError((Object _) {}));
      throw TranslationFailure('timeout', tr('系统翻译超时，请稍后重试。'), retryable: true);
    } finally {
      unsubscribe();
      _active.remove(token);
    }
  }

  Future<void> prepare(TranslationCancellation token) async {
    _check(token);
    _active.add(token);
    final id =
        'study-prepare-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
    final unsubscribe = token.onCancel(
      () => unawaited(apple.cancel(id).catchError((Object _) {})),
    );
    try {
      await _wait(apple.prepare(requestId: id), token);
    } finally {
      unsubscribe();
      _active.remove(token);
    }
  }

  Future<String> translateDeepL(
    String text,
    TranslationCancellation token,
  ) async {
    JapaneseLookupRequest(text: text).validateTranslation();
    _check(token);
    final config = _currentSettings();
    _active.add(token);
    TranslationProvider? provider;
    void Function()? unsubscribe;
    try {
      final key = await _wait(
        credentials.readSecret(config.deeplCredentialReference),
        token,
      );
      if (key == null || key.trim().isEmpty) {
        throw TranslationFailure(
          'configuration',
          tr('请先在 DeepL 设置中填写此 API 地址的密钥。'),
        );
      }
      final created = deeplFactory(config, key);
      provider = created;
      unsubscribe = token.onCancel(created.close);
      final result = await _wait(
        created.translate([
          TranslationText('selection', text),
        ], cancellation: token),
        token,
      );
      final translated = result['selection'];
      if (translated == null || translated.trim().isEmpty) {
        throw TranslationFailure('response', tr('DeepL 没有返回此词句的译文。'));
      }
      return translated;
    } finally {
      unsubscribe?.call();
      provider?.close();
      _active.remove(token);
    }
  }

  /// Plain text AI translation shares the existing endpoint, selected model,
  /// user prompt and destination-scoped key. It does not invoke OCR or include
  /// EPUB filenames, anchors, surrounding text or vocabulary metadata.
  Future<String> translateAi(String text, TranslationCancellation token) async {
    JapaneseLookupRequest(text: text).validateTranslation();
    _check(token);
    final config = _currentSettings();
    if (!config.onlineConfigured) {
      throw TranslationFailure('configuration', tr('请先配置 DeepSeek 或其他 AI 服务。'));
    }
    _active.add(token);
    TranslationProvider? provider;
    void Function()? unsubscribe;
    try {
      final key = await _wait(
        credentials.readSecret(config.credentialReference),
        token,
      );
      if (key == null || key.trim().isEmpty) {
        throw TranslationFailure('configuration', tr('请在 AI 服务设置中填写密钥。'));
      }
      final created = translationFactory(config, key);
      provider = created;
      unsubscribe = token.onCancel(created.close);
      final result = await _wait(
        created.translate([
          TranslationText('selection', text),
        ], cancellation: token),
        token,
      );
      final translated = result['selection'];
      if (translated == null || translated.trim().isEmpty) {
        throw TranslationFailure('response', tr('AI 服务没有返回所选正文的译文。'));
      }
      return translated;
    } finally {
      unsubscribe?.call();
      provider?.close();
      _active.remove(token);
    }
  }

  static const _maxExplanationCacheEntries = 128;
  final _explanationCache = <String, JapanesePhraseExplanation>{};

  Future<JapanesePhraseExplanation> explain(
    JapaneseLookupRequest request,
    TranslationCancellation token,
  ) async {
    request.validate();
    _check(token);
    final config = _currentSettings();
    if (!config.onlineConfigured) {
      throw TranslationFailure('configuration', tr('请先配置 DeepSeek 或其他 AI 服务。'));
    }
    final cacheKey = ChatCompletionsTranslationProvider.explanationCacheKey(
      endpoint: Uri.parse(config.endpoint),
      model: config.model,
      request: request,
      explanationPrompt: config.explanationPrompt,
    );
    final cached = _explanationCache.remove(cacheKey);
    if (cached != null) {
      _explanationCache[cacheKey] = cached;
      return cached;
    }
    _active.add(token);
    JapaneseLookupProvider? provider;
    void Function()? unsubscribe;
    try {
      final key = await _wait(
        credentials.readSecret(config.credentialReference),
        token,
      );
      if (key == null || key.trim().isEmpty) {
        throw TranslationFailure('configuration', tr('请在 AI 服务设置中填写密钥。'));
      }
      final created = lookupFactory(config, key);
      provider = created;
      unsubscribe = token.onCancel(created.close);
      final explanation = await _wait(
        created.explain(request, cancellation: token),
        token,
      );
      if (_explanationCache.length >= _maxExplanationCacheEntries) {
        _explanationCache.remove(_explanationCache.keys.first);
      }
      _explanationCache[cacheKey] = explanation;
      return explanation;
    } finally {
      unsubscribe?.call();
      provider?.close();
      _active.remove(token);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _explanationCache.clear();
    for (final token in _active.toList()) {
      token.cancel();
    }
  }
}
