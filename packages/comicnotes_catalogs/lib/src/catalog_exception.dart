enum CatalogErrorKind {
  unauthorized,
  forbidden,
  notFound,
  rateLimited,
  timeout,
  cancelled,
  offline,
  invalidResponse,
  unsupported,
  unsafeUrl,
  unavailable,
}

/// Messages deliberately exclude request URLs, response bodies and credentials.
final class CatalogException implements Exception {
  const CatalogException({
    required this.kind,
    required this.message,
    this.statusCode,
    this.retryAfter,
  });

  final CatalogErrorKind kind;
  final String message;
  final int? statusCode;
  final Duration? retryAfter;

  @override
  String toString() => 'CatalogException(${kind.name}): $message';
}
