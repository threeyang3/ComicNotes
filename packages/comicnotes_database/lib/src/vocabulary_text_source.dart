/// A saved EPUB selection belongs to an exact document revision. The enclosing
/// vocabulary entry owns the document ID; no viewport page number is invented.
/// These values are local provenance and are never sent to a language service.
final class VocabularyTextSource {
  const VocabularyTextSource({
    required this.fingerprint,
    required this.href,
    required this.quote,
    this.cfi,
    this.prefix = '',
    this.suffix = '',
    this.chapterTitle = '',
    this.bookTitle = '',
  });

  final String fingerprint;
  final String href;
  final String quote;
  final String? cfi;
  final String prefix;
  final String suffix;
  final String chapterTitle;
  final String bookTitle;

  factory VocabularyTextSource.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('EPUB vocabulary source must be an object');
    }
    String field(String name, {String? fallback}) {
      final raw = value[name] ?? fallback;
      if (raw is! String) {
        throw FormatException('Invalid EPUB source $name');
      }
      return raw;
    }

    final rawCfi = value['cfi'];
    if (rawCfi != null && rawCfi is! String) {
      throw const FormatException('Invalid EPUB source CFI');
    }
    final result = VocabularyTextSource(
      fingerprint: field('fingerprint'),
      href: field('href'),
      quote: field('quote'),
      cfi: rawCfi as String?,
      prefix: field('prefix', fallback: ''),
      suffix: field('suffix', fallback: ''),
      chapterTitle: field('chapterTitle', fallback: ''),
      bookTitle: field('bookTitle', fallback: ''),
    );
    try {
      result.validate();
    } on ArgumentError {
      throw const FormatException('Invalid EPUB vocabulary source');
    }
    return result;
  }

  /// Kept compatible with the reader's text-anchor limits. Constructors stay
  /// const-friendly, while persistence validates before any database mutation.
  void validate() {
    _text(fingerprint, 512);
    _text(href, 4096);
    _text(quote, 8192, multiline: true);
    _text(prefix, 128, multiline: true);
    _text(suffix, 128, multiline: true);
    _text(chapterTitle, 256);
    _text(bookTitle, 1024);
    if (fingerprint.trim().isEmpty || quote.trim().isEmpty) {
      throw ArgumentError('An EPUB source requires a fingerprint and quote');
    }
    final position = cfi;
    if (position != null) {
      _text(position, 4096);
      if (!position.startsWith('epubcfi(') ||
          !position.endsWith(')') ||
          position.length <= 9) {
        throw ArgumentError('Invalid EPUB source CFI');
      }
    }
    _validateHref(href);
  }

  Map<String, Object?> toJson() => {
    'fingerprint': fingerprint,
    'href': href,
    'quote': quote,
    if (cfi != null) 'cfi': cfi,
    'prefix': prefix,
    'suffix': suffix,
    'chapterTitle': chapterTitle,
    'bookTitle': bookTitle,
  };

  static void _text(String value, int maximum, {bool multiline = false}) {
    final control = multiline
        ? RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]')
        : RegExp(r'[\x00-\x1f\x7f]');
    if (value.length > maximum || control.hasMatch(value)) {
      throw ArgumentError('EPUB source text is invalid or exceeds its limit');
    }
  }

  static void _validateHref(String value) {
    final uri = Uri.tryParse(value);
    if (value.isEmpty ||
        value.startsWith('/') ||
        value.contains('\\') ||
        uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        uri.hasQuery ||
        uri.path.isEmpty) {
      throw ArgumentError('An EPUB source must use an internal chapter path');
    }
    try {
      // Inspect the raw path before Uri normalizes encoded dot segments. Decode
      // exactly once: %252e is a literal filename, not a traversal instruction.
      final segments = value
          .split('#')
          .first
          .split('/')
          .map(Uri.decodeComponent);
      if (segments.any(
        (part) =>
            part.isEmpty ||
            part == '.' ||
            part == '..' ||
            part.contains('/') ||
            part.contains('\\') ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(part),
      )) {
        throw ArgumentError('An EPUB source path cannot escape the book');
      }
    } on FormatException {
      throw ArgumentError('An EPUB source path has invalid escaping');
    }
  }
}
