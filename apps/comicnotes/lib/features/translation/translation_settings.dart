import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_translation/comicnotes_translation.dart';

enum ReadingTranslationProvider { apple, online }

/// Small local preferences only. API keys belong to the existing Keychain.
final class TranslationSettings {
  const TranslationSettings({
    this.provider = ReadingTranslationProvider.apple,
    this.endpoint = '',
    this.model = '',
  });

  final ReadingTranslationProvider provider;
  final String endpoint;
  final String model;

  TranslationSettings copyWith({
    ReadingTranslationProvider? provider,
    String? endpoint,
    String? model,
  }) => TranslationSettings(
    provider: provider ?? this.provider,
    endpoint: endpoint ?? this.endpoint,
    model: model ?? this.model,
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
      : TranslationEngine(
          id: 'chat-completions:${translationDigest(endpoint)}',
          model: model,
          promptVersion: ChatCompletionsTranslationProvider.promptVersion,
        );

  Map<String, Object?> toJson() => {
    'version': 1,
    'provider': provider.name,
    'endpoint': endpoint,
    'model': model,
  };
}

final class TranslationSettingsStore {
  TranslationSettingsStore({this.file}) {
    final source = file;
    if (source == null || !source.existsSync()) return;
    try {
      if (source.lengthSync() > 65536) throw const FormatException();
      final json = jsonDecode(source.readAsStringSync());
      if (json is! Map || json['version'] != 1) {
        throw const FormatException();
      }
      final endpoint = json['endpoint'], model = json['model'];
      if (endpoint is! String ||
          model is! String ||
          endpoint.length > 4096 ||
          model.length > 256) {
        throw const FormatException();
      }
      _value = TranslationSettings(
        provider: json['provider'] == 'online'
            ? ReadingTranslationProvider.online
            : ReadingTranslationProvider.apple,
        endpoint: endpoint,
        model: model,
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
