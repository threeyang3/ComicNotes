import 'package:comicnotes_core/comicnotes_core.dart';

final class BaiduLocator {
  const BaiduLocator._();

  static SourceLocator file(String fsid) {
    if (fsid.trim().isEmpty) {
      throw ArgumentError.value(fsid, 'fsid', 'Baidu fsid cannot be empty');
    }
    return SourceLocator('file:${fsid.trim()}');
  }

  static SourceLocator directory(String path) {
    final normalized = path.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(
        path,
        'path',
        'Baidu directory cannot be empty',
      );
    }
    return SourceLocator(
      normalized.startsWith('/') ? normalized : '/$normalized',
    );
  }

  static bool isFile(SourceLocator locator) =>
      locator.value.startsWith('file:');

  static String fsid(SourceLocator locator) {
    if (!isFile(locator)) {
      throw ArgumentError.value(
        locator,
        'locator',
        'Expected a Baidu file locator',
      );
    }
    final value = locator.value.substring('file:'.length);
    if (value.isEmpty) {
      throw ArgumentError.value(
        locator,
        'locator',
        'Baidu file locator has no fsid',
      );
    }
    return value;
  }

  static String directoryPath(SourceLocator locator) {
    if (isFile(locator)) {
      throw ArgumentError.value(
        locator,
        'locator',
        'Expected a Baidu directory locator',
      );
    }
    return locator.value;
  }
}
