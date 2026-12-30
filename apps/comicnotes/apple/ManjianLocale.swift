import Foundation

/// Flutter resolves the interface language, including explicit overrides.
/// System permissions use InfoPlist.strings independently.
enum ManjianLocale {
  static var isJapanese = Locale.preferredLanguages.lazy
    .map { $0.prefix { $0 != "-" && $0 != "_" }.lowercased() }
    .first { $0 == "ja" || $0 == "zh" } == "ja"

  static func text(_ zh: String, _ ja: String) -> String { isJapanese ? ja : zh }
}
