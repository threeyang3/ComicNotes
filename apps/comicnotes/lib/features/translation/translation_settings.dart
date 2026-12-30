import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:path/path.dart' as p;

enum ReadingTranslationProvider { apple, online, deepl }

bool get hasNativeReadingTranslation =>
    defaultTargetPlatform != TargetPlatform.windows;

bool get usesGoogleReadingTranslation =>
    defaultTargetPlatform == TargetPlatform.android;

String get windowsJapaneseOcrHint =>
    tr('请在 Windows「设置 → 时间和语言 → 语言和区域」中安装日语光学字符识别（OCR）组件。');

String get prepareTranslationLabel =>
    usesGoogleReadingTranslation ? tr('下载本机翻译语言包') : tr('准备系统语言资源');

String get localTranslationName =>
    usesGoogleReadingTranslation ? tr('Google 本机翻译') : tr('Apple 系统翻译（本机）');

/// Small local preferences only. API keys belong to the existing Keychain.
final class TranslationSettings {
  const TranslationSettings({
    this.provider = ReadingTranslationProvider.apple,
    this.endpoint = '',
    this.model = '',
    this.deeplEndpoint = DeepLTranslationProvider.apiEndpoint,
    this.translationPrompt = TranslationPrompts.defaultTranslation,
    this.explanationPrompt = TranslationPrompts.defaultExplanation,
  });

  final ReadingTranslationProvider provider;
  final String endpoint;
  final String model;
  final String deeplEndpoint;
  final String translationPrompt;
  final String explanationPrompt;

  TranslationSettings copyWith({
    ReadingTranslationProvider? provider,
    String? endpoint,
    String? model,
    String? deeplEndpoint,
    String? translationPrompt,
    String? explanationPrompt,
  }) => TranslationSettings(
    provider: provider ?? this.provider,
    endpoint: endpoint ?? this.endpoint,
    model: model ?? this.model,
    deeplEndpoint: deeplEndpoint ?? this.deeplEndpoint,
    translationPrompt: translationPrompt ?? this.translationPrompt,
    explanationPrompt: explanationPrompt ?? this.explanationPrompt,
  );

  bool get onlineConfigured => endpoint.isNotEmpty && model.isNotEmpty;

  /// Equivalent official URLs must select the same UI option, credential and
  /// cache. Validation still rejects all non-official hosts and request paths.
  static String canonicalDeepLEndpoint(String endpoint) {
    final Uri uri;
    try {
      uri = Uri.parse(endpoint);
    } on FormatException {
      throw TranslationFailure('configuration', tr('DeepL 服务地址无效。'));
    }
    DeepLTranslationProvider.validateEndpoint(uri);
    return uri.host == 'api-free.deepl.com'
        ? DeepLTranslationProvider.freeApiEndpoint
        : DeepLTranslationProvider.apiEndpoint;
  }

  /// Credential scope follows the destination, so changing servers never
  /// forwards the previous server's credential to the new endpoint.
  String get credentialReference =>
      'comicnotes/translation/${translationDigest(endpoint)}';

  /// DeepL credentials are independent of the AI endpoint, even if a user
  /// happens to enter a DeepL URL in the generic AI service form.
  String get deeplCredentialReference =>
      'comicnotes/translation/deepl/${translationDigest(canonicalDeepLEndpoint(deeplEndpoint))}';

  TranslationEngine get engine => switch (provider) {
    ReadingTranslationProvider.apple => TranslationEngine(
      id: NativeTranslation.engineId,
      model: Platform.isAndroid
          ? 'ml-kit-17.0.3'
          : Platform.operatingSystemVersion,
      promptVersion: Platform.isAndroid ? 'ml-kit-text-v1' : 'apple-text-v1',
    ),
    ReadingTranslationProvider.online =>
      ChatCompletionsTranslationProvider.engineFor(
        endpoint: Uri.parse(endpoint),
        model: model,
        translationPrompt: translationPrompt,
      ),
    ReadingTranslationProvider.deepl => DeepLTranslationProvider.engineFor(
      endpoint: Uri.parse(canonicalDeepLEndpoint(deeplEndpoint)),
    ),
  };

  Map<String, Object?> toJson() => {
    'version': 3,
    'provider': provider.name,
    'endpoint': endpoint,
    'model': model,
    'deeplEndpoint': deeplEndpoint,
    'translationPrompt': translationPrompt,
    'explanationPrompt': explanationPrompt,
  };
}

final class TranslationSettingsStore {
  /// Reuse the app's explicitly supplied preferences directory. A null file
  /// keeps isolated previews and tests entirely in memory.
  factory TranslationSettingsStore.forPreferencesFile(File? preferences) =>
      TranslationSettingsStore(
        file: preferences == null
            ? null
            : File(
                p.join(preferences.parent.path, 'translation-settings.json'),
              ),
      );

  TranslationSettingsStore({this.file}) {
    reload();
  }

  /// Refresh only at explicit operation boundaries. A reader can stay mounted
  /// beneath another reader/window that edits the same file, so its stable
  /// store instance must not keep using or later overwrite stale preferences.
  /// Malformed files leave the last valid snapshot readable for repair; online
  /// operations must check [loadWarning] before using any credentials.
  void reload() {
    final source = file;
    if (source == null) return;
    try {
      if (!source.existsSync()) {
        _value = TranslationSettings(provider: _defaultProvider);
        loadWarning = null;
        return;
      }
      if (source.lengthSync() > 131072) throw const FormatException();
      final json = jsonDecode(source.readAsStringSync());
      if (json is! Map || !const [1, 2, 3].contains(json['version'])) {
        throw const FormatException();
      }
      final endpoint = json['endpoint'], model = json['model'];
      if (endpoint is! String ||
          model is! String ||
          endpoint.length > 4096 ||
          model.length > 256) {
        throw const FormatException();
      }
      if (endpoint.isNotEmpty) {
        ChatCompletionsTranslationProvider.validateEndpoint(
          Uri.parse(endpoint),
        );
      }
      final deeplEndpoint = json['version'] == 3
          ? json['deeplEndpoint']
          : DeepLTranslationProvider.apiEndpoint;
      if (deeplEndpoint is! String) throw const FormatException();
      final canonicalDeepLEndpoint = TranslationSettings.canonicalDeepLEndpoint(
        deeplEndpoint,
      );
      final translationPrompt = json['version'] == 1
          ? TranslationPrompts.defaultTranslation
          : json['translationPrompt'];
      final explanationPrompt = json['version'] == 1
          ? TranslationPrompts.defaultExplanation
          : json['explanationPrompt'];
      if (translationPrompt is! String || explanationPrompt is! String) {
        throw const FormatException();
      }
      TranslationPrompts.validate(translationPrompt);
      TranslationPrompts.validate(explanationPrompt);
      _value = TranslationSettings(
        provider: switch (json['provider']) {
          'online' => ReadingTranslationProvider.online,
          'deepl' when json['version'] == 3 => ReadingTranslationProvider.deepl,
          _ => _defaultProvider,
        },
        endpoint: endpoint,
        model: model,
        deeplEndpoint: canonicalDeepLEndpoint,
        translationPrompt: translationPrompt,
        explanationPrompt: explanationPrompt,
      );
      loadWarning = null;
    } on Object {
      loadWarning = tr('翻译设置未能读取，请重新配置。已保存的识别结果和人工修订仍保留。');
    }
  }

  static ReadingTranslationProvider get _defaultProvider =>
      !hasNativeReadingTranslation
      ? ReadingTranslationProvider.deepl
      : ReadingTranslationProvider.apple;

  final File? file;
  String? loadWarning;
  TranslationSettings _value = TranslationSettings(provider: _defaultProvider);
  TranslationSettings get value => _value;

  void save(TranslationSettings value) {
    if (value.endpoint.isNotEmpty) {
      ChatCompletionsTranslationProvider.validateEndpoint(
        Uri.parse(value.endpoint),
      );
    }
    if (value.model.length > 256) {
      throw TranslationFailure('configuration', tr('模型名称过长，请检查后重试。'));
    }
    TranslationPrompts.validate(value.translationPrompt);
    TranslationPrompts.validate(value.explanationPrompt);
    final normalized = value.copyWith(
      deeplEndpoint: TranslationSettings.canonicalDeepLEndpoint(
        value.deeplEndpoint,
      ),
    );
    final destination = file;
    if (destination != null) {
      destination.parent.createSync(recursive: true);
      final temporary = File(
        '${destination.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      try {
        temporary.writeAsStringSync(
          jsonEncode(normalized.toJson()),
          flush: true,
        );
        temporary.renameSync(destination.path);
      } finally {
        try {
          if (temporary.existsSync()) temporary.deleteSync();
        } on FileSystemException {
          // Best-effort temporary cleanup.
        }
      }
    }
    _value = normalized;
    loadWarning = null;
  }
}
