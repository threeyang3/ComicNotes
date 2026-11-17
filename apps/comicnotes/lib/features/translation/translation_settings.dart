import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:path/path.dart' as p;

enum ReadingTranslationProvider { apple, online }

/// Small local preferences only. API keys belong to the existing Keychain.
final class TranslationSettings {
  const TranslationSettings({
    this.provider = ReadingTranslationProvider.apple,
    this.endpoint = '',
    this.model = '',
    this.translationPrompt = TranslationPrompts.defaultTranslation,
    this.explanationPrompt = TranslationPrompts.defaultExplanation,
  });

  final ReadingTranslationProvider provider;
  final String endpoint;
  final String model;
  final String translationPrompt;
  final String explanationPrompt;

  TranslationSettings copyWith({
    ReadingTranslationProvider? provider,
    String? endpoint,
    String? model,
    String? translationPrompt,
    String? explanationPrompt,
  }) => TranslationSettings(
    provider: provider ?? this.provider,
    endpoint: endpoint ?? this.endpoint,
    model: model ?? this.model,
    translationPrompt: translationPrompt ?? this.translationPrompt,
    explanationPrompt: explanationPrompt ?? this.explanationPrompt,
  );

  bool get onlineConfigured => endpoint.isNotEmpty && model.isNotEmpty;

  /// Credential scope follows the destination, so changing servers never
  /// forwards the previous server's credential to the new endpoint.
  String get credentialReference =>
      'comicnotes/translation/${translationDigest(endpoint)}';

  TranslationEngine get engine => provider == ReadingTranslationProvider.apple
      ? TranslationEngine(
          id: 'apple-translation',
          model: Platform.operatingSystemVersion,
          promptVersion: 'apple-text-v1',
        )
      : ChatCompletionsTranslationProvider.engineFor(
          endpoint: Uri.parse(endpoint),
          model: model,
          translationPrompt: translationPrompt,
        );

  Map<String, Object?> toJson() => {
    'version': 2,
    'provider': provider.name,
    'endpoint': endpoint,
    'model': model,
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
    final source = file;
    if (source == null || !source.existsSync()) return;
    try {
      if (source.lengthSync() > 131072) throw const FormatException();
      final json = jsonDecode(source.readAsStringSync());
      if (json is! Map || !const [1, 2].contains(json['version'])) {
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
        provider: json['provider'] == 'online'
            ? ReadingTranslationProvider.online
            : ReadingTranslationProvider.apple,
        endpoint: endpoint,
        model: model,
        translationPrompt: translationPrompt,
        explanationPrompt: explanationPrompt,
      );
    } on Object {
      loadWarning = '翻译设置未能读取，请重新配置。已保存的识别结果和人工修订仍保留。';
    }
  }

  final File? file;
  String? loadWarning;
  TranslationSettings _value = const TranslationSettings();
  TranslationSettings get value => _value;

  void save(TranslationSettings value) {
    TranslationPrompts.validate(value.translationPrompt);
    TranslationPrompts.validate(value.explanationPrompt);
    final destination = file;
    if (destination != null) {
      destination.parent.createSync(recursive: true);
      final temporary = File('${destination.path}.tmp');
      try {
        temporary.writeAsStringSync(jsonEncode(value.toJson()), flush: true);
        temporary.renameSync(destination.path);
      } finally {
        if (temporary.existsSync()) temporary.deleteSync();
      }
    }
    _value = value;
    loadWarning = null;
  }
}
