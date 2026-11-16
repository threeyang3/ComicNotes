import 'package:comicnotes_sources/comicnotes_sources.dart';

import '../library/import_title.dart';

/// Provider paths are display paths. Opaque SourceLocator values do not
/// identify their parent directories.
List<String> providerDirectoryNames(String? path, {String? entryName}) {
  final components =
      path?.split('/').where((part) => part.isNotEmpty).toList() ?? const [];
  if (components.any((part) => part == '.' || part == '..') ||
      (entryName != null && components.lastOrNull != entryName)) {
    return const [];
  }
  return components.reversed.toList();
}

List<String> sourceFileDirectories(SourceEntry file) =>
    providerDirectoryNames(file.path, entryName: file.name).skip(1).toList();

ImportTitle remoteImportTitle(
  SourceEntry file,
  Iterable<String> knownDirectories, {
  String? fallbackSeriesFolder,
}) {
  final fromProvider = sourceFileDirectories(file);
  final directories = fromProvider.isNotEmpty ? fromProvider : knownDirectories;
  final parent = directories.firstOrNull;
  if (parent == null) {
    final parsed = ImportTitle.parse(file.name);
    return fallbackSeriesFolder == null
        ? parsed
        : ImportTitle.forScan(
            file.name,
            fallbackSeriesFolder,
          ).withEdition(parsed.edition);
  }
  return ImportTitle.forScan(file.name, parent, ancestors: directories.skip(1));
}
