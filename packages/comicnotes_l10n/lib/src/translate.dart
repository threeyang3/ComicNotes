import 'app_locale.dart';
import 'ja/ja_catalog.dart';

Map<String, String>? _japanese;

Map<String, String> get _ja => _japanese ??= buildJapaneseCatalog();

/// Chinese source strings that had no Japanese entry, recorded only while
/// [recordMissingTranslations] is on (tests and coverage checks).
final missingTranslations = <String>{};
bool recordMissingTranslations = false;

/// Translates into the current interface language, or a native sheet's
/// opening [language] while that sheet is still showing.
///
/// The Chinese text is the key. Japanese falls back to Chinese when the
/// catalogue has no entry, so a missing translation never hides a label.
String tr(String source, {AppLanguage? language}) {
  if ((language ?? AppLocale.current) == AppLanguage.zh) return source;
  final translated = _ja[source];
  if (translated != null) return translated;
  if (recordMissingTranslations) missingTranslations.add(source);
  return source;
}

/// In Chinese the off state and the close action share the same short label.
/// Japanese needs separate translations for those two meanings.
String trToggle(bool enabled) {
  if (enabled) return tr('开启');
  return AppLocale.isJapanese ? tr('已关闭') : '关闭';
}

final _placeholder = RegExp(r'\{(\w+)\}');

/// Translates [source] and fills `{name}` placeholders from [args].
///
/// `trf('已导入 {count} 卷', {'count': n})` lets each language place the
/// values where its grammar needs them.
String trf(String source, Map<String, Object?> args) =>
    tr(source).replaceAllMapped(_placeholder, (match) {
      final key = match[1]!;
      return args.containsKey(key) ? '${args[key]}' : match[0]!;
    });

/// Japanese text for [source], or null when the catalogue has no entry.
String? japaneseFor(String source) => _ja[source];

/// Every Chinese source string that has a Japanese entry.
Iterable<String> get japaneseCatalogKeys => _ja.keys;
