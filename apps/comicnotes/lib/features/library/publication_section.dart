import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

enum PublicationSection {
  main('正篇', PublicationType.volume),
  special('SP', PublicationType.special),
  artbook('画集', PublicationType.artbook),
  reference('资料', PublicationType.fanbook);

  const PublicationSection(this._label, this.publicationType);

  final String _label;
  String get label => tr(_label);
  final PublicationType publicationType;

  static PublicationSection forType(PublicationType type) => switch (type) {
    PublicationType.volume || PublicationType.chapter => main,
    PublicationType.special => special,
    PublicationType.artbook => artbook,
    PublicationType.fanbook || PublicationType.other => reference,
  };

  bool includes(LibraryEntry entry) => forType(entry.publication.type) == this;

  static bool isArtbookOrReference(LibraryEntry entry) =>
      artbook.includes(entry) || reference.includes(entry);
}

SeriesSummary primarySeriesReadingScope(SeriesSummary summary) {
  final main = summary.documents.where(PublicationSection.main.includes);
  if (main.isEmpty || main.length == summary.documents.length) return summary;
  return summarizeSeries(main).single;
}
