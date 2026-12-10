import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'translation_provider.dart';

/// Editable reading preferences. Wire-format instructions are supplied by the
/// provider separately, so changing tone never changes how results are bound.
abstract final class TranslationPrompts {
  static const maximumCharacters = 8000;

  // l10n-ignore
  static const defaultTranslation =
      '请把日语漫画或轻小说文字忠实、自然地译为简体中文。保留人物口吻、敬语层次、' // l10n-ignore
      '人名和有意义的拟声词，不补写原文中未提供的信息。遇到 OCR 错字或残句，' // l10n-ignore
      '只在有充分依据时还原；不能确定时保留疑义，不编造剧情。'; // l10n-ignore

  // l10n-ignore
  static const defaultExplanation =
      '你是帮助中文读者阅读日语漫画和轻小说的学习助手。请结合所提供的上下文，' // l10n-ignore
      '用简体中文解释选中的日语词语或句子。给出自然译文、适用的假名读音、' // l10n-ignore
      '辞书形和词性，简明讲解活用、助词、语气、省略与语境中的含义。' // l10n-ignore
      '适合时给出一个短日语例句及中文译文；例句应明确是学习示例。' // l10n-ignore
      '不能确定的专名读音、OCR 误识别或多义用法应说明不确定性，' // l10n-ignore
      '不要假装查阅过词典，不编造出处或未提供的剧情。不适用的字段留空。'; // l10n-ignore

  static void validate(String prompt) {
    if (prompt.trim().isEmpty || prompt.length > maximumCharacters) {
      throw TranslationFailure('configuration', tr('提示词不能为空，且不能超过 8000 字。'));
    }
  }
}

abstract final class DeepSeekPreset {
  static const endpoint = 'https://api.deepseek.com/chat/completions';
  static const model = 'deepseek-flash';

  /// Provider-specific options must never leak to a generic compatible server.
  static bool matches(Uri endpoint) =>
      endpoint.scheme == 'https' && endpoint.host == 'api.deepseek.com';
}

final class JapaneseLookupRequest {
  const JapaneseLookupRequest({required this.text, this.context = ''});

  static const maximumTextCharacters = 1000;
  static const maximumContextCharacters = 8000;
  static const maximumTranslationCharacters = 8192;

  final String text;
  final String context;

  void validate() {
    if (text.trim().isEmpty ||
        text.length > maximumTextCharacters ||
        context.length > maximumContextCharacters) {
      throw TranslationFailure(
        'input',
        tr('请选择不超过 1000 字的词句，相关上下文不能超过 8000 字。'),
      );
    }
  }

  /// A selected paragraph may be translated without requesting a word-by-word
  /// explanation. The original selection is rejected when oversized, never
  /// silently truncated or divided into independently billed requests.
  void validateTranslation() {
    if (text.trim().isEmpty ||
        text.length > maximumTranslationCharacters ||
        context.length > maximumContextCharacters) {
      throw TranslationFailure(
        'input',
        tr('请选择不超过 8192 字的正文，上下文最多 8000 字。原文不会被自动截断。'),
      );
    }
  }
}

/// AI-generated reading aid, not a verified dictionary entry. Empty optional
/// strings mean that an item is unknown or does not apply to the selection.
final class JapanesePhraseExplanation {
  const JapanesePhraseExplanation({
    required this.translation,
    this.reading = '',
    this.dictionaryForm = '',
    this.partOfSpeech = '',
    this.explanation = '',
    this.example = '',
    this.notes = '',
  });

  final String translation;
  final String reading;
  final String dictionaryForm;
  final String partOfSpeech;
  final String explanation;
  final String example;
  final String notes;

  Map<String, String> toJson() => {
    'translation': translation,
    'reading': reading,
    'dictionaryForm': dictionaryForm,
    'partOfSpeech': partOfSpeech,
    'explanation': explanation,
    'example': example,
    'notes': notes,
  };

  factory JapanesePhraseExplanation.fromJson(Object? value) {
    const keys = {
      'translation',
      'reading',
      'dictionaryForm',
      'partOfSpeech',
      'explanation',
      'example',
      'notes',
    };
    if (value is! Map ||
        value.length != keys.length ||
        !keys.every(value.containsKey)) {
      throw const FormatException('Invalid explanation fields');
    }
    var characters = 0;
    final fields = <String, String>{};
    for (final key in keys) {
      final text = value[key];
      final maximumLength = switch (key) {
        'reading' || 'dictionaryForm' => 4000,
        'partOfSpeech' => 1000,
        _ => 8000,
      };
      if (text is! String || text.length > maximumLength) {
        throw const FormatException('Invalid explanation value');
      }
      characters += text.length;
      fields[key] = text.trim();
    }
    if (fields['translation']!.isEmpty || characters > 20000) {
      throw const FormatException('Invalid explanation length');
    }
    return JapanesePhraseExplanation(
      translation: fields['translation']!,
      reading: fields['reading']!,
      dictionaryForm: fields['dictionaryForm']!,
      partOfSpeech: fields['partOfSpeech']!,
      explanation: fields['explanation']!,
      example: fields['example']!,
      notes: fields['notes']!,
    );
  }
}

abstract interface class JapaneseLookupProvider {
  Future<JapanesePhraseExplanation> explain(
    JapaneseLookupRequest request, {
    required TranslationCancellation cancellation,
  });

  void close();
}
