/// Opaque location within a storage source.
///
/// The value may be a local path, a WebDAV-relative path, a cloud item id, or
/// any other source-specific locator. Core code must not parse protocol
/// semantics from it.
final class SourceLocator {
  SourceLocator(String value)
    : value = value.trim().isEmpty
          ? throw ArgumentError.value(value, 'value', 'Locator cannot be empty')
          : value;

  final String value;

  @override
  bool operator ==(Object other) =>
      other is SourceLocator && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}
