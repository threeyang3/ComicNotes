import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:path/path.dart' as p;

import 'book_file_paths.dart';
import 'import_title.dart';

String? originalVolumeFilename(LibraryEntry entry) {
  final stored = entry.document.originalFilename?.trim();
  if (stored != null && stored.isNotEmpty) return stored;

  final originLabel = tr('原始位置');
  final managedLabel = tr('本机副本路径');
  final paths = knownBookFilePaths(entry);
  for (final source in [
    ...paths.where((source) => source.label == originLabel),
    ...paths.where((source) => source.label != originLabel),
  ]) {
    if (source.label == managedLabel) continue;
    final path = source.path;
    final name = path.contains(r'\')
        ? p.windows.basename(path)
        : p.basename(path);
    if (name.isNotEmpty &&
        (entry.document.format == DocumentFormat.folder ||
            _archiveExtension.hasMatch(name))) {
      return name;
    }
  }

  // Older cloud imports recorded the filename stem as the document title.
  final title = entry.document.title?.trim();
  if (title == null || title.isEmpty) return null;
  if (_archiveExtension.hasMatch(title)) return title;
  final cloud =
      entry.replica?.kind == DocumentReplicaKind.remote ||
      entry.originLocations.any(
        (path) =>
            path.startsWith('file:') ||
            path.startsWith('onedrive:item:') ||
            path.startsWith('webdav:/'),
      );
  if (!cloud) return null;
  return switch (entry.document.format) {
    DocumentFormat.cbz ||
    DocumentFormat.cbr ||
    DocumentFormat.pdf ||
    DocumentFormat.epub ||
    DocumentFormat.mobi => '$title.${entry.document.format.name}',
    _ => null,
  };
}

final _archiveExtension = RegExp(
  r'\.(cbz|cbr|pdf|epub|mobi)$',
  caseSensitive: false,
);

String defaultPublicationFullName(LibraryEntry entry) =>
    originalVolumeFilename(entry) ??
    entry.document.title ??
    entry.publication.title;

String publicationFullName(LibraryEntry entry) =>
    entry.publication.fullTitle ?? defaultPublicationFullName(entry);

ImportTitle? volumeNameFromFilename(LibraryEntry entry) {
  final filename = originalVolumeFilename(entry);
  if (filename == null) return null;
  final series = entry.series;
  final hint = ImportTitle.forScan(filename, series.title);
  final original = series.originalTitle?.trim();
  final alternate =
      original != null && original.isNotEmpty && hint.number == null
      ? ImportTitle.forScan(filename, original)
      : null;
  final candidate = alternate?.number != null ? alternate! : hint;
  final number = entry.publication.number;
  if (number != null &&
      candidate.number != null &&
      number != candidate.number) {
    return null;
  }
  final title = ImportTitle.publicationTitle(
    candidate.publication,
    series: candidate.series,
    number: candidate.number ?? number,
    fallback: candidate.publication,
  );
  final editionPrefix = candidate.edition == null
      ? null
      : '${candidate.edition} · ';
  return ImportTitle(
    candidate.series,
    editionPrefix != null && title.startsWith(editionPrefix)
        ? title.substring(editionPrefix.length)
        : title,
    candidate.number,
    candidate.edition,
  );
}
