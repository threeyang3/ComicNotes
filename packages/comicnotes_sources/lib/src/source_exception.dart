enum SourceErrorKind {
  notFound,
  unauthorized,
  forbidden,
  originalUnavailable,
  offline,
  timeout,
  cancelled,
  rangeUnsupported,
  protocol,
  integrity,
  unavailable,
  unknown,
}

final class SourceException implements Exception {
  const SourceException({
    required this.kind,
    required this.message,
    required this.retryable,
    this.cause,
  });

  final SourceErrorKind kind;
  final String message;
  final bool retryable;
  final Object? cause;

  @override
  String toString() => 'SourceException(${kind.name}): $message';
}
