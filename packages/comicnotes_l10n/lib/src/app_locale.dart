/// Languages the interface can be displayed in.
enum AppLanguage {
  zh('zh', '简体中文'), // l10n-ignore: language names stay in their own script.
  ja('ja', '日本語');

  const AppLanguage(this.code, this.nativeName);

  /// BCP 47 language subtag.
  final String code;

  /// Name shown in the language picker, always in the language itself.
  final String nativeName;
}

/// Stored interface language choice. [system] follows the device languages.
enum AppLanguagePreference {
  system,
  zh,
  ja;

  /// Resolves this choice against the device's preferred language codes,
  /// ordered by preference. Chinese is used when neither language appears.
  AppLanguage resolve(Iterable<String> deviceLanguageCodes) => switch (this) {
    zh => AppLanguage.zh,
    ja => AppLanguage.ja,
    system => resolveDeviceLanguage(deviceLanguageCodes),
  };

  static AppLanguagePreference parse(Object? value) =>
      values.where((preference) => preference.name == value).firstOrNull ??
      system;
}

/// The first supported language among the device's preferred languages.
AppLanguage resolveDeviceLanguage(Iterable<String> deviceLanguageCodes) {
  for (final code in deviceLanguageCodes) {
    final language = code.toLowerCase().split(RegExp('[-_]')).first;
    for (final candidate in AppLanguage.values) {
      if (candidate.code == language) return candidate;
    }
  }
  return AppLanguage.zh;
}

typedef AppLanguageListener = void Function();

/// Process-wide interface language.
///
/// Strings are looked up when they are built, so code without a
/// `BuildContext` (enum labels, error messages, native menu titles) can be
/// translated too. Listeners rebuild the widget tree after a change.
abstract final class AppLocale {
  static AppLanguage _current = AppLanguage.zh;
  static final _listeners = <AppLanguageListener>[];

  static AppLanguage get current => _current;

  static set current(AppLanguage value) {
    if (value == _current) return;
    _current = value;
    for (final listener in List.of(_listeners)) {
      listener();
    }
  }

  static bool get isJapanese => _current == AppLanguage.ja;

  static void addListener(AppLanguageListener listener) =>
      _listeners.add(listener);

  static void removeListener(AppLanguageListener listener) =>
      _listeners.remove(listener);
}
