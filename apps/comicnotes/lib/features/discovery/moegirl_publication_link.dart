const _host = 'zh.moegirl.org.cn';
final _officialLink = RegExp(
  r'^https://zh\.moegirl\.org\.cn/',
  caseSensitive: false,
);
const _languagePaths = {'zh', 'zh-cn', 'zh-tw', 'zh-hans', 'zh-hant', 'zh-hk'};
final _nonArticle = RegExp(r'[\x00-\x1f\x7f:/\\#?<>|\[\]{}]');

/// Publication evidence can retain an official article link without an API read.
Uri? parseMoegirlPublicationLink(String raw) {
  final input = raw.trim();
  if (!_officialLink.hasMatch(input)) return null;
  final uri = Uri.tryParse(input);
  if (uri == null || uri.host != _host) return null;
  try {
    final segments = uri.pathSegments;
    final query = uri.queryParametersAll;
    final title = switch (segments) {
      ['index.php'] when query.length == 1 => query['title']?.singleOrNull,
      [final language, final title]
          when _languagePaths.contains(language) && query.isEmpty =>
        title,
      [final title] when query.isEmpty => title,
      _ => null,
    };
    if (title == null ||
        title.trim().isEmpty ||
        title == '.' ||
        title == '..' ||
        title.toLowerCase().endsWith('.php') ||
        _nonArticle.hasMatch(title)) {
      return null;
    }
    final article = Uri.https(_host, '/$title');
    return uri.hasFragment
        ? article.replace(fragment: Uri.decodeComponent(uri.fragment))
        : article;
  } on FormatException {
    return null;
  }
}
