import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'edition_tags.dart' show withoutEditionTagSuffix;
import 'import_title.dart';
import 'publication_names.dart';

int? confirmedVolumeNumber(Publication publication) =>
    publication.type == PublicationType.volume ? publication.number : null;

int? volumeNumber(LibraryEntry entry) =>
    entry.publication.number ??
    (entry.publication.type == PublicationType.volume &&
            (entry.document.title == null ||
                entry.document.title == entry.publication.title)
        ? ImportTitle.parse(entry.publication.title).number
        : null);

String volumeDisplayName(
  LibraryEntry entry, {
  bool includeSeries = false,
  bool includeVolumeTitle = false,
}) {
  final title = entry.publication.title;
  if (includeVolumeTitle && entry.publication.hasDisplayTitle) {
    return includeSeries && title != entry.series.title
        ? '${entry.series.title} · $title'
        : title;
  }
  final number = volumeNumber(entry);
  if (includeVolumeTitle && number != null) {
    final subtitle = _specificVolumeTitle(entry, number);
    return [
      if (includeSeries) entry.series.title,
      ImportTitle.volumeLabel(number),
      ?subtitle,
    ].join(' · ');
  }
  if (includeSeries) {
    if (number == null && title != entry.series.title) {
      return '${entry.series.title} · $title';
    }
    return ImportTitle.displayName(entry.series.title, title, number);
  }
  return number == null ? title : ImportTitle.volumeLabel(number);
}

String? _specificVolumeTitle(LibraryEntry entry, int number) {
  final title = withoutEditionTagSuffix(entry.publication.title.trim());
  final parsed = ImportTitle.parse(title);
  final subtitle = _parsedVolumeSubtitle(parsed, number);
  if (subtitle != null) return subtitle;

  final series = _titleKey(entry.series.title);
  final key = _titleKey(title);
  final generic =
      key.isEmpty ||
      key == series ||
      int.tryParse(key) == number ||
      _isNumberedSeries(key, series, number) ||
      (parsed.number == number &&
          (parsed.series == title || _titleKey(parsed.series) == series));
  if (!generic) return title;

  // Older imports can have a generated publication label and still retain
  // the source filename. Use it only when it identifies this same volume.
  final filename = originalVolumeFilename(entry) ?? entry.document.title;
  return filename == null
      ? null
      : _parsedVolumeSubtitle(
          ImportTitle.parse(withoutEditionTagSuffix(filename)),
          number,
        );
}

String? _parsedVolumeSubtitle(ImportTitle title, int number) {
  if (title.number != number) return null;
  final prefix = [
    ?title.edition,
    ImportTitle.volumeLabel(number),
    '',
  ].join(' · ');
  return title.publication.startsWith(prefix)
      ? title.publication.substring(prefix.length)
      : null;
}

String _titleKey(String title) => String.fromCharCodes(
  title
      .toLowerCase()
      .replaceAll(RegExp(r'[\s·._\-—:：()（）《》]+'), '')
      .runes
      .map((rune) => rune >= 0xff10 && rune <= 0xff19 ? rune - 0xfee0 : rune),
);

bool _isNumberedSeries(String title, String series, int number) =>
    title.startsWith(series) &&
    int.tryParse(title.substring(series.length)) == number;
