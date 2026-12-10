import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum PublicationSource {
  wikipedia('中文维基百科'),
  japaneseWikipedia('日文维基百科'),
  moegirl('萌娘百科');

  const PublicationSource(this._label);

  final String _label;
  String get label => tr(_label);

  /// Publication sources queried when adding new metadata for [language].
  /// Existing saved references always keep their own recorded source.
  static List<PublicationSource> searchOrderFor([AppLanguage? language]) =>
      switch (language ?? AppLocale.current) {
        AppLanguage.ja => const [japaneseWikipedia, wikipedia, moegirl],
        AppLanguage.zh => const [wikipedia, moegirl],
      };

  /// Default source pre-selected for manual link input when adding new metadata.
  static PublicationSource defaultFor([AppLanguage? language]) =>
      switch (language ?? AppLocale.current) {
        AppLanguage.ja => japaneseWikipedia,
        AppLanguage.zh => wikipedia,
      };
}

class PublicationSearchCandidate {
  const PublicationSearchCandidate({
    required this.source,
    required this.title,
    required this.uri,
    this.description,
  });

  final PublicationSource source;
  final String title;
  final Uri uri;
  final String? description;
}

class PublicationSearchResult {
  const PublicationSearchResult({
    required this.candidates,
    this.unavailableSources = const {},
  });

  final List<PublicationSearchCandidate> candidates;
  final Set<PublicationSource> unavailableSources;
}
