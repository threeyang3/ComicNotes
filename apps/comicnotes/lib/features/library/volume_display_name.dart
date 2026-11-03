import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'import_title.dart';

int? confirmedVolumeNumber(Publication publication) =>
    publication.type == PublicationType.volume ? publication.number : null;

int? volumeNumber(LibraryEntry entry) =>
    entry.publication.number ??
    (entry.publication.type == PublicationType.volume &&
            (entry.document.title == null ||
                entry.document.title == entry.publication.title)
        ? ImportTitle.parse(entry.publication.title).number
        : null);

String volumeDisplayName(LibraryEntry entry, {bool includeSeries = false}) {
  final title = entry.publication.title;
  final number = volumeNumber(entry);
  if (includeSeries) {
    if (number == null && title != entry.series.title) {
      return '${entry.series.title} · $title';
    }
    return ImportTitle.displayName(entry.series.title, title, number);
  }
  return number == null ? title : ImportTitle.volumeLabel(number);
}
