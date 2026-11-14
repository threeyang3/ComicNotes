import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

void saveSeriesCover(LibraryCatalog catalog, SeriesId id, Uri? coverUri) {
  final current = catalog.findSeries(id);
  if (current == null) return;
  catalog.saveSeries(
    Series(
      id: current.id,
      title: current.title,
      sortTitle: current.sortTitle,
      originalTitle: current.originalTitle,
      author: current.author,
      description: current.description,
      publicationStatus: current.publicationStatus,
      coverUri: coverUri,
      createdAt: current.createdAt,
    ),
  );
}

Uri seriesCoverUri(String documentId) =>
    Uri(scheme: 'comicnotes-document', path: documentId);
String? seriesCoverDocumentId(Uri? uri) =>
    uri?.scheme == 'comicnotes-document' ? uri!.path : null;

/// An explicit series asset wins; otherwise follow the selected book's cover.
Uri? seriesArtworkUri(SeriesSummary summary) =>
    summary.series.coverUri?.scheme == 'file'
    ? summary.series.coverUri
    : seriesCoverEntry(summary).publication.coverUri;

LibraryEntry seriesCoverEntry(SeriesSummary summary) {
  final selected = seriesCoverDocumentId(summary.series.coverUri);
  if (selected != null) {
    for (final entry in summary.documents) {
      if (entry.document.id.value == selected) return entry;
    }
  }
  return firstSeriesEntry(summary);
}

LibraryEntry firstSeriesEntry(SeriesSummary summary) {
  final entries = [...summary.publications]
    ..sort((a, b) {
      final order = a.publication.sortOrder.compareTo(b.publication.sortOrder);
      if (order != 0) return order;
      final number = (a.publication.number ?? 1 << 30).compareTo(
        b.publication.number ?? 1 << 30,
      );
      if (number != 0) return number;
      final created = a.document.createdAt.compareTo(b.document.createdAt);
      return created != 0
          ? created
          : a.document.id.value.compareTo(b.document.id.value);
    });
  return entries.first;
}
