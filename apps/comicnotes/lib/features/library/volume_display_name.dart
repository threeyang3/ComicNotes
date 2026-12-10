// l10n-ignore-file
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'edition_tags.dart' show withoutEditionTagSuffix;
import 'import_title.dart';
import 'publication_names.dart';
import 'publication_section.dart';

int? confirmedVolumeNumber(Publication publication) =>
    publication.type == PublicationType.volume ? publication.number : null;

int? volumeNumber(LibraryEntry entry) => PublicationSection.main.includes(entry)
    ? entry.publication.number ??
          (entry.publication.type == PublicationType.volume &&
                  (entry.document.title == null ||
                      entry.document.title == entry.publication.title)
              ? ImportTitle.parse(entry.publication.title).number
              : null)
    : null;

String singleBookDisplayName(LibraryEntry entry) =>
    PublicationSection.main.includes(entry)
    ? volumeDisplayName(entry, includeSeries: true, includeVolumeTitle: true)
    : entry.publication.title;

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
  final publicationTitle = _volumeTitleFromHint(
    entry.publication.title,
    entry.series,
    number,
    allowUnnumbered: true,
  );
  if (publicationTitle != null) return publicationTitle;

  // Older imports can have a generated label and still retain the original
  // filename or a full title. Only use hints identifying this same volume.
  for (final hint in {
    originalVolumeFilename(entry),
    entry.publication.fullTitle,
    entry.document.title,
  }.whereType<String>()) {
    final subtitle = _volumeTitleFromHint(hint, entry.series, number);
    if (subtitle != null) return subtitle;
  }
  return null;
}

String? _volumeTitleFromHint(
  String hint,
  Series series,
  int number, {
  bool allowUnnumbered = false,
}) {
  final stem = ImportTitle.fileStem(hint);
  final title = withoutEditionTagSuffix(stem);
  final parsedTitle = _parseVolumeHint(title);
  // A trailing hyphen may belong to the title itself. Retry without a
  // separator only when removing an edition tag exposed an unparsed label.
  final parsed = parsedTitle.number == null && title != stem
      ? _parseVolumeHint(title.replaceFirst(_tagSeparator, ''))
      : parsedTitle;
  final subtitle = switch (parsed.number) {
    int value when value == number => _parsedVolumeSubtitle(parsed, number),
    null when allowUnnumbered => title,
    _ => null,
  };
  if (subtitle == null || _isGenericVolumeTitle(subtitle, series, number)) {
    return null;
  }
  return subtitle;
}

String? _parsedVolumeSubtitle(ImportTitle title, int number) {
  if (title.number != number) return null;
  final prefix = [
    ?title.edition,
    ImportTitle.volumeLabel(number),
    '',
  ].join(' · ');
  return title.publication.startsWith(prefix)
      ? title.publication.substring(prefix.length).trim()
      : null;
}

bool _isGenericVolumeTitle(String title, Series series, int number) {
  final key = _titleKey(title);
  if (key.isEmpty || int.tryParse(key) == number) return true;
  for (final name in [series.title, ?series.originalTitle]) {
    final seriesKey = _titleKey(name);
    if (key == seriesKey || _isNumberedSeries(key, seriesKey, number)) {
      return true;
    }
  }
  final parsed = _parseVolumeHint(title);
  return parsed.number == number &&
      (parsed.series == title ||
          parsed.series == _normalizeLegacyVolumeMarker(title));
}

// Manga records imported from some editions use 第…集 as their volume label.
// Normalize this for display only so chapter and filename parsing stay intact.
final _legacyVolumeMarker = RegExp(
  r'(第\s*[0-9０-９一二三四五六七八九十百零〇两兩]+\s*)集(?=$|[\s·：:—–])',
);
final _tagSeparator = RegExp(r'[\s·_—–-]+$');

ImportTitle _parseVolumeHint(String title) {
  final parsed = ImportTitle.parse(title);
  if (parsed.number != null || !_legacyVolumeMarker.hasMatch(title)) {
    return parsed;
  }
  return ImportTitle.parse(_normalizeLegacyVolumeMarker(title));
}

String _normalizeLegacyVolumeMarker(String title) => title.replaceFirstMapped(
  _legacyVolumeMarker,
  (match) => '${match[1]!.replaceAll('兩', '两')}卷',
);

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
