part of '../comicnotes_source_quark.dart';

final class QuarkLocator {
  const QuarkLocator._();

  static const _filePrefix = 'quark:file/';
  static const _directoryPrefix = 'quark:directory/';
  static final root = directory('0');

  static SourceLocator file(String fid) => _encode(_filePrefix, fid);

  static SourceLocator directory(String fid) => _encode(_directoryPrefix, fid);

  static String? fileId(SourceLocator locator) => _decode(_filePrefix, locator);

  static String? directoryId(SourceLocator locator) =>
      _decode(_directoryPrefix, locator);

  static final _controls = RegExp(r'[\x00-\x1F\x7F]');
  static bool _valid(String fid) =>
      fid.trim().isNotEmpty && !_controls.hasMatch(fid);

  static SourceLocator _encode(String prefix, String fid) {
    if (!_valid(fid)) throw ArgumentError('Invalid Quark file identity');
    return SourceLocator('$prefix${Uri.encodeComponent(fid)}');
  }

  static String? _decode(String prefix, SourceLocator locator) {
    if (!locator.value.startsWith(prefix)) return null;
    try {
      final value = Uri.decodeComponent(locator.value.substring(prefix.length));
      return _valid(value) && _encode(prefix, value) == locator ? value : null;
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }
}
