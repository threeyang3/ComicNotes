enum PublicationSource {
  wikipedia('中文维基百科'),
  moegirl('萌娘百科');

  const PublicationSource(this.label);

  final String label;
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
